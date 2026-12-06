// Read-only output for the two nonce-bound hosted applications. No window
// titles, document contents or other processes' window descriptions are kept.
static NSSet<NSNumber *> *surfaceIDs(CFArrayRef list) {
    if(!list||CFArrayGetCount(list)<=0||CFArrayGetCount(list)>16384)return nil;
    NSMutableSet *numbers=[NSMutableSet set];
    for(CFIndex i=0;i<CFArrayGetCount(list);i++){
        uintptr_t raw=(uintptr_t)CFArrayGetValueAtIndex(list,i);
        if(!raw||raw>UINT32_MAX)return nil;
        [numbers addObject:@((uint32_t)raw)];
    }
    return numbers.count==(NSUInteger)CFArrayGetCount(list)?numbers:nil;
}
static NSDictionary *surfaceCatalog(pid_t pid, BOOL internal) {
    CFArrayRef list=CGWindowListCreate(kCGWindowListOptionAll,kCGNullWindowID);
    NSSet *opened=surfaceIDs(list);
    NSArray *descriptions=opened?CFBridgingRelease(CGWindowListCreateDescriptionFromArray(list)):nil;
    if(list)CFRelease(list);
    CFArrayRef screen=CGWindowListCreate(kCGWindowListOptionOnScreenOnly,kCGNullWindowID);
    NSSet *onScreen=surfaceIDs(screen);if(screen)CFRelease(screen);
    NSArray<NSNumber *> *acrossSpaces=[NSWindow windowNumbersWithOptions:NSWindowNumberListAllApplications|NSWindowNumberListAllSpaces];
    NSSet *appKitVisible=acrossSpaces?[NSSet setWithArray:acrossSpaces]:nil;
    NSMutableSet *described=[NSMutableSet set];
    NSMutableArray *rows=[NSMutableArray array];
    BOOL valid=pid>1&&descriptions.count==opened.count;
    for(NSDictionary *item in descriptions){
        NSNumber *number=item[(id)kCGWindowNumber],*owner=item[(id)kCGWindowOwnerPID];
        if(![number isKindOfClass:NSNumber.class]||number.unsignedLongLongValue==0||number.unsignedLongLongValue>UINT32_MAX||
           ![owner isKindOfClass:NSNumber.class]||owner.longLongValue<=0||owner.longLongValue>INT32_MAX){valid=NO;break;}
        [described addObject:number];
        if(owner.intValue!=pid)continue;
        CGRect frame=CGRectNull;id bounds=item[(id)kCGWindowBounds];
        BOOL hasFrame=[bounds isKindOfClass:NSDictionary.class]&&CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds,&frame)
            &&isfinite(frame.origin.x)&&isfinite(frame.origin.y)&&isfinite(frame.size.width)&&isfinite(frame.size.height);
        NSMutableDictionary *row=[@{@"number":number,@"layer":item[(id)kCGWindowLayer]?:NSNull.null,
            @"frame":hasFrame?@[@(frame.origin.x),@(frame.origin.y),@(frame.size.width),@(frame.size.height)]:NSNull.null,
            @"listedVisibleAcrossAllSpaces":appKitVisible?[NSNumber numberWithBool:[appKitVisible containsObject:number]]:NSNull.null,
            @"listedOnscreen":onScreen?[NSNumber numberWithBool:[onScreen containsObject:number]]:NSNull.null,
            @"alpha":item[(id)kCGWindowAlpha]?:NSNull.null,@"onscreenAttribute":item[(id)kCGWindowIsOnscreen]?:NSNull.null,
            @"sharing":item[(id)kCGWindowSharingState]?:NSNull.null,@"store":item[(id)kCGWindowStoreType]?:NSNull.null} mutableCopy];
        if(internal&&pid==getpid()){
            NSWindow *window=[NSApp windowWithWindowNumber:number.integerValue];
            // A lookup miss is a fact about AppKit's table. It does not classify
            // a window server surface as inert or safe for a process-wide write.
            row[@"appKit"]=window?@{@"class":NSStringFromClass(window.class),@"panel":[NSNumber numberWithBool:[window isKindOfClass:NSPanel.class]],
                @"listed":[NSNumber numberWithBool:[NSApp.windows containsObject:window]],@"visible":@(window.isVisible),
                @"key":@(window.isKeyWindow),@"main":@(window.isMainWindow),@"canBecomeKey":@(window.canBecomeKeyWindow),
                @"canBecomeMain":@(window.canBecomeMainWindow),@"ignoresMouse":@(window.ignoresMouseEvents),
                @"level":@(window.level),@"style":@(window.styleMask),@"miniaturized":@(window.isMiniaturized),
                @"hasParent":[NSNumber numberWithBool:window.parentWindow!=nil],@"sheet":@(window.isSheet)}:NSNull.null;
        }
        [rows addObject:row];
    }
    CFArrayRef last=CGWindowListCreate(kCGWindowListOptionAll,kCGNullWindowID);
    NSSet *closed=surfaceIDs(last);if(last)CFRelease(last);
    valid=valid&&opened&&[opened isEqual:closed]&&[opened isEqual:described]&&rows.count<=64;
    return @{@"complete":@(valid),@"openingCount":@(opened.count),@"describedCount":@(descriptions.count),
        @"closingCount":@(closed.count),@"surfaces":valid?rows:@[],@"uptime":@(NSProcessInfo.processInfo.systemUptime)};
}
