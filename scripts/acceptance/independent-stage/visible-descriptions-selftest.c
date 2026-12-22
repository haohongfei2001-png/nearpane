// Exercise the exact join without relying on a window closing between two system calls.
#include <assert.h>
#include "../../../Sources/CReadOnlySpaces/ReadOnlySpaces.c"

static CFDictionaryRef description(int64_t id) {
    CFNumberRef number = CFNumberCreate(NULL, kCFNumberSInt64Type, &id);
    const void *keys[] = { kCGWindowNumber }, *values[] = { number };
    CFDictionaryRef row = CFDictionaryCreate(NULL, keys, values, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(number);
    return row;
}

int main(void) {
    const void *ids[] = { (void *)(uintptr_t)52, (void *)(uintptr_t)55 };
    CFArrayRef selected = CFArrayCreate(NULL, ids, 2, NULL);
    CFMutableArrayRef rows = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    CFArrayRef noIDs = CFArrayCreate(NULL, NULL, 0, NULL);
    CFArrayRef empty = orderedVisibleDescriptions(noIDs, rows);
    assert(empty && CFArrayGetCount(empty) == 0);
    assert(!orderedVisibleDescriptions(selected, NULL));
    assert(!orderedVisibleDescriptions(selected, rows));

    CFDictionaryRef a = description(52), b = description(55), other = description(56);
    CFArrayAppendValue(rows, b);
    assert(!orderedVisibleDescriptions(selected, rows));
    CFArrayAppendValue(rows, a);
    CFArrayRef ordered = orderedVisibleDescriptions(selected, rows);
    assert(ordered && CFArrayGetValueAtIndex(ordered, 0) == a && CFArrayGetValueAtIndex(ordered, 1) == b);
    CFArraySetValueAtIndex(rows, 1, b);
    assert(!orderedVisibleDescriptions(selected, rows));
    CFArraySetValueAtIndex(rows, 1, other);
    assert(!orderedVisibleDescriptions(selected, rows));
    CFArraySetValueAtIndex(rows, 1, kCFBooleanFalse);
    assert(!orderedVisibleDescriptions(selected, rows));

    CFRelease(ordered); CFRelease(empty); CFRelease(noIDs); CFRelease(selected);
    CFRelease(rows); CFRelease(a); CFRelease(b); CFRelease(other);
    return 0;
}
