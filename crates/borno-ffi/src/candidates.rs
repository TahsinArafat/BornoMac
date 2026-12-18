//! Optional suggestion worker bridge. There are no callbacks into Swift or
//! document writes. Raw input is copied only out of a matching live reducer.
use super::{BornoSession, Bytes, ABI_VERSION, INTERNAL, INVALID, OK, VERSION};
use borno_lexicon::{Query, QueryId, Submit, SuggestionWorker, Suggestions, SEED_REVISION};
use std::{panic::catch_unwind, panic::AssertUnwindSafe, ptr};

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
unsafe extern "C" fn borno_candidates_create(
    version: u32,
    out: *mut *mut BornoCandidateWorker,
) -> i32 {
    if out.is_null() {
        return INVALID;
    }
    // SAFETY: out is exclusive, initialized by this call, and correctly aligned.
    unsafe { out.write(ptr::null_mut()) };
    if version != ABI_VERSION {
        return VERSION;
    }
    match catch_unwind(SuggestionWorker::start_seed) {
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
    if worker.is_null() || session.is_null() || token.session == 0 || token.activation == 0 {
        return INVALID;
    }
    // SAFETY: both handles are live and scoped to the same serialized owner.
    let (worker, session) = unsafe { (&mut (*worker).0, &*session) };
    let status = catch_unwind(AssertUnwindSafe(|| {
        let query = (!session.retired)
            .then(|| session.session.suggestion_input(token.composition))
            .flatten()
            .and_then(|(raw, shown)| {
                Query::new(
                    QueryId {
                        session: token.session,
                        activation: token.activation,
                        composition: token.composition,
                        lexicon: SEED_REVISION,
                        settings: 1, // no mutable suggestion settings in this build
                    },
                    raw,
                    shown,
                )
                .ok()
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
