/* Exercise the production reader using real CF objects and injected read-only
 * system responses. No WindowServer enumeration, AX requests or window writes. */
#include "../../../Engine/nearpane-window-engine/src/spaces/departure-identity.h"
#include <stdio.h>

static unsigned passed, failed;
static void check(const char *name, bool condition) {
    if (condition) passed++;
    else { failed++; fprintf(stderr, "FAIL: %s\n", name); }
}
typedef struct {
    CFTypeRef descriptions;
    uint64_t births[2];
    unsigned description_calls, birth_calls;
    bool exact_target;
    int32_t birth_pids[2];
} Fixture;
static CFArrayRef descriptions(CFArrayRef ids, void *context) {
    Fixture *fixture = context;
    fixture->description_calls++;
    fixture->exact_target = CFArrayGetCount(ids) == 1 &&
        (uintptr_t)CFArrayGetValueAtIndex(ids, 0) == 55;
    return fixture->descriptions ? (CFArrayRef)CFRetain(fixture->descriptions) : NULL;
}
static uint64_t process_birth(int32_t pid, void *context) {
    Fixture *fixture = context;
    unsigned index = fixture->birth_calls++;
    if (index >= 2) return 0;
    fixture->birth_pids[index] = pid;
    return fixture->births[index];
}
static CFNumberRef integer(int64_t value) {
    return CFNumberCreate(NULL, kCFNumberSInt64Type, &value);
}
static CFDictionaryRef row(CFTypeRef number, CFTypeRef pid) {
    const void *keys[] = {kCGWindowNumber, kCGWindowOwnerPID};
    const void *values[] = {number, pid};
    return CFDictionaryCreate(NULL, keys, values, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
}
static CFArrayRef array(CFTypeRef item, CFIndex count) {
    const void *values[] = {item, item};
    return CFArrayCreate(NULL, values, count, &kCFTypeArrayCallBacks);
}
static NPStageDepartureRead read_fixture(Fixture *fixture) {
    fixture->description_calls = fixture->birth_calls = 0;
    fixture->exact_target = false;
    return np_stage_read_departure(55, 42, 900, (NPStageDepartureReader){fixture, descriptions, process_birth, NULL});
}
static void malformed_row(const char *name, CFTypeRef number, CFTypeRef pid) {
    CFDictionaryRef value = row(number, pid);
    CFArrayRef rows = array(value, 1);
    Fixture fixture = {.descriptions = rows, .births = {900, 900}};
    check(name, read_fixture(&fixture).state == -1 && fixture.birth_calls == 0 && fixture.exact_target);
    CFRelease(rows); CFRelease(value);
}

int main(void) {
    CFNumberRef number = integer(55), pid = integer(42);
    CFDictionaryRef original = row(number, pid);
    CFArrayRef rows = array(original, 1);
    Fixture fixture = {.descriptions = rows, .births = {900, 900}};
    NPStageDepartureRead result = read_fixture(&fixture);
    check("original lifetime is retained without geometry or onscreen metadata", result.state == 0);
    check("one targeted description request only", fixture.description_calls == 1 && fixture.exact_target);
    check("paired kernel birth reads of the described owner", fixture.birth_calls == 2 && fixture.birth_pids[0] == 42 && fixture.birth_pids[1] == 42);
    check("diagnostics remain disabled without a clock", result.began == 0 && result.ended == 0);
    fixture.births[0] = fixture.births[1] = 901;
    check("same PID with a new kernel birth positively retires the original", read_fixture(&fixture).state == 1 && fixture.birth_calls == 2);
    fixture.births[0] = 900;
    check("birth changes during observation remain unknown", read_fixture(&fixture).state == -1);
    fixture.births[0] = 0; fixture.births[1] = 900;
    check("unavailable opening birth remains unknown", read_fixture(&fixture).state == -1);
    fixture.births[0] = 900; fixture.births[1] = 0;
    check("unavailable closing birth remains unknown", read_fixture(&fixture).state == -1);
    fixture.births[0] = fixture.births[1] = 0;
    check("two missing births do not establish departure", read_fixture(&fixture).state == -1);
    fixture.births[0] = fixture.births[1] = 900;

    CFNumberRef other_pid = integer(43);
    CFDictionaryRef replacement = row(number, other_pid);
    CFArrayRef replacement_rows = array(replacement, 1);
    fixture.descriptions = replacement_rows;
    check("a positively described other process establishes replacement", read_fixture(&fixture).state == 1);
    check("replacement owner itself gets both kernel checks", fixture.birth_pids[0] == 43 && fixture.birth_pids[1] == 43 && fixture.birth_calls == 2);
    CFArrayRef empty = array(NULL, 0);
    fixture.descriptions = empty;
    check("complete empty target result establishes absence", read_fixture(&fixture).state == 1 && fixture.birth_calls == 0 && fixture.exact_target);
    fixture.descriptions = NULL;
    check("unavailable descriptions never establish absence", read_fixture(&fixture).state == -1);
    fixture.descriptions = original;
    check("non-array result remains unknown", read_fixture(&fixture).state == -1 && fixture.birth_calls == 0);
    CFArrayRef duplicated = array(original, 2);
    fixture.descriptions = duplicated;
    check("duplicate description is ambiguous", read_fixture(&fixture).state == -1 && fixture.birth_calls == 0);
    CFArrayRef malformed = array(kCFNull, 1);
    fixture.descriptions = malformed;
    check("non-dictionary row remains unknown", read_fixture(&fixture).state == -1 && fixture.birth_calls == 0);

    CFNumberRef wrong = integer(56), zero = integer(0), negative = integer(-42), overflow = integer((int64_t)INT32_MAX + 1), system_pid = integer(1);
    double fractional = 42.0;
    CFNumberRef floating = CFNumberCreate(NULL, kCFNumberDoubleType, &fractional);
    malformed_row("another CG window cannot replace the requested identity", wrong, pid);
    malformed_row("boolean is not a window ID", kCFBooleanTrue, pid);
    malformed_row("zero window ID is invalid", zero, pid);
    malformed_row("missing owner is unavailable", number, kCFNull);
    malformed_row("boolean is not a process ID", number, kCFBooleanTrue);
    malformed_row("float process ID is not coerced", number, floating);
    malformed_row("negative process ID is invalid", number, negative);
    malformed_row("out-of-range process ID is invalid", number, overflow);
    malformed_row("system process is not an ordinary owner", number, system_pid);

    fixture.descriptions = rows; fixture.description_calls = 0;
    NPStageDepartureReader reader = {&fixture, descriptions, process_birth, NULL};
    check("zero requested window cannot trigger a system read", np_stage_read_departure(0,42,900,reader).state == -1 && fixture.description_calls == 0);
    check("invalid requested owner cannot trigger a system read", np_stage_read_departure(55,1,900,reader).state == -1 && fixture.description_calls == 0);
    check("missing expected lifetime cannot trigger a system read", np_stage_read_departure(55,42,0,reader).state == -1 && fixture.description_calls == 0);

    CFRelease(floating); CFRelease(system_pid); CFRelease(overflow); CFRelease(negative); CFRelease(zero); CFRelease(wrong);
    CFRelease(malformed); CFRelease(duplicated); CFRelease(empty); CFRelease(replacement_rows); CFRelease(replacement); CFRelease(other_pid);
    CFRelease(rows); CFRelease(original); CFRelease(pid); CFRelease(number);
    printf("{\"passed\":%u,\"failed\":%u,\"windowWrites\":0,\"systemEnumeration\":0}\n", passed, failed);
    return failed ? 1 : 0;
}
