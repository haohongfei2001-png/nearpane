#include <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>
#include <string.h>

// Linked only into the full Swift Testing bundle. AppKit tracking may stop a
// pass of CFRunLoopRun, causing Swift's async main to exit 0 mid-suite.
// Run outside the dispatch queue so MainActor work can continue. Swift
// Testing owns process exit and its status, including failures.
__attribute__((constructor)) static void installTestLoop(void) {
    const char *enabled = getenv("NEARPANE_SWIFTPM_TEST_LOOP");
    if (!enabled || strcmp(enabled, "1") != 0) return;
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopDefaultMode, ^{
        for (;;) {
            if (CFRunLoopRunInMode(kCFRunLoopDefaultMode, 10, false) == kCFRunLoopRunFinished)
                return;
        }
    });
}
