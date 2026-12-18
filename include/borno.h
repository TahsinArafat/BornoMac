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
    BornoBytes text;       /* only BORNO_EVENT_TEXT accepts payload; valid UTF-8 */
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
void borno_session_destroy(BornoSession *session);
int32_t borno_session_step(BornoSession *session, const BornoEvent *event,
                           BornoEdit *out_edit, size_t out_edit_size);
void borno_edit_release(BornoEdit *edit, size_t edit_size);

#ifdef __cplusplus
}
#endif
#endif
