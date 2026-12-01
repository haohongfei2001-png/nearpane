#ifndef NEARPANE_AX_WINDOW_NUMBER_ABI_H
#define NEARPANE_AX_WINDOW_NUMBER_ABI_H

#include <stddef.h>

// Parse kern.osversion, including its trailing NUL, not the macOS marketing
// version. This permits a bounded AX-only symbol attempt; it grants neither
// Space ABI support nor window identity. The caller also requires arm64.
static inline int NPAXWindowNumberABIAllowsBuild(const char * _Nullable build, size_t length) {
    if (!build || length < 5 || length > 64 || build[length - 1] != '\0') return 0;
    if (build[0] != '2' || (build[1] != '5' && build[1] != '6') ||
        build[2] < 'A' || build[2] > 'Z') return 0;
    size_t index = 3;
    while (index < length - 1 && build[index] >= '0' && build[index] <= '9') index++;
    if (index == 3) return 0;
    if (index == length - 1) return 1;
    // Apple seed builds may append one lowercase suffix, e.g. 26A5187e.
    return index == length - 2 && build[index] >= 'a' && build[index] <= 'z';
}

#endif
