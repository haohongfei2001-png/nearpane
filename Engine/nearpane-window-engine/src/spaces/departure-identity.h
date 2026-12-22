#ifndef NP_SPACES_DEPARTURE_IDENTITY_H
#define NP_SPACES_DEPARTURE_IDENTITY_H
#include <CoreGraphics/CoreGraphics.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdbool.h>
#include <stdint.h>
#include <limits.h>

/* Departure is an identity question, not a visibility observation. The only
 * external reads here are one exact-window description and paired kernel
 * process births. The caller still needs its complete original AX/CG window
 * witness before observing health or issuing any operation. */
typedef struct {
    void *context;
    CFArrayRef (*copy_descriptions)(CFArrayRef, void *);
    uint64_t (*process_birth)(int32_t, void *);
    double (*uptime)(void *); /* Optional diagnostics, no reads when NULL. */
} NPStageDepartureReader;
typedef struct {
    int32_t state; /* 1: positively departed/replaced; 0: original; -1: unknown. */
    const char *phase;
    double began, ended, description_ms, birth_ms;
} NPStageDepartureRead;

static inline bool np_stage_departure_integer(CFTypeRef value, uint64_t *out) {
    if (!value || CFGetTypeID(value) != CFNumberGetTypeID() ||
        CFNumberIsFloatType((CFNumberRef)value)) return false;
    int64_t number = 0;
    if (!CFNumberGetValue((CFNumberRef)value, kCFNumberSInt64Type, &number) || number <= 0) return false;
    *out = (uint64_t)number;
    return true;
}

static inline NPStageDepartureRead np_stage_read_departure(uint32_t number, int32_t pid, uint64_t started,
                                                           NPStageDepartureReader reader) {
    NPStageDepartureRead result = {.state = -1, .phase = "arguments"};
    CFArrayRef ids = NULL, rows = NULL;
    double phase_began = 0;
    if (reader.uptime) result.began = reader.uptime(reader.context);
    if (!number || pid <= 1 || !started || !reader.copy_descriptions || !reader.process_birth) goto done;
    const void *raw = (const void *)(uintptr_t)number;
    result.phase = "id-array";
    ids = CFArrayCreate(NULL, &raw, 1, NULL);
    if (!ids) goto done;
    result.phase = "description";
    if (reader.uptime) phase_began = reader.uptime(reader.context);
    rows = reader.copy_descriptions(ids, reader.context);
    if (reader.uptime) result.description_ms = (reader.uptime(reader.context) - phase_began) * 1000;
    if (!rows || CFGetTypeID(rows) != CFArrayGetTypeID() || CFArrayGetCount(rows) > 1) goto done;
    if (CFArrayGetCount(rows) == 0) {
        result.state = 1; result.phase = "absent"; goto done;
    }
    result.phase = "description-identity";
    CFDictionaryRef row = (CFDictionaryRef)CFArrayGetValueAtIndex(rows, 0);
    uint64_t observed_number = 0, observed_pid = 0;
    if (!row || CFGetTypeID(row) != CFDictionaryGetTypeID() ||
        !np_stage_departure_integer(CFDictionaryGetValue(row, kCGWindowNumber), &observed_number) || observed_number != number ||
        !np_stage_departure_integer(CFDictionaryGetValue(row, kCGWindowOwnerPID), &observed_pid) ||
        observed_pid <= 1 || observed_pid > INT32_MAX) goto done;
    result.phase = "process-birth";
    if (reader.uptime) phase_began = reader.uptime(reader.context);
    uint64_t first = reader.process_birth((int32_t)observed_pid, reader.context);
    uint64_t last = reader.process_birth((int32_t)observed_pid, reader.context);
    if (reader.uptime) result.birth_ms = (reader.uptime(reader.context) - phase_began) * 1000;
    if (!first || first != last) goto done;
    result.state = observed_pid != (uint64_t)pid || first != started ? 1 : 0;
    result.phase = result.state ? "replaced" : "original";
done:
    if (rows) CFRelease(rows);
    if (ids) CFRelease(ids);
    if (reader.uptime) result.ended = reader.uptime(reader.context);
    return result;
}
#endif
