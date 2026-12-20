#ifndef BORNO_H
#define BORNO_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define BORNO_ABI_VERSION 1u
#define BORNO_MAX_EVENT_BYTES 64u

#define BORNO_PROFILE_HOST_KEYS 0u
#define BORNO_PROFILE_BORNO 1u
#define BORNO_PROFILE_AVRO 2u
#define BORNO_PROFILE_KHIPRO_CLASSIC 3u
#define BORNO_PROFILE_NATIONAL 4u /* XKB Jatiya */
#define BORNO_PROFILE_PROBHAT 5u /* XKB Probhat */
#define BORNO_PROFILE_LATIN 6u
#define BORNO_PROFILE_NATIONAL_VOWELS 7u /* XKB + the opt-in BCC vowel shortcuts */

#define BORNO_OK 0
#define BORNO_INVALID 1
#define BORNO_VERSION_MISMATCH 2
#define BORNO_LIMIT 3
#define BORNO_INTERNAL 4

#define BORNO_EVENT_TEXT 1u
#define BORNO_EVENT_BACKSPACE 2u
#define BORNO_EVENT_ESCAPE 3u
#define BORNO_EVENT_ENTER 4u
#define BORNO_EVENT_FINALIZE 5u
#define BORNO_EVENT_RESET 6u
#define BORNO_EVENT_PHYSICAL 7u

#define BORNO_EDIT_NONE 0u
#define BORNO_EDIT_MARK 1u
#define BORNO_EDIT_CLEAR_MARK 2u
#define BORNO_EDIT_INSERT 3u

typedef struct BornoSession BornoSession;

typedef struct {
    const uint8_t *data; /* NULL allowed only if len == 0. Not NUL-terminated. */
    size_t len;
} BornoBytes;

typedef struct {
    uint32_t abi_version;
    uint32_t struct_size;  /* sizeof(BornoEvent) */
    uint32_t kind;
    uint32_t reserved;     /* zero in version 1 */
    /* TEXT: UTF-8. PHYSICAL: exactly two ASCII bytes: unshifted ANSI
     * physical key plus '0' (base), '1' (Shift), '2' (Right Option) or
     * '3' (Shift+Right Option). All other event kinds take no payload. */
    BornoBytes text;
} BornoEvent;

typedef struct {
    uint32_t operation;
    uint32_t consumed;  /* exactly 0 or 1 */
    uint64_t revision;
    BornoBytes text;    /* Rust-owned; valid until released */
} BornoEdit;

/*
 * Status-returning API. All calls are synchronous. A session has exactly one
 * serialized owner; no concurrent or reentrant calls on it, and destroy once.
 * Input buffers must be readable, correctly aligned and live for the call;
 * input and output must not alias. C cannot validate arbitrary pointer lifetimes.
 *
 * On valid out-session storage create clears it before validation. On valid
 * out-edit storage (including exact size) step initializes it empty before
 * checking the event. Release an initialized edit (including an empty one)
 * exactly once before reusing the slot; copy the text first. Do not copy the
 * ownership of the edit or change its byte span. Release zeroes the slot.
 *
 * Event has at least two initialized uint32_t header fields. If struct_size
 * matches version 1, the entire BornoEvent has to be initialized/readable.
 * Mismatched ABI versions are rejected; no silent interpretation of new fields.
 * Output sizes other than sizeof(BornoEdit) are rejected without touching memory.
 *
 * NONE has no text. MARK updates the transient mark, CLEAR_MARK removes it,
 * INSERT replaces it. If consumed == 0, the host still handles the original
 * key: INSERT includes only the buffered word, not the pass-through key.
 * An internal error retires that Rust session. No Swift callback runs from Rust.
 */
uint32_t borno_abi_version(void);
int32_t borno_session_create(uint32_t abi_version, BornoSession **out_session);
/* The original create uses HOST_KEYS. This additive function selects
 * the expanded keyboard profile without changing either ABI struct. */
int32_t borno_session_create_profile(uint32_t abi_version, uint32_t profile,
                                     BornoSession **out_session);
/* 1 if raw input remains (including an invisible pending operator), else 0.
 * A NULL or retired session also returns 0. Check step status separately. */
uint32_t borno_session_has_input(const BornoSession *session);
/* Borrow this session's current phonetic reading only if the exact revision
 * matches and it is a bounded ASCII-letter word. Do not release or retain the
 * span beyond the next session mutation. No host/document text is consulted. */
BornoBytes borno_session_choice_reading(const BornoSession *session, uint64_t revision);
void borno_session_destroy(BornoSession *session);
int32_t borno_session_step(BornoSession *session, const BornoEvent *event,
                           BornoEdit *out_edit, size_t out_edit_size);
void borno_edit_release(BornoEdit *edit, size_t edit_size);

/* Optional offline candidate worker. Creation starts one background thread;
 * seed or bundled pack loading happens there. Call on one serialized owner.
 * Submit may return BUSY without waiting, NO_QUERY for an ineligible or stale
 * draft, and never commits. A caller-scheduled query holds no host object.
 * take transfers a result handle if one is ready; a row span is borrowed
 * until release, and out-of-range returns an empty span. Every nonnull handle
 * is released exactly once. No handle is shared with the worker thread. */
#define BORNO_CANDIDATE_BUSY 5
#define BORNO_CANDIDATE_NO_QUERY 6
typedef struct BornoCandidateWorker BornoCandidateWorker;
typedef struct BornoCandidateResult BornoCandidateResult;

typedef struct {
    uint64_t session;
    uint64_t activation;
    uint64_t composition;
} BornoCandidateToken;

int32_t borno_candidates_create(uint32_t abi_version,
                               BornoCandidateWorker **out_worker);
/* Copies a borrowed, absolute UTF-8 bundle resource path (1..4096 bytes,
 * no NUL). Only the worker attempts to read it. Invalid file/pack falls back
 * to the authored seed without affecting typing. */
int32_t borno_candidates_create_pack(uint32_t abi_version, BornoBytes path,
                                    BornoCandidateWorker **out_worker);
void borno_candidates_destroy(BornoCandidateWorker *worker);
int32_t borno_candidates_submit(BornoCandidateWorker *worker,
                               const BornoSession *session,
                               BornoCandidateToken token);
/* A separate preference generation preserves the original token layout. */
int32_t borno_candidates_submit_settings(BornoCandidateWorker *worker,
                                        const BornoSession *session,
                                        BornoCandidateToken token,
                                        uint64_t settings_generation);
uint64_t borno_candidates_result_settings(const BornoCandidateResult *results);
void borno_candidates_invalidate(BornoCandidateWorker *worker);
BornoCandidateResult *borno_candidates_take(BornoCandidateWorker *worker);
BornoCandidateToken borno_candidates_token(const BornoCandidateResult *results);
uint32_t borno_candidates_count(const BornoCandidateResult *results);
BornoBytes borno_candidates_text(const BornoCandidateResult *results, uint32_t row);
void borno_candidates_release(BornoCandidateResult *results);

#ifdef __cplusplus
}
#endif
#endif
