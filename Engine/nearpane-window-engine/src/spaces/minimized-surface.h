#ifndef NP_SPACES_MINIMIZED_SURFACE_H
#define NP_SPACES_MINIMIZED_SURFACE_H
#include <stdint.h>
#include <stdbool.h>
#include <math.h>

/* Read-only proof for an already retained, previously standard AX receiver.
 * This is never a replacement CG row and never an admission/binding API. Each
 * callback reads the same original receiver and complete native lists anew. */
typedef struct {
    bool original_binding;
    int32_t ax_pid;
    uint32_t ax_number;
    uint64_t birth_before, birth_after;
    int32_t minimized_before, minimized_after;
    int32_t description, onscreen; /* exact complete empty CG / absent ID: 0 */
    int32_t forward_count, target_matches, other_matches;
    uint64_t forward;
    double rect[4];
} NPStageMinimizedSurfaceSample;
typedef bool (*NPStageMinimizedSurfaceRead)(void *, NPStageMinimizedSurfaceSample *);

static inline bool np_stage_minimized_sample_matches(const NPStageMinimizedSurfaceSample *sample,
    uint32_t number, int32_t pid, uint64_t started, uint64_t target) {
    if (!sample->original_binding || sample->ax_pid != pid || sample->ax_number != number ||
        sample->birth_before != started || sample->birth_after != started ||
        sample->minimized_before != 1 || sample->minimized_after != 1 ||
        sample->description != 0 || sample->onscreen != 0 ||
        sample->forward_count != 1 || sample->forward != target ||
        sample->target_matches != 1 || sample->other_matches != 0) return false;
    for (unsigned i = 0; i < 4; i++) if (!isfinite(sample->rect[i])) return false;
    return sample->rect[2] > 0 && sample->rect[3] > 0;
}

static inline bool np_stage_read_minimized_surface(uint32_t number, int32_t pid, uint64_t started,
    uint64_t target, void *context, NPStageMinimizedSurfaceRead read, double rect[4]) {
    if (!number || pid <= 1 || !started || !target || !context || !read || !rect) return false;
    NPStageMinimizedSurfaceSample first = {0}, second = {0};
    if (!read(context, &first) || !np_stage_minimized_sample_matches(&first, number, pid, started, target) ||
        !read(context, &second) || !np_stage_minimized_sample_matches(&second, number, pid, started, target)) return false;
    for (unsigned i = 0; i < 4; i++) if (first.rect[i] != second.rect[i]) return false;
    for (unsigned i = 0; i < 4; i++) rect[i] = second.rect[i];
    return true;
}
#endif
