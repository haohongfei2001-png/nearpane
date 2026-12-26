#pragma once
#include <stdint.h>

// All stamps come from the same monotonic clock. Subtract only after checking
// their order so neither a backwards stamp nor integer wrap buys more time.
#define NP_LAUNCH_PHASE_NS UINT64_C(300000000)
static inline uint64_t np_launch_phase_left(uint64_t start, uint64_t now) {
    if (now < start || now - start >= NP_LAUNCH_PHASE_NS) return 0;
    return NP_LAUNCH_PHASE_NS - (now - start);
}

// Only a completed, on-time order may finish its flush and identity reads.
// The second budget starts at orderFront's return, never at the wait timeout.
static inline uint64_t np_launch_readback_left(uint32_t op, uint64_t enqueued,
                                              uint64_t ordered, uint64_t now) {
    if (op != 1 || !ordered || !np_launch_phase_left(enqueued, ordered)) return 0;
    return np_launch_phase_left(ordered, now);
}

// Only an on-time, configured, invisible probe may finish its final focus
// guard and issue its single order. Neither a wake nor a poll resets a clock.
// The entire Open still has at most two phases of wall time.
static inline uint64_t np_launch_open_left(uint32_t op, uint64_t enqueued,
                                          uint64_t configured, uint64_t ordered, uint64_t now) {
    if (op != 1 || !configured || !np_launch_phase_left(enqueued, configured) ||
        now < configured || now - enqueued >= 2 * NP_LAUNCH_PHASE_NS) return 0;
    uint64_t total = 2 * NP_LAUNCH_PHASE_NS - (now - enqueued);
    uint64_t left = ordered ? np_launch_readback_left(op, configured, ordered, now)
                            : np_launch_phase_left(configured, now);
    return left < total ? left : total;
}
