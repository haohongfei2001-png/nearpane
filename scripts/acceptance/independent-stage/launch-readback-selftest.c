#include "../../../Engine/nearpane-window-engine/src/spaces/launch-readback.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    // Real 19dc5f6d crash-preparation probe. The queue took 60 us, the order
    // finished on time, and the old timeout fired during CATransaction flush.
    const uint64_t start = UINT64_C(2032264195333);
    const uint64_t order = UINT64_C(2032534487083);
    const uint64_t wake = start + 327977000;
    const uint64_t finish = start + 409417000;
    const uint64_t budget = UINT64_C(300000000);
    assert(np_launch_phase_left(start, wake) == 0);
    assert(np_launch_readback_left(1, start, order, wake) == 242314750);
    assert(np_launch_readback_left(1, start, order, wake) > finish - wake);
    assert(np_launch_readback_left(1, start, order, finish) == order + budget - finish);
    assert(np_launch_readback_left(1, start, order, order + budget - 1) == 1);
    assert(np_launch_readback_left(1, start, order, order + budget) == 0);
    assert(np_launch_readback_left(1, start, order, order + budget + 1) == 0);
    assert(np_launch_readback_left(1, start, 0, wake) == 0);
    assert(np_launch_readback_left(1, start, start - 1, wake) == 0);
    assert(np_launch_readback_left(1, start, order, order - 1) == 0);
    assert(np_launch_readback_left(1, start, start + budget, wake) == 0);
    assert(np_launch_readback_left(1, start, start + budget - 1, start + budget) == budget - 1);
    assert(np_launch_readback_left(1, UINT64_MAX - 10, UINT64_MAX, 1) == 0);
    for (unsigned op = 0; op <= 4; ++op)
        if (op != 1) assert(np_launch_readback_left(op, start, order, wake) == 0);
    // 954f521d: setup finished at 293.260 ms. The last focus read took
    // another 18.051 ms. A wake at 300 ms must not cancel that one order.
    const uint64_t queued = UINT64_C(1957301691958);
    const uint64_t ready = UINT64_C(1957594951833);
    const uint64_t checked = UINT64_C(1957613003250);
    assert(np_launch_open_left(1, queued, ready, 0, queued + budget) == ready - queued);
    assert(np_launch_open_left(1, queued, ready, 0, checked) == budget - (checked - ready));
    assert(np_launch_open_left(1, queued, ready, checked, checked) == 2 * budget - (checked - queued));
    assert(np_launch_open_left(1, queued, ready, checked, queued + 2 * budget - 1) == 1);
    assert(!np_launch_open_left(1, queued, ready, checked, queued + 2 * budget));
    assert(!np_launch_open_left(1, queued, 0, 0, checked));
    assert(!np_launch_open_left(1, queued, queued + budget, 0, checked));
    assert(!np_launch_open_left(1, queued, queued - 1, 0, checked));
    assert(!np_launch_open_left(1, queued, ready, 0, ready - 1));
    assert(!np_launch_open_left(1, queued, ready, ready - 1, checked));
    assert(!np_launch_open_left(1, queued, ready, 0, ready + budget));
    assert(!np_launch_open_left(1, queued, ready, ready + budget, ready + budget));
    assert(!np_launch_open_left(1, UINT64_MAX - 10, UINT64_MAX, 0, 1));
    for (unsigned op = 0; op <= 4; ++op)
        if (op != 1) assert(!np_launch_open_left(op, queued, ready, 0, checked));
    puts("launch readback deadlines passed");
    return 0;
}
