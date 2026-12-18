#include "borno.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

_Static_assert(sizeof(BornoEvent) == 32, "event ABI layout on 64-bit Apple Silicon");
_Static_assert(sizeof(BornoEdit) == 32, "edit ABI layout on 64-bit Apple Silicon");

static BornoEvent event(uint32_t kind, const char *bytes) {
    return (BornoEvent){
        .abi_version = BORNO_ABI_VERSION, .struct_size = sizeof(BornoEvent), .kind = kind,
        .text = {(const uint8_t *)bytes, bytes ? strlen(bytes) : 0}
    };
}

static void expect_edit(BornoSession *session, BornoEvent input, uint32_t kind,
                        uint32_t consumed, const char *text) {
    BornoEdit result;
    assert(borno_session_step(session, &input, &result, sizeof(result)) == BORNO_OK);
    assert(result.operation == kind && result.consumed == consumed);
    assert(result.text.len == strlen(text));
    if (result.text.len) {
        assert(result.text.data && memcmp(result.text.data, text, result.text.len) == 0);
    } else {
        assert(!result.text.data);
    }
    borno_edit_release(&result, sizeof(result));
    assert(!result.text.data && !result.text.len && result.operation == BORNO_EDIT_NONE);
}

static void expect_error(BornoSession *session, BornoEvent input, int32_t error) {
    BornoEdit result;
    assert(borno_session_step(session, &input, &result, sizeof(result)) == error);
    assert(!result.text.data && !result.text.len && result.operation == BORNO_EDIT_NONE);
    borno_edit_release(&result, sizeof(result));
}

int main(void) {
    assert(borno_abi_version() == BORNO_ABI_VERSION);
    BornoSession *a = NULL, *b = NULL;
    assert(borno_session_create(999, &a) == BORNO_VERSION_MISMATCH && !a);
    assert(borno_session_create(BORNO_ABI_VERSION, NULL) == BORNO_INVALID);
    assert(borno_session_create(BORNO_ABI_VERSION, &a) == BORNO_OK);
    assert(borno_session_create(BORNO_ABI_VERSION, &b) == BORNO_OK);
    expect_edit(a, event(BORNO_EVENT_TEXT, "k"), BORNO_EDIT_MARK, 1, "ক");
    expect_edit(b, event(BORNO_EVENT_TEXT, "m"), BORNO_EDIT_MARK, 1, "ম");
    expect_edit(a, event(BORNO_EVENT_TEXT, "h"), BORNO_EDIT_MARK, 1, "খ");
    expect_edit(b, event(BORNO_EVENT_TEXT, "a"), BORNO_EDIT_MARK, 1, "মা");

    BornoEvent bad_version = event(BORNO_EVENT_ESCAPE, NULL);
    bad_version.abi_version++;
    expect_error(a, bad_version, BORNO_VERSION_MISMATCH);
    BornoEvent bad_event_size = event(BORNO_EVENT_ESCAPE, NULL);
    bad_event_size.struct_size--;
    expect_error(a, bad_event_size, BORNO_INVALID);
    BornoEvent reserved = event(BORNO_EVENT_ESCAPE, NULL);
    reserved.reserved = 1;
    expect_error(a, reserved, BORNO_INVALID);
    expect_error(a, event(41, NULL), BORNO_INVALID);
    expect_error(a, event(BORNO_EVENT_ESCAPE, "x"), BORNO_INVALID);
    expect_error(a, event(BORNO_EVENT_TEXT, "\xC0\xAF"), BORNO_INVALID);
    BornoEvent bad_pointer = event(BORNO_EVENT_TEXT, NULL);
    bad_pointer.text.len = 3;
    expect_error(a, bad_pointer, BORNO_INVALID);
    char too_long[BORNO_MAX_EVENT_BYTES + 2];
    memset(too_long, 'a', sizeof(too_long) - 1);
    too_long[sizeof(too_long) - 1] = 0;
    expect_error(a, event(BORNO_EVENT_TEXT, too_long), BORNO_LIMIT);
    BornoEdit untouched = { .revision = 991 };
    assert(borno_session_step(a, &bad_pointer, &untouched, sizeof(untouched) - 1) == BORNO_INVALID);
    assert(untouched.revision == 991);

    // Failed inputs did not modify either live composition.
    expect_edit(b, event(BORNO_EVENT_ESCAPE, NULL), BORNO_EDIT_CLEAR_MARK, 1, "");
    expect_edit(a, event(BORNO_EVENT_TEXT, "!"), BORNO_EDIT_INSERT, 1, "খ!");
    expect_edit(a, event(BORNO_EVENT_ENTER, NULL), BORNO_EDIT_NONE, 0, "");
    expect_edit(a, event(BORNO_EVENT_TEXT, "🙂"), BORNO_EDIT_NONE, 0, "");
    BornoSession *rich = NULL;
    assert(borno_session_create_profile(BORNO_ABI_VERSION, 57, &rich) == BORNO_INVALID && !rich);
    assert(borno_session_create_profile(BORNO_ABI_VERSION, BORNO_PROFILE_BORNO, &rich) == BORNO_OK);
    assert(!borno_session_has_input(rich));
    expect_edit(rich, event(BORNO_EVENT_TEXT, "1"), BORNO_EDIT_MARK, 1, "১");
    assert(borno_session_has_input(rich));
    expect_edit(rich, event(BORNO_EVENT_ENTER, NULL), BORNO_EDIT_INSERT, 1, "১");
    assert(!borno_session_has_input(rich));
    expect_edit(rich, event(BORNO_EVENT_TEXT, "o"), BORNO_EDIT_MARK, 1, "অ");
    expect_edit(rich, event(BORNO_EVENT_TEXT, "`"), BORNO_EDIT_CLEAR_MARK, 1, "");
    assert(borno_session_has_input(rich));  // invisible operator is still editable
    expect_edit(rich, event(BORNO_EVENT_BACKSPACE, NULL), BORNO_EDIT_MARK, 1, "অ");
    expect_edit(rich, event(BORNO_EVENT_ESCAPE, NULL), BORNO_EDIT_CLEAR_MARK, 1, "");
    assert(!borno_session_has_input(rich));
    borno_session_destroy(rich);
    borno_session_destroy(a);
    borno_session_destroy(b);
    borno_session_destroy(NULL);
    puts("PASS C ABI: layout, lifetimes, independent sessions, UTF-8, bounds, version and error recovery");
}
