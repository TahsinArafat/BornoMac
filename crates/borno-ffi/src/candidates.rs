//! Optional suggestion worker bridge. There are no callbacks into Swift or
//! document writes. Raw input is copied only out of a matching live reducer.
use super::{BornoSession, Bytes, ABI_VERSION, INTERNAL, INVALID, OK, VERSION};
use borno_core::Profile;
use borno_lexicon::{Query, QueryId, Submit, SuggestionWorker, Suggestions};
use std::{panic::catch_unwind, panic::AssertUnwindSafe, path::PathBuf, ptr};

const BUSY: i32 = 5;
const NO_QUERY: i32 = 6;

pub struct BornoCandidateWorker(SuggestionWorker);
pub struct BornoCandidateResult(Suggestions);

#[repr(C)]
#[derive(Clone, Copy)]
pub struct BornoCandidateToken {
    session: u64,
    activation: u64,
    composition: u64,
}

const EMPTY_TOKEN: BornoCandidateToken = BornoCandidateToken {
    session: 0,
    activation: 0,
    composition: 0,
};

#[no_mangle]
unsafe extern "C" fn borno_session_choice_reading(
    handle: *const BornoSession,
    revision: u64,
) -> Bytes {
    // SAFETY: the single serialized caller holds a live session for this borrowed read.
    let Some(handle) = (unsafe { handle.as_ref() }) else {
        return Bytes::empty();
    };
    if handle.retired
        || !matches!(
            handle.session.profile(),
            Profile::Borno | Profile::Avro | Profile::KhiproClassic
        )
    {
        return Bytes::empty();
    }
    match handle.session.suggestion_input(revision) {
        Some((raw, _))
            if !raw.is_empty()
                && raw.len() <= borno_lexicon::MAX_READING_BYTES
                && raw.bytes().all(|b| b.is_ascii_alphabetic()) =>
        {
            Bytes {
                data: raw.as_ptr(),
                len: raw.len(),
            }
        }
        _ => Bytes::empty(),
    }
}

#[no_mangle]
unsafe extern "C" fn borno_candidates_create(
    version: u32,
    out: *mut *mut BornoCandidateWorker,
) -> i32 {
    unsafe { create(version, out, SuggestionWorker::start_seed) }
}

#[no_mangle]
unsafe extern "C" fn borno_candidates_create_pack(
    version: u32,
    path: Bytes,
    out: *mut *mut BornoCandidateWorker,
) -> i32 {
    if out.is_null() {
        return INVALID;
    }
    // SAFETY: out is exclusive and live; clear even when path is invalid.
    unsafe { out.write(ptr::null_mut()) };
    if version != ABI_VERSION {
        return VERSION;
    }
    if path.data.is_null() || !(1..=4096).contains(&path.len) {
        return INVALID;
    }
    // SAFETY: the caller's borrowed path span is live through this call.
    let bytes = unsafe { std::slice::from_raw_parts(path.data, path.len) };
    let Ok(path) = std::str::from_utf8(bytes) else {
        return INVALID;
    };
    if path.as_bytes().contains(&0) || !std::path::Path::new(path).is_absolute() {
        return INVALID;
    }
    unsafe {
        create(version, out, || {
            SuggestionWorker::start_pack(PathBuf::from(path))
        })
    }
}

unsafe fn create(
    version: u32,
    out: *mut *mut BornoCandidateWorker,
    start: impl FnOnce() -> std::io::Result<SuggestionWorker> + std::panic::UnwindSafe,
) -> i32 {
    if out.is_null() {
        return INVALID;
    }
    // SAFETY: out is exclusive, initialized by this call, and correctly aligned.
    unsafe { out.write(ptr::null_mut()) };
    if version != ABI_VERSION {
        return VERSION;
    }
    match catch_unwind(start) {
        Ok(Ok(worker)) => {
            // SAFETY: ownership of this allocation is transferred to the caller.
            unsafe { out.write(Box::into_raw(Box::new(BornoCandidateWorker(worker)))) };
            OK
        }
        _ => INTERNAL,
    }
}

#[no_mangle]
unsafe extern "C" fn borno_candidates_destroy(worker: *mut BornoCandidateWorker) {
    if !worker.is_null() {
        // SAFETY: exactly one destroy of the originally owned worker.
        drop(unsafe { Box::from_raw(worker) });
    }
}

#[no_mangle]
unsafe extern "C" fn borno_candidates_submit(
    worker: *mut BornoCandidateWorker,
    session: *const BornoSession,
    token: BornoCandidateToken,
) -> i32 {
    // SAFETY: same handle contract as the extended function.
    unsafe { borno_candidates_submit_settings(worker, session, token, 1) }
}

#[no_mangle]
unsafe extern "C" fn borno_candidates_submit_settings(
    worker: *mut BornoCandidateWorker,
    session: *const BornoSession,
    token: BornoCandidateToken,
    settings: u64,
) -> i32 {
    if worker.is_null()
        || session.is_null()
        || token.session == 0
        || token.activation == 0
        || settings == 0
    {
        return INVALID;
    }
    // SAFETY: both handles are live and scoped to the same serialized owner.
    let (worker, session) = unsafe { (&mut (*worker).0, &*session) };
    let status = catch_unwind(AssertUnwindSafe(|| {
        let query = (!session.retired)
            .then(|| session.session.suggestion_input(token.composition))
            .flatten()
            .and_then(|(raw, shown)| {
                let id = QueryId {
                    session: token.session,
                    activation: token.activation,
                    composition: token.composition,
                    lexicon: worker.revision(),
                    settings,
                };
                match session.session.profile() {
                    Profile::Borno | Profile::HostKeys => Query::new(id, raw, shown)
                        .or_else(|_| Query::written(id, shown))
                        .ok(),
                    Profile::Avro | Profile::KhiproClassic => Query::written(id, shown).ok(),
                    _ => None,
                }
            });
        let Some(query) = query else {
            worker.invalidate();
            return NO_QUERY;
        };
        match worker.try_submit(query) {
            Submit::Queued => OK,
            Submit::Busy => BUSY,
            Submit::DifferentLexicon | Submit::Closed => INTERNAL,
        }
    }));
    status.unwrap_or(INTERNAL)
}

#[no_mangle]
unsafe extern "C" fn borno_candidates_invalidate(worker: *mut BornoCandidateWorker) {
    if !worker.is_null() {
        // SAFETY: only the serialized owner may act on the live handle.
        let _ = catch_unwind(AssertUnwindSafe(|| unsafe { (*worker).0.invalidate() }));
    }
}

#[no_mangle]
unsafe extern "C" fn borno_candidates_take(
    worker: *mut BornoCandidateWorker,
) -> *mut BornoCandidateResult {
    if worker.is_null() {
        return ptr::null_mut();
    }
    // SAFETY: this is the serialized owner of the live worker.
    let result = catch_unwind(AssertUnwindSafe(|| unsafe { (*worker).0.try_take() }));
    match result {
        Ok(Some(result)) => Box::into_raw(Box::new(BornoCandidateResult(result))),
        _ => ptr::null_mut(),
    }
}

#[no_mangle]
unsafe extern "C" fn borno_candidates_token(
    results: *const BornoCandidateResult,
) -> BornoCandidateToken {
    // SAFETY: results is null or a live immutable result allocated by Rust.
    let Some(results) = (unsafe { results.as_ref() }) else {
        return EMPTY_TOKEN;
    };
    let id = results.0.id();
    BornoCandidateToken {
        session: id.session,
        activation: id.activation,
        composition: id.composition,
    }
}

#[no_mangle]
unsafe extern "C" fn borno_candidates_result_settings(results: *const BornoCandidateResult) -> u64 {
    // SAFETY: results is null or live for this borrowed read.
    unsafe { results.as_ref() }.map_or(0, |result| result.0.id().settings)
}

#[no_mangle]
unsafe extern "C" fn borno_candidates_count(results: *const BornoCandidateResult) -> u32 {
    // SAFETY: results is null or a live immutable result allocated by Rust.
    unsafe { results.as_ref() }.map_or(0, |result| result.0.options().len() as u32)
}

#[no_mangle]
unsafe extern "C" fn borno_candidates_text(
    results: *const BornoCandidateResult,
    row: u32,
) -> Bytes {
    // SAFETY: results is null or live; the text may not outlive that result.
    unsafe { results.as_ref() }
        .and_then(|result| result.0.options().get(row as usize))
        .map_or_else(Bytes::empty, |option| Bytes {
            data: option.text.as_ptr(),
            len: option.text.len(),
        })
}

#[no_mangle]
unsafe extern "C" fn borno_candidates_release(results: *mut BornoCandidateResult) {
    if !results.is_null() {
        // SAFETY: this is the single release of the allocated result.
        drop(unsafe { Box::from_raw(results) });
    }
}
