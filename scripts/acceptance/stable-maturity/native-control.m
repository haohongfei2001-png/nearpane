// Drive an explicitly selected development app through its public native UI.
// clang -fobjc-arc -framework Cocoa -framework ApplicationServices -framework Carbon native-control.m -o native-control
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>

static id attr(AXUIElementRef e, CFStringRef key) {
    CFTypeRef value = NULL;
    return AXUIElementCopyAttributeValue(e, key, &value) == kAXErrorSuccess ? CFBridgingRelease(value) : nil;
}
static NSArray *children(AXUIElementRef e, CFStringRef key) {
    id value = attr(e, key); return [value isKindOfClass:NSArray.class] ? value : @[];
}
static void emit(id value) {
    if (![NSJSONSerialization isValidJSONObject:value]) {
        fputs("{\"error\":\"Native observation could not be encoded\"}\n", stdout);
        exit(8);
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:value options:0 error:nil];
    fwrite(data.bytes, 1, data.length, stdout); puts("");
}
static BOOL rect(AXUIElementRef e, CGRect *result) {
    id p = attr(e, kAXPositionAttribute), s = attr(e, kAXSizeAttribute);
    CGPoint origin; CGSize size;
    if (!p || !s || CFGetTypeID((__bridge CFTypeRef)p) != AXValueGetTypeID() ||
        CFGetTypeID((__bridge CFTypeRef)s) != AXValueGetTypeID() ||
        !AXValueGetValue((__bridge AXValueRef)p, kAXValueCGPointType, &origin) ||
        !AXValueGetValue((__bridge AXValueRef)s, kAXValueCGSizeType, &size)) return NO;
    // AppKit exposes infinite origins for some cached, offscreen accessibility
    // descendants. They remain observable but are never valid pointer targets.
    if (!isfinite(origin.x) || !isfinite(origin.y) || !isfinite(size.width) || !isfinite(size.height)) return NO;
    *result = (CGRect){origin, size}; return YES;
}
static NSMutableArray *rows, *matches;
static NSString *wanted;
static void walk(AXUIElementRef e, NSUInteger depth) {
    if (depth > 24 || rows.count >= 3000) return;
    NSString *role = attr(e, kAXRoleAttribute) ?: @"", *ident = attr(e, kAXIdentifierAttribute) ?: @"";
    NSMutableDictionary *row = [@{@"role":role, @"id":ident, @"depth":@(depth)} mutableCopy];
    for (NSString *key in @[@"AXTitle", @"AXDescription", @"AXHelp", @"AXEnabled", @"AXFocused", @"AXMinimized", @"AXFullScreen"]) {
        id value = attr(e, (__bridge CFStringRef)key);
        if ([value isKindOfClass:NSString.class] || [value isKindOfClass:NSNumber.class]) row[key] = value;
    }
    id value = attr(e, kAXValueAttribute);
    if ([value isKindOfClass:NSString.class]) {
        row[@"length"] = @([value length]);
        row[@"value"] = [value substringToIndex:MIN(1200, [value length])];
        row[@"tail"] = [value substringFromIndex:[value length] > 180 ? [value length] - 180 : 0];
    } else if ([value isKindOfClass:NSNumber.class]) row[@"value"] = value;
    if ([role isEqual:@"AXTextArea"]) {
        id selected = attr(e, kAXSelectedTextRangeAttribute);
        CFRange range;
        if (selected && CFGetTypeID((__bridge CFTypeRef)selected) == AXValueGetTypeID() &&
            AXValueGetValue((__bridge AXValueRef)selected, kAXValueCFRangeType, &range)) {
            row[@"selectedRange"] = @[@(range.location), @(range.length)];
        }
        id selectedText = attr(e, kAXSelectedTextAttribute);
        if ([selectedText isKindOfClass:NSString.class]) {
            row[@"selectedText"] = [selectedText substringToIndex:MIN(1200, [selectedText length])];
        }
    }
    CGRect box;
    if (rect(e, &box)) row[@"frame"] = @[@(box.origin.x), @(box.origin.y), @(box.size.width), @(box.size.height)];
    CFArrayRef actions = NULL;
    if (AXUIElementCopyActionNames(e, &actions) == kAXErrorSuccess) row[@"actions"] = CFBridgingRelease(actions);
    [rows addObject:row];
    if (wanted.length && ([ident isEqual:wanted] || [row[@"AXHelp"] isEqual:wanted] || [row[@"AXTitle"] isEqual:wanted] ||
                         [row[@"AXDescription"] isEqual:wanted] || [attr(e, kAXSubroleAttribute) isEqual:wanted])) {
        BOOL duplicate = NO;
        for (id old in matches) if (CFEqual((__bridge CFTypeRef)old, e)) duplicate = YES;
        if (!duplicate) [matches addObject:(__bridge id)e];
    }
    for (id child in children(e, kAXChildrenAttribute)) walk((__bridge AXUIElementRef)child, depth + 1);
}
static pid_t hitPID(CGPoint point) {
    AXUIElementRef node = NULL;
    AXUIElementRef system = AXUIElementCreateSystemWide();
    AXError error = AXUIElementCopyElementAtPosition(system, point.x, point.y, &node);
    CFRelease(system); pid_t pid = 0;
    if (error == kAXErrorSuccess && node) { AXUIElementGetPid(node, &pid); CFRelease(node); }
    return pid;
}
static BOOL hits(AXUIElementRef target, CGPoint point) {
    AXUIElementRef node = NULL, system = AXUIElementCreateSystemWide();
    AXError error = AXUIElementCopyElementAtPosition(system, point.x, point.y, &node);
    CFRelease(system); if (error != kAXErrorSuccess || !node) return NO;
    id current = CFBridgingRelease(node);
    for (int i = 0; current && i < 24; i++) {
        if (CFEqual((__bridge CFTypeRef)current, target)) return YES;
        current = attr((__bridge AXUIElementRef)current, kAXParentAttribute);
    }
    return NO;
}
static void mouse(CGEventType type, CGPoint point, CGEventFlags flags) {
    CGMouseButton button = type == kCGEventRightMouseDown || type == kCGEventRightMouseUp ? kCGMouseButtonRight : kCGMouseButtonLeft;
    CGEventRef event = CGEventCreateMouseEvent(NULL, type, point, button);
    CGEventSetFlags(event, flags); CGEventPost(kCGHIDEventTap, event); CFRelease(event);
}
static void key(pid_t pid, CGKeyCode code, CGEventFlags flags, NSString *text) {
    for (int up = 0; up < 2; up++) {
        CGEventRef event = CGEventCreateKeyboardEvent(NULL, code, !up);
        CGEventSetFlags(event, flags);
        if (text) {
            NSUInteger length = text.length;
            UniChar *chars = malloc(MAX(1, length) * sizeof(UniChar));
            [text getCharacters:chars range:NSMakeRange(0, length)];
            CGEventKeyboardSetUnicodeString(event, length, chars); free(chars);
        }
        CGEventPostToPid(pid, event); CFRelease(event); usleep(25000);
    }
}
int main(int argc, const char **argv) { @autoreleasepool {
    if (argc != 2) return 2;
    NSData *data = [NSData dataWithContentsOfFile:@(argv[1])];
    NSDictionary *request = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![request isKindOfClass:NSDictionary.class]) return 2;
    NSString *operation = request[@"operation"];
    if ([operation isEqual:@"permissions"]) {
        TISInputSourceRef source = TISCopyCurrentKeyboardInputSource();
        NSString *sourceID = (__bridge NSString *)TISGetInputSourceProperty(source, kTISPropertyInputSourceID);
        NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
        emit(@{@"ax":@(AXIsProcessTrusted()), @"postEvents":@(CGPreflightPostEventAccess()),
               @"screenCapture":@(CGPreflightScreenCaptureAccess()), @"inputSource":sourceID ?: @"",
               @"frontPID":@(front.processIdentifier), @"frontBundle":front.bundleURL.path ?: @""});
        CFRelease(source); return 0;
    }
    pid_t pid = [request[@"pid"] intValue];
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSString *expected = [request[@"bundlePath"] stringByResolvingSymlinksInPath];
    if (!app || !expected.length || ![[app.bundleURL.path stringByResolvingSymlinksInPath] isEqual:expected]) {
        emit(@{@"error":@"Selected application identity changed"}); return 3;
    }
    AXUIElementRef root = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(root, 2);
    if ([operation isEqual:@"ownedMenuChoice"]) {
        // SwiftUI's transient native popup may be absent from AXWindows and
        // the menu bar. Resolve an exact item from system AX hit-testing,
        // restricted to the selected verified app and recorded anchor.
        NSArray *anchor = request[@"anchor"];
        NSString *title = request[@"title"];
        if (anchor.count != 4 || !title.length) return 2;
        CGFloat x = [anchor[0] doubleValue], y = [anchor[1] doubleValue];
        CGFloat w = [anchor[2] doubleValue], h = [anchor[3] doubleValue];
        if (!isfinite(x) || !isfinite(y) || w <= 0 || h <= 0 || w > 120 || h > 100) return 2;
        AXUIElementRef system = AXUIElementCreateSystemWide();
        AXUIElementSetMessagingTimeout(system, .3);
        NSMutableArray *seen = [NSMutableArray new];
        AXUIElementRef matched = NULL;
        for (int dy = -88; dy <= 120 && !matched; dy += 8) {
            for (int dx = -208; dx <= 208 && !matched; dx += 12) {
                AXUIElementRef hit = NULL;
                if (AXUIElementCopyElementAtPosition(system, x+w/2+dx, y+h/2+dy, &hit) != kAXErrorSuccess || !hit) continue;
                id current = CFBridgingRelease(hit);
                for (int depth=0; current && depth<9; depth++) {
                    AXUIElementRef e = (__bridge AXUIElementRef)current;
                    pid_t owner=0; AXUIElementGetPid(e,&owner);
                    if(owner!=pid) break;
                    NSString *role=attr(e,kAXRoleAttribute);
                    if ([role isEqual:@"AXMenuItem"]) {
                        NSString *name=attr(e,kAXTitleAttribute) ?: attr(e,kAXDescriptionAttribute) ?: @"";
                        if (![seen containsObject:name]) [seen addObject:name];
                        CGRect b;
                        if ([name isEqual:title] && [attr(e,kAXEnabledAttribute) boolValue] &&
                            rect(e,&b) && b.size.width>0 && b.size.height>0 &&
                            hits(e,CGPointMake(CGRectGetMidX(b),CGRectGetMidY(b)))) {
                            matched=(AXUIElementRef)CFRetain(e);
                        }
                        break;
                    }
                    if ([role isEqual:@"AXApplication"] || [role isEqual:@"AXWindow"]) break;
                    current=attr(e,kAXParentAttribute);
                }
            }
        }
        CFRelease(system);
        if (!matched) { emit(@{@"error":@"Exact owned visible menu item not found",@"observedOwnedMenuTitles":seen}); return 8; }
        CGRect b;
        if (!rect(matched,&b)) { CFRelease(matched);return 8; }
        CGPoint point=CGPointMake(CGRectGetMidX(b),CGRectGetMidY(b));
        if (!hits(matched,point)) { CFRelease(matched);return 8; }
        mouse(kCGEventMouseMoved,point,0);
        mouse(kCGEventLeftMouseDown,point,0);usleep(50000);mouse(kCGEventLeftMouseUp,point,0);
        CFRelease(matched);
        emit(@{@"inputPosted":@YES,@"menuTitle":title,@"observedOwnedMenuTitles":seen,@"point":@[@(point.x),@(point.y)]});
        return 0;
    }
    if ([operation isEqual:@"windows"]) {
        NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
        NSMutableArray *own = [NSMutableArray new];
        for (NSDictionary *window in all) if ([window[(__bridge NSString *)kCGWindowOwnerPID] intValue] == pid) [own addObject:window];
        emit(own); return 0;
    }
    if ([operation isEqual:@"activate"]) { [app activateWithOptions:0]; return 0; }
    if ([operation isEqual:@"hide"]) { emit(@{@"accepted":@([app hide])}); return 0; }
    if ([operation isEqual:@"quit"]) { emit(@{@"accepted":@([app terminate])}); return 0; }
    // Capture overlays intentionally cover the underlying window. Allow a
    // physical point action only while the selected app owns the live hit.
    if ([operation isEqual:@"pointer"] || [operation isEqual:@"move"] || [operation isEqual:@"dragPoint"]) {
        NSArray *value = request[@"point"];
        if (value.count != 2) return 2;
        CGPoint point = CGPointMake([value[0] doubleValue], [value[1] doubleValue]);
        if (!isfinite(point.x) || !isfinite(point.y) || hitPID(point) != pid) return 8;
        mouse(kCGEventMouseMoved, point, 0);
        if ([operation isEqual:@"dragPoint"]) {
            NSArray *destination = request[@"destination"];
            if (destination.count != 2) return 2;
            CGPoint end = CGPointMake([destination[0] doubleValue], [destination[1] doubleValue]);
            if (!isfinite(end.x) || !isfinite(end.y) || hitPID(end) != [request[@"destinationPID"] intValue]) return 8;
            usleep(90000); mouse(kCGEventLeftMouseDown, point, 0); usleep(140000);
            for (int step = 1; step <= 24; step++) {
                double t = step / 24.0;
                mouse(kCGEventLeftMouseDragged, CGPointMake(point.x + (end.x-point.x)*t, point.y + (end.y-point.y)*t), 0); usleep(30000);
            }
            usleep(180000); mouse(kCGEventLeftMouseUp, end, 0);
        } else if ([operation isEqual:@"pointer"]) {
            usleep(90000); mouse(kCGEventLeftMouseDown, point, 0);
            usleep(50000); mouse(kCGEventLeftMouseUp, point, 0);
        }
        emit(@{@"inputPosted":@YES}); return 0;
    }
    if ([operation isEqual:@"key"] || [operation isEqual:@"type"]) {
        id focused = attr(root, kAXFocusedUIElementAttribute);
        NSString *expectedEditor = request[@"identifier"];
        if (expectedEditor.length && (!focused || ![attr((__bridge AXUIElementRef)focused, kAXIdentifierAttribute) isEqual:expectedEditor])) {
            emit(@{@"error":@"Expected editor is not focused"}); return 4;
        }
        key(pid, [request[@"keyCode"] unsignedShortValue], [request[@"flags"] unsignedLongLongValue],
            [operation isEqual:@"type"] ? request[@"text"] : nil); return 0;
    }
    rows = [NSMutableArray new]; matches = [NSMutableArray new]; wanted = request[@"identifier"];
    NSString *windowID = request[@"windowIdentifier"];
    for (id window in children(root, kAXWindowsAttribute)) {
        AXUIElementRef candidate = (__bridge AXUIElementRef)window;
        if (!windowID || [attr(candidate, kAXIdentifierAttribute) isEqual:windowID]) walk(candidate, 0);
    }
    if (!windowID && (![operation isEqual:@"tree"] || [request[@"includeMenus"] boolValue])) {
        for (NSString *name in @[@"AXMenuBar", @"AXExtrasMenuBar"]) {
            id bar = attr(root, (__bridge CFStringRef)name); if (bar) walk((__bridge AXUIElementRef)bar, 0);
        }
    }
    if ([operation isEqual:@"tree"]) { emit(rows); return 0; }
    if (matches.count != 1) { emit(@{@"error":@"Expected one native element", @"matches":@(matches.count), @"id":wanted ?: @""}); return 5; }
    AXUIElementRef target = (__bridge AXUIElementRef)matches.firstObject;
    if ([operation isEqual:@"action"]) {
        NSString *name = request[@"actionName"];
        CFArrayRef available = NULL;
        if (!name.length || AXUIElementCopyActionNames(target, &available) != kAXErrorSuccess) return 2;
        NSArray *names = CFBridgingRelease(available);
        if (![names containsObject:name]) return 2;
        AXError error = AXUIElementPerformAction(target, (__bridge CFStringRef)name);
        emit(@{@"axError":@(error)}); return error == kAXErrorSuccess ? 0 : 6;
    }
    if ([operation isEqual:@"fullscreen"] || [operation isEqual:@"minimize"]) {
        if (![attr(target, kAXRoleAttribute) isEqual:@"AXWindow"]) return 2;
        CFStringRef attribute = [operation isEqual:@"fullscreen"] ? CFSTR("AXFullScreen") : kAXMinimizedAttribute;
        AXError error = AXUIElementSetAttributeValue(target, attribute, [request[@"enabled"] boolValue] ? kCFBooleanTrue : kCFBooleanFalse);
        emit(@{@"axError":@(error)}); return error == kAXErrorSuccess ? 0 : 6;
    }
    if ([operation isEqual:@"frame"]) {
        NSArray *values = request[@"frame"];
        if (![attr(target, kAXRoleAttribute) isEqual:@"AXWindow"] || values.count != 4) return 2;
        CGPoint position = CGPointMake([values[0] doubleValue], [values[1] doubleValue]);
        CGSize size = CGSizeMake([values[2] doubleValue], [values[3] doubleValue]);
        if (!isfinite(position.x) || !isfinite(position.y) || !isfinite(size.width) || !isfinite(size.height) || size.width <= 0 || size.height <= 0) return 2;
        AXValueRef s = AXValueCreate(kAXValueCGSizeType, &size), p = AXValueCreate(kAXValueCGPointType, &position);
        AXError resized = AXUIElementSetAttributeValue(target, kAXSizeAttribute, s);
        AXError moved = AXUIElementSetAttributeValue(target, kAXPositionAttribute, p);
        CFRelease(s); CFRelease(p);
        emit(@{@"sizeError":@(resized), @"positionError":@(moved)}); return resized == 0 && moved == 0 ? 0 : 6;
    }
    if ([operation isEqual:@"press"] || [operation isEqual:@"menu"]) {
        AXError error = AXUIElementPerformAction(target, [operation isEqual:@"press"] ? kAXPressAction : kAXShowMenuAction);
        emit(@{@"axError":@(error)}); return error == kAXErrorSuccess ? 0 : 6;
    }
    if ([operation isEqual:@"focus"]) { [app activateWithOptions:0]; return AXUIElementSetAttributeValue(target, kAXFocusedAttribute, kCFBooleanTrue) == kAXErrorSuccess ? 0 : 6; }
    if ([operation isEqual:@"value"]) return AXUIElementSetAttributeValue(target, kAXValueAttribute, (__bridge CFTypeRef)request[@"value"]) == kAXErrorSuccess ? 0 : 6;
    CGRect box; if (!rect(target, &box) || box.size.width <= 0 || box.size.height <= 0) return 7;
    CGPoint point = CGPointMake(CGRectGetMidX(box), CGRectGetMidY(box));
    if ([operation isEqual:@"point"]) { emit(@{@"frame":@[@(box.origin.x), @(box.origin.y), @(box.size.width), @(box.size.height)], @"hitPID":@(hitPID(point)), @"hitsTarget":@(hits(target, point))}); return 0; }
    if (!hits(target, point)) { emit(@{@"error":@"The observed native target is covered"}); return 8; }
    CGEventFlags flags = [request[@"flags"] unsignedLongLongValue];
    if ([operation isEqual:@"click"] || [operation isEqual:@"rightClick"]) {
        BOOL right = [operation isEqual:@"rightClick"];
        mouse(kCGEventMouseMoved, point, 0);
        mouse(right ? kCGEventRightMouseDown : kCGEventLeftMouseDown, point, flags); usleep(50000);
        mouse(right ? kCGEventRightMouseUp : kCGEventLeftMouseUp, point, flags);
    } else if ([operation isEqual:@"scroll"]) {
        mouse(kCGEventMouseMoved, point, 0);
        CGEventRef event = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, [request[@"pixels"] intValue]);
        CGEventSetLocation(event, point); CGEventPost(kCGHIDEventTap, event); CFRelease(event);
    } else if ([operation isEqual:@"drag"]) {
        NSArray *destination = request[@"destination"];
        if (destination.count != 2) return 2;
        CGPoint end = CGPointMake([destination[0] doubleValue], [destination[1] doubleValue]);
        if (hitPID(end) != [request[@"destinationPID"] intValue]) return 8;
        mouse(kCGEventMouseMoved, point, 0); usleep(90000); mouse(kCGEventLeftMouseDown, point, 0); usleep(140000);
        for (int step = 1; step <= 24; step++) {
            double t = step / 24.0;
            mouse(kCGEventLeftMouseDragged, CGPointMake(point.x + (end.x-point.x)*t, point.y + (end.y-point.y)*t), 0); usleep(30000);
        }
        usleep(180000); mouse(kCGEventLeftMouseUp, end, 0);
    } else return 2;
    emit(@{@"inputPosted":@YES}); return 0;
} }
