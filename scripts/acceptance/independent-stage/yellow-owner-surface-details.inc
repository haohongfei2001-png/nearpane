#include "yellow-surface-catalog.inc"
static NSArray *pairedFixtureSurfaces(YellowNumberReader reader) {
    NSMutableArray *result=[NSMutableArray array];
    for(NSDictionary *t in @[targets[0],targets[2]]){
        if(!ownerMatches(t)){[result addObject:@{@"complete":@NO,@"reason":@"originalOwner"}];continue;}
        pid_t pid=[t[@"pid"] intValue];
        NSString *bundle=t==targets[0]?@"com.holdsnow.stage-engine-fixture-a":@"com.holdsnow.stage-engine-fixture-b";
        AXUIElementRef app=AXUIElementCreateApplication(pid);CFTypeRef raw=NULL;
        AXError rc=app?AXUIElementSetMessagingTimeout(app,.10):kAXErrorFailure;
        if(rc==kAXErrorSuccess)rc=AXUIElementCopyAttributeValue(app,kAXWindowsAttribute,&raw);
        NSArray *list=rc==kAXErrorSuccess&&raw&&CFGetTypeID(raw)==CFArrayGetTypeID()?(__bridge NSArray *)raw:nil;
        NSMutableArray *windows=[NSMutableArray array];
        if(list.count<=64)for(id entry in list){
            AXUIElementRef window=(__bridge AXUIElementRef)entry;pid_t owner=0;CGWindowID number=0;
            if(CFGetTypeID(window)!=AXUIElementGetTypeID()){[windows addObject:@{@"valid":@NO}];continue;}
            AXError ownerRead=AXUIElementGetPid(window,&owner);
            if(ownerRead!=kAXErrorSuccess||owner!=pid){[windows addObject:@{@"valid":@NO,@"ownerRead":@(ownerRead)}];continue;}
            AXError timeout=AXUIElementSetMessagingTimeout(window,.10);
            if(timeout!=kAXErrorSuccess){[windows addObject:@{@"valid":@NO,@"timeout":@(timeout)}];continue;}
            AXError numberRead=reader(window,&number);
            NSMutableDictionary *attrs=[@{@"valid":@YES,
                @"ownerRead":@(ownerRead),@"numberRead":@(numberRead),@"number":numberRead==kAXErrorSuccess?@(number):NSNull.null} mutableCopy];
            for(NSString *attribute in @[(__bridge NSString *)kAXRoleAttribute,(__bridge NSString *)kAXSubroleAttribute]){
                CFTypeRef rawRole=NULL;AXError status=AXUIElementCopyAttributeValue(window,(__bridge CFStringRef)attribute,&rawRole);
                NSString *role=rawRole&&CFGetTypeID(rawRole)==CFStringGetTypeID()?(__bridge NSString *)rawRole:nil;
                attrs[attribute]=@{@"status":@(status),@"value":[role hasPrefix:@"AX"]&&role.length<=64?role:NSNull.null};
                if(rawRole)CFRelease(rawRole);
            }
            [windows addObject:attrs];
        }
        NSDictionary *cg=surfaceCatalog(pid,NO),*state=readJSON([t[@"directory"] stringByAppendingPathComponent:@"state.json"]);
        NSDictionary *local=state[@"ownSurfaceCatalog"];double age=yellowNow()-[local[@"uptime"] doubleValue];
        BOOL bound=ownerMatches(t)&&[state[@"pid"] isEqual:t[@"pid"]]&&[state[@"birth"] isEqual:t[@"birth"]]&&
            [state[@"nonce"] isEqual:runNonce]&&[state[@"bundle"] isEqual:bundle]&&[[NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleIdentifier isEqual:bundle]&&age>=0&&age<=.4;
        NSSet *external=[NSSet setWithArray:[cg[@"surfaces"] valueForKey:@"number"]?:@[]];
        NSSet *internal=[NSSet setWithArray:[local[@"surfaces"] valueForKey:@"number"]?:@[]];
        BOOL complete=bound&&[cg[@"complete"] isEqual:@YES]&&[local[@"complete"] isEqual:@YES]&&
            [external isEqual:internal]&&list&&windows.count==list.count;
        for(NSDictionary *window in windows)complete=complete&&[window[@"valid"] isEqual:@YES];
        [result addObject:@{@"complete":@(complete),@"pid":t[@"pid"],@"birth":t[@"birth"],@"bundle":state[@"bundle"]?:NSNull.null,
            @"fixtureAge":@(age),@"fixtureBound":@(bound),@"external":cg,@"fixture":bound?local:NSNull.null,
            @"axWindowsRead":@(rc),@"axWindows":windows,@"documents":bound?[state[@"windows"] valueForKey:@"number"]?:@[]:@[],
            @"ownerHidden":bound?state[@"applicationHidden"]?:NSNull.null:NSNull.null}];
        if(raw)CFRelease(raw);if(app)CFRelease(app);
    }
    return result;
}
