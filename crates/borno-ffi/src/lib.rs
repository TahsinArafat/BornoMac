//! Opaque-handle C boundary. The parser/reducer stays safe Rust.
#![deny(unsafe_op_in_unsafe_fn)]

mod candidates;

use borno_core::{Edit, Event, Operation, Profile, Session};
use std::{mem::size_of, panic::catch_unwind, panic::AssertUnwindSafe, ptr, slice, str};

const ABI_VERSION: u32 = 1;
const MAX_EVENT_BYTES: usize = 64;
const OK: i32 = 0;
const INVALID: i32 = 1;
const VERSION: i32 = 2;
const LIMIT: i32 = 3;
const INTERNAL: i32 = 4;

pub struct BornoSession {
    session: Session,
    retired: bool,
}

#[repr(C)]
#[derive(Clone, Copy)]
struct Header {
    abi_version: u32,
    struct_size: u32,
}

#[repr(C)]
struct Bytes {
    data: *const u8,
    len: usize,
}

impl Bytes {
    const fn empty() -> Self {
        Self {
            data: ptr::null(),
            len: 0,
        }
    }
}

#[repr(C)]
pub struct BornoEvent {
    header: Header,
    kind: u32,
    reserved: u32,
    text: Bytes,
}

#[repr(C)]
pub struct BornoEdit {
    operation: u32,
    consumed: u32,
    revision: u64,
    text: Bytes,
}

impl BornoEdit {
    const fn empty() -> Self {
        Self {
            operation: 0,
            consumed: 0,
            revision: 0,
            text: Bytes::empty(),
        }
    }
}

#[no_mangle]
extern "C" fn borno_abi_version() -> u32 {
    ABI_VERSION
}

#[no_mangle]
unsafe extern "C" fn borno_session_create(version: u32, out: *mut *mut BornoSession) -> i32 {
    // The original ABI entry point keeps the compatibility profile.
    unsafe { borno_session_create_profile(version, 0, out) }
}

#[no_mangle]
unsafe extern "C" fn borno_session_create_profile(
    version: u32,
    profile: u32,
    out: *mut *mut BornoSession,
) -> i32 {
    if out.is_null() {
        return INVALID;
    }
    // SAFETY: caller reserves writable, aligned pointer storage for this call.
    unsafe { out.write(ptr::null_mut()) };
    if version != ABI_VERSION {
        return VERSION;
    }
    let profile = match profile {
        0 => Profile::HostKeys,
        1 => Profile::Borno,
        2 => Profile::Avro,
        3 => Profile::KhiproClassic,
        4 => Profile::National,
        5 => Profile::Probhat,
        6 => Profile::Latin,
        7 => Profile::NationalVowels,
        _ => return INVALID,
    };
    match catch_unwind(|| {
        Box::new(BornoSession {
            session: Session::new(profile),
            retired: false,
        })
    }) {
        Ok(session) => {
            // SAFETY: the caller owns the initialized result and releases once.
            unsafe { out.write(Box::into_raw(session)) };
            OK
        }
        Err(_) => INTERNAL,
    }
}

#[no_mangle]
unsafe extern "C" fn borno_session_has_input(session: *const BornoSession) -> u32 {
    if session.is_null() {
        return 0;
    }
    // SAFETY: the same owner and live-handle contract applies to this read.
    let handle = unsafe { &*session };
    u32::from(!handle.retired && handle.session.has_pending_input())
}

#[no_mangle]
unsafe extern "C" fn borno_session_destroy(session: *mut BornoSession) {
    if !session.is_null() {
        // SAFETY: this unique Box came from create and has no live aliases.
        drop(unsafe { Box::from_raw(session) });
    }
}

#[no_mangle]
unsafe extern "C" fn borno_session_step(
    session: *mut BornoSession,
    event: *const BornoEvent,
    out: *mut BornoEdit,
    out_size: usize,
) -> i32 {
    if out.is_null() || out_size != size_of::<BornoEdit>() {
        return INVALID;
    }
    // SAFETY: writable suitably sized output is guaranteed by the C caller;
    // the initialized fields are still empty if validation/processing fails.
    unsafe { out.write(BornoEdit::empty()) };
    if session.is_null() || event.is_null() {
        return INVALID;
    }

    // SAFETY: the ABI guarantees a live unique handle with serialized access,
    // and at least a correctly aligned/readable two-word input header.
    let handle = unsafe { &mut *session };
    if handle.retired {
        return INTERNAL;
    }
    let header = unsafe { event.cast::<Header>().read() };
    if header.abi_version != ABI_VERSION {
        return VERSION;
    }
    if header.struct_size as usize != size_of::<BornoEvent>() {
        return INVALID;
    }
    // SAFETY: the caller guarantees the versioned input struct and its
    // byte span are readable/nonaliasing for the duration of this call.
    let input = unsafe { &*event };
    if input.reserved != 0 || (input.text.len != 0 && input.text.data.is_null()) {
        return INVALID;
    }
    if input.text.len > MAX_EVENT_BYTES {
        return LIMIT;
    }
    if !matches!(input.kind, 1 | 7) && input.text.len != 0 {
        return INVALID;
    }
    let bytes = if input.text.len == 0 {
        &[][..]
    } else {
        // SAFETY: nonempty span is nonnull, bounded and borrowed only here.
        unsafe { slice::from_raw_parts(input.text.data, input.text.len) }
    };
    let event = match input.kind {
        1 => match str::from_utf8(bytes) {
            Ok(text) => Event::Text(text),
            Err(_) => return INVALID,
        },
        2 => Event::Backspace,
        3 => Event::Escape,
        4 => Event::Enter,
        5 => Event::Finalize,
        6 => Event::Reset,
        7 => match bytes {
            [key, layer @ b'0'..=b'3']
                if key.is_ascii_lowercase()
                    || key.is_ascii_digit()
                    || b"`-=[]\\;',./".contains(key) =>
            {
                Event::PhysicalKey {
                    key: *key,
                    shifted: (layer - b'0') & 1 != 0,
                    alt: (layer - b'0') & 2 != 0,
                }
            }
            _ => return INVALID,
        },
        _ => return INVALID,
    };
    match catch_unwind(AssertUnwindSafe(|| pack_edit(handle.session.step(event)))) {
        Ok(edit) => {
            // SAFETY: out is still borrowed exclusively; ownership of the span
            // goes to the caller. Nothing after allocation can unwind here.
            unsafe { out.write(edit) };
            OK
        }
        Err(_) => {
            handle.retired = true;
            // Current draft must not remain available after a reducer failure.
            handle.session = Session::default();
            INTERNAL
        }
    }
}

fn pack_edit(edit: Edit) -> BornoEdit {
    let operation = match edit.operation {
        Operation::None => 0,
        Operation::Mark => 1,
        Operation::ClearMark => 2,
        Operation::Insert => 3,
    };
    let consumed = u32::from(edit.consumed);
    let text = if edit.text.is_empty() {
        Bytes::empty()
    } else {
        let boxed = edit.text.into_bytes().into_boxed_slice();
        let len = boxed.len();
        Bytes {
            data: Box::into_raw(boxed) as *const u8,
            len,
        }
    };
    BornoEdit {
        operation,
        consumed,
        revision: edit.revision,
        text,
    }
}

#[no_mangle]
unsafe extern "C" fn borno_edit_release(edit: *mut BornoEdit, edit_size: usize) {
    if edit.is_null() || edit_size != size_of::<BornoEdit>() {
        return;
    }
    // SAFETY: only an initialized result from step may have a nonempty
    // allocation; it hasn't been released and was never caller-modified.
    let output = unsafe { edit.replace(BornoEdit::empty()) };
    if !output.text.data.is_null() {
        let slice = ptr::slice_from_raw_parts_mut(output.text.data.cast_mut(), output.text.len);
        drop(unsafe { Box::from_raw(slice) });
    }
}
