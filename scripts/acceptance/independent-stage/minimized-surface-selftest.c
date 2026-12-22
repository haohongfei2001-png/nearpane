/* Exercise the production paired proof, without AX/WindowServer writes. The
 * injected samples represent separate complete native observations of the same
 * retained receiver, never a fabricated positive CG description. */
#include "../../../Engine/nearpane-window-engine/src/spaces/minimized-surface.h"
#include <stdio.h>

typedef struct {
    NPStageMinimizedSurfaceSample samples[2];
    bool available[2];
    unsigned calls;
} Fixture;
static unsigned passed, failed;
static void check(const char *name, bool value) {
    if (value) passed++;
    else { failed++; fprintf(stderr, "FAIL: %s\n", name); }
}
static Fixture fixture(uint64_t target) {
    NPStageMinimizedSurfaceSample sample = {
        .original_binding = true, .ax_pid = 42, .ax_number = 55,
        .birth_before = 900, .birth_after = 900,
        .minimized_before = 1, .minimized_after = 1,
        .description = 0, .onscreen = 0,
        .forward_count = 1, .target_matches = 1, .other_matches = 0,
        .forward = target, .rect = {100, 200, 640, 480}
    };
    return (Fixture){.samples = {sample, sample}, .available = {true, true}};
}
static bool read_sample(void *context, NPStageMinimizedSurfaceSample *sample) {
    Fixture *value = context;
    unsigned index = value->calls++;
    if (index >= 2 || !value->available[index]) return false;
    *sample = value->samples[index];
    return true;
}
static bool proof(Fixture *value, uint64_t target, double result[4]) {
    return np_stage_read_minimized_surface(55, 42, 900, target, value, read_sample, result);
}

int main(void) {
    for (unsigned hidden = 0; hidden < 2; hidden++) {
        uint64_t target = hidden ? 1001 : 10;
        Fixture value = fixture(target);
        double result[4] = {-1, -1, -1, -1};
        check(hidden ? "hidden membership accepts two positive original minimized reads" :
            "home membership accepts two positive original minimized reads", proof(&value, target, result));
        check("both separate reads complete before frame is published", value.calls == 2 &&
            result[0] == 100 && result[1] == 200 && result[2] == 640 && result[3] == 480);
    }
    /* Every bad observation is tested both as the opening sample and after a
     * fully positive first sample. A previous good sample cannot cover a loss. */
    const char *names[] = {
        "native operation unavailable", "original AX binding replaced", "AX owner changed",
        "AX window number changed", "kernel birth changed before read", "kernel birth changed after read",
        "not minimized on entry", "no minimized result on exit", "nil or malformed CG result",
        "positive CG row must use the ordinary reader", "target visible in complete on-screen list",
        "on-screen list unavailable", "forward membership missing", "multiple forward memberships",
        "forward membership wrong", "target reverse membership missing", "duplicate reverse entry",
        "other Space still contains target", "target reverse query unavailable", "other query unavailable",
        "non-finite frame", "zero-size frame", "negative-size frame"
    };
    for (unsigned slot = 0; slot < 2; slot++) {
        for (unsigned fault = 0; fault < sizeof(names) / sizeof(names[0]); fault++) {
            Fixture value = fixture(1001);
            NPStageMinimizedSurfaceSample *sample = &value.samples[slot];
            switch (fault) {
                case 0: value.available[slot] = false; break;
                case 1: sample->original_binding = false; break;
                case 2: sample->ax_pid++; break;
                case 3: sample->ax_number++; break;
                case 4: sample->birth_before++; break;
                case 5: sample->birth_after = 0; break;
                case 6: sample->minimized_before = 0; break;
                case 7: sample->minimized_after = -1; break;
                case 8: sample->description = -1; break;
                case 9: sample->description = 1; break;
                case 10: sample->onscreen = 1; break;
                case 11: sample->onscreen = -1; break;
                case 12: sample->forward_count = 0; break;
                case 13: sample->forward_count = 2; break;
                case 14: sample->forward = 10; break;
                case 15: sample->target_matches = 0; break;
                case 16: sample->target_matches = 2; break;
                case 17: sample->other_matches = 1; break;
                case 18: sample->target_matches = -1; break;
                case 19: sample->other_matches = -1; break;
                case 20: sample->rect[0] = NAN; break;
                case 21: sample->rect[2] = 0; break;
                case 22: sample->rect[3] = -1; break;
            }
            double result[4] = {-1, -1, -1, -1};
            check(names[fault], !proof(&value, 1001, result) && value.calls == slot + 1 &&
                result[0] == -1 && result[1] == -1 && result[2] == -1 && result[3] == -1);
        }
    }
    for (unsigned axis = 0; axis < 4; axis++) {
        Fixture value = fixture(10);
        value.samples[1].rect[axis] += 1;
        double result[4] = {-1, -1, -1, -1};
        check("frame changes between two positive reads never publish", !proof(&value, 10, result) &&
            value.calls == 2 && result[0] == -1 && result[3] == -1);
    }
    Fixture value = fixture(10);
    double result[4] = {-1, -1, -1, -1};
    check("invalid target cannot invoke native reader", !proof(&value, 0, result) && value.calls == 0);
    check("invalid original process cannot invoke native reader",
        !np_stage_read_minimized_surface(55, 1, 900, 10, &value, read_sample, result) && value.calls == 0);
    printf("minimized-surface-selftest: %u passed, %u failed\n", passed, failed);
    return failed ? 1 : 0;
}
