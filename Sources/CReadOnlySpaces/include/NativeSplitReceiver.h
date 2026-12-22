#pragma once
#include <ApplicationServices/ApplicationServices.h>
#include <dlfcn.h>
#include <stdint.h>

// Evidence for the two previously enrolled disposable Split View documents.
typedef struct {
    int32_t pidError, numberError, titleError, timeoutError, listError, itemPidError, itemNumberError;
    int32_t pid, listCount, sourceMatches, siblingMatches;
    uint32_t number;
    bool titleMatches, complete, sourceEqual, siblingEqual;
} NPSplitReceiverRead;

static inline bool NPSplitReceiverMatches(NPSplitReceiverRead r, pid_t pid, uint32_t number) {
    return pid > 1 && number > 0 && r.pidError == kAXErrorSuccess && r.pid == pid &&
        r.numberError == kAXErrorSuccess && r.number == number && r.titleError == kAXErrorSuccess && r.titleMatches &&
        r.timeoutError == kAXErrorSuccess && r.listError == kAXErrorSuccess && r.complete && r.listCount > 0 &&
        r.listCount <= 32 && r.sourceMatches == 1 && r.sourceEqual && r.sourceMatches + r.siblingMatches <= r.listCount &&
        (r.siblingMatches == 0 || (r.siblingMatches == 1 && r.siblingEqual));
}

static inline NPSplitReceiverRead NPReadSplitReceiver(AXUIElementRef app, AXUIElementRef source, AXUIElementRef sibling,
                                                       pid_t pid, uint32_t sourceNumber, uint32_t number, CFStringRef title) {
    NPSplitReceiverRead r = {0};
    r.pidError = r.numberError = r.titleError = r.timeoutError = r.listError = kAXErrorIllegalArgument;
    r.listCount = -1;
    if (!app || !source || !sibling || !title || pid <= 1 || !sourceNumber || !number || sourceNumber == number) return r;
    typedef AXError (*ReadNumber)(AXUIElementRef, CGWindowID *);
    ReadNumber readNumber = (ReadNumber)dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
    r.timeoutError = AXUIElementSetMessagingTimeout(sibling, 0.12f);
    if (r.timeoutError != kAXErrorSuccess) return r;
    r.pidError = AXUIElementGetPid(sibling, &r.pid);
    r.numberError = readNumber ? readNumber(sibling, &r.number) : kAXErrorNotImplemented;
    CFTypeRef actualTitle = NULL;
    r.titleError = AXUIElementCopyAttributeValue(sibling, kAXTitleAttribute, &actualTitle);
    r.titleMatches = actualTitle && CFGetTypeID(actualTitle) == CFStringGetTypeID() && CFEqual(actualTitle, title);
    if (actualTitle) CFRelease(actualTitle);
    CFTypeRef raw = NULL;
    r.listError = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute, &raw);
    if (r.listError == kAXErrorSuccess && raw && CFGetTypeID(raw) == CFArrayGetTypeID() && readNumber) {
        CFArrayRef list = (CFArrayRef)raw;
        CFIndex count = CFArrayGetCount(list);
        if (count >= 0 && count <= 32) {
            r.listCount = (int32_t)count;
            r.complete = true;
            for (CFIndex i = 0; i < count; i++) {
                AXUIElementRef item = (AXUIElementRef)CFArrayGetValueAtIndex(list, i);
                if (!item || CFGetTypeID(item) != AXUIElementGetTypeID()) { r.complete = false; break; }
                pid_t itemPid = 0;
                CGWindowID itemNumber = 0;
                r.itemPidError = AXUIElementGetPid(item, &itemPid);
                r.itemNumberError = readNumber(item, &itemNumber);
                if (r.itemPidError != kAXErrorSuccess || r.itemNumberError != kAXErrorSuccess || itemPid != pid || !itemNumber) {
                    r.complete = false;
                    break;
                }
                if (itemNumber == sourceNumber) { r.sourceMatches++; r.sourceEqual = CFEqual(item, source); }
                if (itemNumber == number) { r.siblingMatches++; r.siblingEqual = CFEqual(item, sibling); }
            }
        }
    }
    if (raw) CFRelease(raw);
    return r;
}
