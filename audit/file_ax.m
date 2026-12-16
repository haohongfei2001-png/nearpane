#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <math.h>
#import <stdint.h>
#import <unistd.h>

static id get(AXUIElementRef el, NSString *key) {
    CFTypeRef v = NULL;
    if (AXUIElementCopyAttributeValue(el, (__bridge CFStringRef)key, &v) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(v);
}
static NSString *str(id v) {
    return [v isKindOfClass:NSString.class] ? v : ([v isKindOfClass:NSNumber.class] ? [v stringValue] : @"");
}
static BOOL rect(AXUIElementRef e, CGRect *r) {
    id p=get(e, @"AXPosition"), s=get(e, @"AXSize");
    if (!p || !s || CFGetTypeID((__bridge CFTypeRef)p)!=AXValueGetTypeID() || CFGetTypeID((__bridge CFTypeRef)s)!=AXValueGetTypeID()) return NO;
    return AXValueGetValue((__bridge AXValueRef)p,kAXValueCGPointType,&r->origin)
        && AXValueGetValue((__bridge AXValueRef)s,kAXValueCGSizeType,&r->size) && r->size.width>0 && r->size.height>0;
}
static void output(id value) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:value options:0 error:nil];
    fwrite(data.bytes,1,data.length,stdout); putchar('\n');
}
static NSDictionary *probe(AXUIElementRef app, NSString *mode, NSString *needle, BOOL press) {
    NSMutableArray *queue=[NSMutableArray arrayWithObject:(__bridge id)app];
    NSMutableSet *seen=[NSMutableSet set];
    for (NSUInteger i=0;i<queue.count && i<2800;i++) {
        id node=queue[i]; if ([seen containsObject:node]) continue; [seen addObject:node];
        AXUIElementRef e=(__bridge AXUIElementRef)node;
        NSString *ident=str(get(e,@"AXIdentifier")), *role=str(get(e,@"AXRole"));
        NSString *t=str(get(e,@"AXTitle")), *d=str(get(e,@"AXDescription")), *v=str(get(e,@"AXValue"));
        BOOL matches=([mode isEqual:@"id"] && [ident isEqual:needle]) ||
          ([mode isEqual:@"subtree"] && [ident isEqual:needle]) ||
          ([mode isEqual:@"windowTitle"] && [role isEqual:@"AXWindow"] && [t isEqual:needle]) ||
          ([mode isEqual:@"prefix"] && [ident hasPrefix:needle]) ||
          ([mode isEqual:@"text"] && ([t isEqual:needle]||[d isEqual:needle]||[v isEqual:needle])) ||
          ([mode isEqual:@"role"] && [role isEqual:needle]);
        if ([mode isEqual:@"collect"] && (ident.length || t.length || d.length || v.length) && seen.count<600) {
            NSMutableArray *rows=(NSMutableArray *)[NSThread currentThread].threadDictionary[@"auditRows"];
            if (rows.count<180 && (role.length>0)) [rows addObject:@{@"identifier":ident,@"role":role,@"title":t,@"description":d,@"value":v.length>150 ? [v substringToIndex:150] : v}];
        }
        if (matches && ([mode isEqual:@"subtree"] || [mode isEqual:@"windowTitle"])) {
            [NSThread currentThread].threadDictionary[@"subtreeRoot"]=node; return @{};
        }
        if (matches) {
            CGRect r=CGRectZero;
            NSMutableDictionary *row=[@{@"id":ident,@"role":role,@"title":t,@"description":d,@"value":v} mutableCopy];
            if (rect(e,&r)) row[@"frame"]=@[@(r.origin.x),@(r.origin.y),@(r.size.width),@(r.size.height)];
            if (!press && [role isEqual:@"AXTextArea"] && [mode isEqual:@"id"]) {
                id rangeValue = get(e, @"AXSelectedTextRange");
                CFRange range;
                if (rangeValue && CFGetTypeID((__bridge CFTypeRef)rangeValue) == AXValueGetTypeID()
                    && AXValueGetValue((__bridge AXValueRef)rangeValue, kAXValueCFRangeType, &range)) {
                    row[@"selectionRange"] = @[@(range.location), @(range.length)];
                    row[@"selectionText"] = str(get(e, @"AXSelectedText"));
                    CFTypeRef bounds = NULL;
                    if (range.length && !AXUIElementCopyParameterizedAttributeValue(
                        e, kAXBoundsForRangeParameterizedAttribute, (__bridge CFTypeRef)rangeValue, &bounds) && bounds) {
                        CGRect box;
                        if (CFGetTypeID(bounds) == AXValueGetTypeID() &&
                            AXValueGetValue((AXValueRef)bounds, kAXValueCGRectType, &box)) {
                            row[@"selectionBox"] = @[@(box.origin.x), @(box.origin.y),
                                                     @(box.size.width), @(box.size.height)];
                        }
                        CFRelease(bounds);
                    }
                }
            }
            if (press) row[@"press"]=@(AXUIElementPerformAction(e,kAXPressAction));
            if (press || row[@"frame"]) return row;
        }
        for (NSString *k in i==0 ? @[@"AXWindows",@"AXChildren"] : @[@"AXChildren",@"AXContents",@"AXRows",@"AXVisibleChildren"]) {
            id kids=get(e,k); if ([kids isKindOfClass:NSArray.class] && queue.count<6500) [queue addObjectsFromArray:kids];
        }
    }
    return @{};
}
static BOOL post(CGEventType typ, CGPoint p) {
    CGEventRef event=CGEventCreateMouseEvent(NULL,typ,p,kCGMouseButtonLeft);
    if (!event) return NO;
    CGEventSetIntegerValueField(event,kCGMouseEventClickState,1);
    CGEventPost(kCGHIDEventTap,event); CFRelease(event); return YES;
}
static NSDictionary *nativeMouseWindow(CGPoint point) {
    // CG rectangles remain useful diagnostics, but are not mouse hit tests.
    // Quartz coordinates flip once about the primary screen, including when
    // the point is on a stacked or negative-coordinate secondary display.
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSScreen *primary=NSScreen.screens.firstObject;
    if (!primary || !isfinite(point.x) || !isfinite(point.y)) return @{};
    NSRect frame=primary.frame;
    if (!NSEqualPoints(frame.origin,NSZeroPoint) || NSIsEmptyRect(frame)
        || !isfinite(frame.size.width) || !isfinite(frame.size.height)) return @{};
    NSInteger number=[NSWindow windowNumberAtPoint:NSMakePoint(point.x,NSMaxY(frame)-point.y)
                      belowWindowWithWindowNumber:0];
    if (number<=0 || (NSUInteger)number>UINT32_MAX) return @{};
    NSMutableDictionary *result=[@{@"number":@(number)} mutableCopy];
    NSArray *windows=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow,(CGWindowID)number));
    NSDictionary *matched=nil;
    for (NSDictionary *window in windows) {
        if ([window[(id)kCGWindowNumber] unsignedIntValue]!=(CGWindowID)number) continue;
        if (matched) return result;
        matched=window;
    }
    id rawBounds=matched[(id)kCGWindowBounds];
    CGRect bounds=CGRectZero;
    if (!matched || ![matched[(id)kCGWindowIsOnscreen] boolValue]
        || ![rawBounds isKindOfClass:NSDictionary.class]
        || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)rawBounds,&bounds)
        || !isfinite(bounds.origin.x) || !isfinite(bounds.origin.y)
        || !isfinite(bounds.size.width) || !isfinite(bounds.size.height)
        || bounds.size.width<=0 || bounds.size.height<=0
        || !CGRectContainsPoint(bounds,point) || [matched[(id)kCGWindowOwnerPID] intValue]<=0) return result;
    result[@"pid"]=matched[(id)kCGWindowOwnerPID];
    result[@"frame"]=@[@(bounds.origin.x),@(bounds.origin.y),@(bounds.size.width),@(bounds.size.height)];
    result[@"layer"]=matched[(id)kCGWindowLayer] ?: @0;
    return result;
}
int main(int argc, const char **argv) { @autoreleasepool {
    if(argc<2) return 2;
    NSString *op=@(argv[1]);
    if([op isEqual:@"access"]) { output(@{@"ax":@(AXIsProcessTrusted()),@"post":@(CGPreflightPostEventAccess()),@"screen":@(CGPreflightScreenCaptureAccess())}); return 0; }
    if ([op isEqual:@"front-document"] && argc == 2) {
        NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
        AXUIElementRef process = AXUIElementCreateApplication(front.processIdentifier);
        AXUIElementSetMessagingTimeout(process, 0.5);
        id focused = get(process, @"AXFocusedWindow");
        NSString *document = @"", *title = @"";
        if (focused) {
            AXUIElementRef window = (__bridge AXUIElementRef)focused;
            id raw = get(window, @"AXDocument");
            document = [raw isKindOfClass:NSURL.class] ? [raw absoluteString] : str(raw);
            title = str(get(window, @"AXTitle"));
        }
        output(@{@"bundle":front.bundleIdentifier ?: @"", @"pid":@(front.processIdentifier),
                 @"title":title, @"document":document});
        CFRelease(process);
        return 0;
    }
    if([op isEqual:@"apps"] && argc==3) {
        NSMutableArray *hits=[NSMutableArray array];
        for (NSRunningApplication *p in NSWorkspace.sharedWorkspace.runningApplications)
            if ([p.bundleIdentifier isEqual:@(argv[2])]) [hits addObject:@{@"pid":@(p.processIdentifier),@"path":p.bundleURL.path ?: @""}];
        output(hits); return 0;
    }
    if([op isEqual:@"activate"] && argc==3) {
        NSRunningApplication *p=[NSRunningApplication runningApplicationWithProcessIdentifier:atoi(argv[2])];
        output(@{@"request":@([p activateWithOptions:NSApplicationActivateIgnoringOtherApps])});return 0;
    }
    if(([op isEqual:@"find"]||[op isEqual:@"press"]) && argc==5) {
        AXUIElementRef a=AXUIElementCreateApplication(atoi(argv[2])); AXUIElementSetMessagingTimeout(a,0.6);
        output(probe(a,@(argv[3]),@(argv[4]),[op isEqual:@"press"]));CFRelease(a);return 0;
    }
    if (([op isEqual:@"inside"] && argc==6) || (([op isEqual:@"place"] || [op isEqual:@"windowplace"]) && argc==8)) {
        AXUIElementRef a=AXUIElementCreateApplication(atoi(argv[2]));AXUIElementSetMessagingTimeout(a,0.6);
        probe(a,[op isEqual:@"windowplace"]?@"windowTitle":@"subtree",@(argv[3]),NO);
        id anchor=[NSThread currentThread].threadDictionary[@"subtreeRoot"];
        if (!anchor) { CFRelease(a); output(@{}); return 0; }
        AXUIElementRef e=(__bridge AXUIElementRef)anchor;
        if ([op isEqual:@"inside"]) { output(probe(e,@(argv[4]),@(argv[5]),NO)); }
        else {
            CGPoint p=CGPointMake(atof(argv[4]),atof(argv[5])); CGSize s=CGSizeMake(atof(argv[6]),atof(argv[7]));
            AXValueRef vp=AXValueCreate(kAXValueCGPointType,&p), vs=AXValueCreate(kAXValueCGSizeType,&s);
            AXError rs=AXUIElementSetAttributeValue(e,kAXSizeAttribute,vs), rp=AXUIElementSetAttributeValue(e,kAXPositionAttribute,vp);
            CFRelease(vp);CFRelease(vs);usleep(180000);
            CGRect outRect=CGRectZero;rect(e,&outRect);
            output(@{@"setSize":@(rs),@"setPosition":@(rp),@"frame":@[@(outRect.origin.x),@(outRect.origin.y),@(outRect.size.width),@(outRect.size.height)]});
        }
        CFRelease(a);return 0;
    }
    if(([op isEqual:@"windows"] && argc==3) || ([op isEqual:@"desktop-windows"] && argc==2)) {
        pid_t wanted=argc==3 ? atoi(argv[2]) : 0;
        NSArray *windows=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly|kCGWindowListExcludeDesktopElements,kCGNullWindowID));
        NSMutableArray *result=[NSMutableArray array];
        for(NSDictionary *w in windows){
            if(wanted && [w[(id)kCGWindowOwnerPID] intValue]!=wanted)continue;
            [result addObject:@{@"pid":w[(id)kCGWindowOwnerPID], @"owner":w[(id)kCGWindowOwnerName]?:@"", @"number":w[(id)kCGWindowNumber], @"layer":w[(id)kCGWindowLayer],
                                @"bounds":w[(id)kCGWindowBounds], @"alpha":w[(id)kCGWindowAlpha]?:@0}];
        }
        output(result);return 0;
    }
    if([op isEqual:@"display"] && argc==2) {
        CGRect r=CGDisplayBounds(CGMainDisplayID());output(@{@"width":@(r.size.width),@"height":@(r.size.height)});return 0;
    }
    if([op isEqual:@"front"] && argc==2) {
        NSRunningApplication *p=NSWorkspace.sharedWorkspace.frontmostApplication;
        output(@{@"pid":@(p.processIdentifier),@"bundle":p.bundleIdentifier ?: @""});return 0;
    }
    if([op isEqual:@"keyboard"] && argc>=4) {
        if (!CGPreflightPostEventAccess()) return 4;
        pid_t intended=atoi(argv[2]);NSRunningApplication *front=NSWorkspace.sharedWorkspace.frontmostApplication;
        if (front.processIdentifier!=intended) { output(@{@"posted":@NO,@"foreground":@(front.processIdentifier)});return 0; }
        NSString *action=@(argv[3]);CGKeyCode code;CGEventFlags flags=0;
        if([action isEqual:@"folder"]) {code=5; flags=kCGEventFlagMaskCommand|kCGEventFlagMaskShift;}
        else if([action isEqual:@"fullscreen"]){code=3;flags=kCGEventFlagMaskControl|kCGEventFlagMaskCommand;}
        else if([action isEqual:@"location"]){code=37;flags=kCGEventFlagMaskCommand;}
        else if([action isEqual:@"copy"]){code=8;flags=kCGEventFlagMaskCommand;}
        else if([action isEqual:@"return"])code=36;
        else if([action isEqual:@"escape"])code=53;
        else if([action isEqual:@"text"] && argc==5)code=0;
        else if([action isEqual:@"pastepath"] && argc==5) {
            NSString *path=@(argv[4]);
            BOOL inDocuments=[path hasPrefix:[NSHomeDirectory() stringByAppendingPathComponent:@"Documents/NP008-"]];
            BOOL inScratch=[[path.stringByDeletingLastPathComponent lastPathComponent] hasPrefix:@"music-patrol-008-"] &&
                [path.stringByStandardizingPath hasPrefix:NSTemporaryDirectory().stringByStandardizingPath];
            if ((!inDocuments && !inScratch) ||
                ![path hasSuffix:@"-Original-patrol-lines.lrc"] ||
                ![[NSFileManager defaultManager] fileExistsAtPath:path])return 2;
            NSPasteboard *pb=NSPasteboard.generalPasteboard; [pb clearContents];
            if(![pb setString:path forType:NSPasteboardTypeString])return 2;
            code=9;flags=kCGEventFlagMaskCommand;
        }
        else return 2;
        CGEventFlags before = CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
        if ([action isEqual:@"fullscreen"] && (before & (kCGEventFlagMaskControl | kCGEventFlagMaskCommand))) {
            output(@{@"posted":@NO, @"sessionBefore":@(before), @"reason":@"modifier already down"});
            return 0;
        }
        for(int i=0;i<2;i++) {
            CGEventRef e=CGEventCreateKeyboardEvent(NULL,code,i==0);
            CGEventSetFlags(e,flags);
            if([action isEqual:@"text"]) {
                NSString *s=@(argv[4]); if(s.length>1024){CFRelease(e);return 2;}
                UniChar b[1024];[s getCharacters:b range:NSMakeRange(0,s.length)];CGEventKeyboardSetUnicodeString(e,s.length,b);
            }
            CGEventPost(kCGHIDEventTap,e);CFRelease(e);usleep(35000);
        }
        CGEventFlags after = CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
        if ([action isEqual:@"fullscreen"]) {
            CGEventFlags remaining = after;
            const CGEventFlags masks[] = { kCGEventFlagMaskCommand, kCGEventFlagMaskControl };
            const CGKeyCode keys[] = {55, 59};
            for (int i=0;i<2;i++) {
                if (!(remaining & masks[i]))continue;
                remaining &= ~masks[i];
                CGEventRef up=CGEventCreateKeyboardEvent(NULL,keys[i],false);
                if(!up)return 4;
                CGEventSetFlags(up,remaining);
                CGEventPost(kCGHIDEventTap,up);
                CFRelease(up);
                usleep(45000);
            }
        }
        CGEventFlags final = CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
        output(@{@"posted":@YES, @"sessionBefore":@(before), @"sessionAfterShortcut":@(after), @"sessionAfterRelease":@(final)});return 0;
    }
    if([op isEqual:@"wheel"] && argc==5) {
        if (!CGPreflightPostEventAccess())return 4;
        CGPoint p=CGPointMake(atof(argv[2]),atof(argv[3]));
        post(kCGEventMouseMoved,p);usleep(75000);
        CGEventRef e=CGEventCreateScrollWheelEvent(NULL,kCGScrollEventUnitLine,1,atoi(argv[4]));
        CGEventSetLocation(e,p);CGEventPost(kCGHIDEventTap,e);CFRelease(e);output(@{@"posted":@YES});return 0;
    }
    if([op isEqual:@"hover"] && argc==4) {
        if (!CGPreflightPostEventAccess()) return 4;
        post(kCGEventMouseMoved,CGPointMake(atof(argv[2]),atof(argv[3]))); output(@{@"posted":@YES});return 0;
    }
    if ([op isEqual:@"within"] && argc==5) {
        AXUIElementRef app=AXUIElementCreateApplication(atoi(argv[2]));
        AXUIElementSetMessagingTimeout(app,0.5);
        probe(app,@"subtree",@(argv[3]),NO);
        id anchor=[NSThread currentThread].threadDictionary[@"subtreeRoot"];
        NSDictionary *match=anchor ? probe((__bridge AXUIElementRef)anchor,@"id",@(argv[4]),NO) : nil;
        output(match ?: @{});
        CFRelease(app);
        return 0;
    }
    if(([op isEqual:@"dump"] && argc==3) || ([op isEqual:@"subtree"] && argc==4)) {
        NSMutableArray *rows=[NSMutableArray array]; [NSThread currentThread].threadDictionary[@"auditRows"]=rows;
        AXUIElementRef a=AXUIElementCreateApplication(atoi(argv[2])); AXUIElementSetMessagingTimeout(a,0.5);
        if ([op isEqual:@"subtree"]) {
            probe(a,@"subtree",@(argv[3]),NO);
            id anchor=[NSThread currentThread].threadDictionary[@"subtreeRoot"];
            if (anchor) probe((__bridge AXUIElementRef)anchor,@"collect",@"",NO);
        } else { probe(a,@"collect",@"",NO); }
        CFRelease(a);output(rows);return 0;
    }
    if(([op isEqual:@"point"] && argc==4) || ([op isEqual:@"rowhit"] && argc==5)) {
        AXUIElementRef sys=AXUIElementCreateSystemWide(),hit=NULL; pid_t pid=-1;
        AXError rc=AXUIElementCopyElementAtPosition(sys,atof(argv[2]),atof(argv[3]),&hit);
        NSMutableDictionary *row=[@{@"rc":@(rc)} mutableCopy];
        CGPoint q=CGPointMake(atof(argv[2]),atof(argv[3]));
        if ([op isEqual:@"rowhit"]) {
            row[@"nativeWindow"]=nativeMouseWindow(q);
            NSArray *windows=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly|kCGWindowListExcludeDesktopElements,kCGNullWindowID));
            if(hit)AXUIElementGetPid(hit,&pid);
            NSMutableArray *owners=[NSMutableArray array];
            for (NSDictionary *w in windows) {
                if ([w[(id)kCGWindowLayer] integerValue] < 0 || [w[(id)kCGWindowAlpha] doubleValue]<=0.0) continue;
                CGRect bounds=CGRectZero;
                if (CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds],&bounds) && CGRectContainsPoint(bounds,q)) {
                    NSDictionary *item=@{@"number":w[(id)kCGWindowNumber],@"pid":w[(id)kCGWindowOwnerPID],@"name":w[(id)kCGWindowName] ?: @"",
                        @"layer":w[(id)kCGWindowLayer],@"frame":@[@(bounds.origin.x),@(bounds.origin.y),@(bounds.size.width),@(bounds.size.height)]};
                    if(!row[@"topWindow"])row[@"topWindow"]=item;
                    if([w[(id)kCGWindowOwnerPID] intValue]==pid)[owners addObject:item];
                }
            }
            row[@"axOwnerWindowsAtPoint"]=owners;
        }
        if(hit) { AXUIElementGetPid(hit,&pid); row[@"role"]=str(get(hit,@"AXRole"));row[@"value"]=str(get(hit,@"AXValue"));
            row[@"title"]=str(get(hit,@"AXTitle"));row[@"description"]=str(get(hit,@"AXDescription"));
            if ([op isEqual:@"rowhit"]) {
                NSMutableArray *anc=[NSMutableArray array];id cursor=(__bridge id)hit; NSString *needle=@(argv[4]);
                for (int n=0;cursor && n<16;n++) {
                    AXUIElementRef e=(__bridge AXUIElementRef)cursor;NSString *role=str(get(e,@"AXRole"));
                    NSMutableDictionary *item=[@{@"role":role,@"id":str(get(e,@"AXIdentifier")),@"title":str(get(e,@"AXTitle")),
                         @"value":str(get(e,@"AXValue")),@"description":str(get(e,@"AXDescription"))} mutableCopy];
                    CGRect b=CGRectZero;if(rect(e,&b))item[@"frame"]=@[@(b.origin.x),@(b.origin.y),@(b.size.width),@(b.size.height)];
                    if (([role isEqual:@"AXRow"] || [role isEqual:@"AXCell"]) && b.size.height>0 && b.size.height<=65) {
                        item[@"containsFilename"]=@(probe(e,@"text",needle,NO).count>0);
                    }
                    [anc addObject:item];
                    if([role isEqual:@"AXWindow"] || [role isEqual:@"AXApplication"]) break;
                    cursor=get(e,@"AXParent");
                }
                row[@"ancestors"]=anc;
            }
            CFRelease(hit); }
        row[@"pid"]=@(pid);CFRelease(sys);output(row);return 0;
    }
    if([op isEqual:@"contextclick"] && argc==4) {
        if (!CGPreflightPostEventAccess())return 4;
        CGPoint p=CGPointMake(atof(argv[2]),atof(argv[3]));post(kCGEventMouseMoved,p);usleep(100000);
        for (int i=0;i<2;i++) {
            CGEventRef e=CGEventCreateMouseEvent(NULL,i?kCGEventRightMouseUp:kCGEventRightMouseDown,p,kCGMouseButtonRight);
            if (!e)return 3;CGEventSetIntegerValueField(e,kCGMouseEventClickState,1);
            CGEventPost(kCGHIDEventTap,e);CFRelease(e);usleep(60000);
        }
        output(@{@"posted":@YES});return 0;
    }
    if(([op isEqual:@"click"] && argc==4)||(([op isEqual:@"drag"] || [op isEqual:@"draghold"]) && argc==6)) {
        if (!CGPreflightPostEventAccess()) return 4;
        CGPoint a=CGPointMake(atof(argv[2]),atof(argv[3])),b=a;
        BOOL hold=[op isEqual:@"draghold"];
        BOOL drag=[op isEqual:@"drag"] || hold;
        if(drag) b=CGPointMake(atof(argv[4]),atof(argv[5]));
        post(kCGEventMouseMoved,a); usleep(110000);post(kCGEventLeftMouseDown,a);usleep(125000);
        if(drag) for(int j=1;j<=48;j++) { CGFloat f=j/48.; post(kCGEventLeftMouseDragged,CGPointMake(a.x+(b.x-a.x)*f,a.y+(b.y-a.y)*f));usleep(18000); }
        if(hold) for(int j=0;j<45;j++){post(kCGEventLeftMouseDragged,b);usleep(65000);}
        usleep(150000);post(kCGEventLeftMouseUp,b); output(@{@"posted":@YES});return 0;
    }
    return 2;
}}
