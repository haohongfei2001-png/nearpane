// Disposable UI driver shared by the task and feedback workflows; include after core.m.
#import <signal.h>
#import <errno.h>

static NSArray *quitChildren(id box, int maxDepth) {
    if(!box)return @[];
    NSMutableArray *found=[NSMutableArray new],*pending=[NSMutableArray arrayWithObject:@[box,@0]];
    NSMutableSet *seen=[NSMutableSet new];
    for(NSUInteger i=0;i<pending.count&&i<320;i++){NSArray *pair=pending[i];id node=pair[0];int depth=[pair[1] intValue];
        if([seen containsObject:node])continue;[seen addObject:node];[found addObject:node];
        if(depth>=maxDepth)continue;
        id kids=attr((__bridge AXUIElementRef)node,@"AXChildren");if([kids isKindOfClass:NSArray.class])for(id k in kids)[pending addObject:@[k,@(depth+1)]];
    }return found;
}
static BOOL physicalMenuAction(AXUIElementRef menu,NSString *targetName,NSString *targetID) {
    if(!CGPreflightPostEventAccess())return NO;id p=attr(menu,@"AXPosition"),s=attr(menu,@"AXSize");CGPoint o;CGSize z;
    if(!p||!s||CFGetTypeID((__bridge CFTypeRef)p)!=AXValueGetTypeID()||CFGetTypeID((__bridge CFTypeRef)s)!=AXValueGetTypeID()||
       !AXValueGetValue((__bridge AXValueRef)p,kAXValueCGPointType,&o)||!AXValueGetValue((__bridge AXValueRef)s,kAXValueCGSizeType,&z)||z.width<1||z.height<1)return NO;
    CGPoint c=CGPointMake(o.x+z.width/2,o.y+z.height/2);AXUIElementRef sys=AXUIElementCreateSystemWide(),hit=NULL;AXError rc=AXUIElementCopyElementAtPosition(sys,c.x,c.y,&hit);CFRelease(sys);
    if(rc!=kAXErrorSuccess||!hit)return NO;id box=CFBridgingRelease(hit);pid_t pid=0;AXUIElementGetPid((__bridge AXUIElementRef)box,&pid);if(pid!=app.processIdentifier)return NO;
    BOOL OK=NO;for(int i=0;box&&i<8;i++){AXUIElementRef x=(__bridge AXUIElementRef)box;
      NSString *ident=scalar(attr(x,@"AXIdentifier")),*title=scalar(attr(x,@"AXTitle")),*desc=scalar(attr(x,@"AXDescription"));
      if(CFEqual(x,menu)||((!targetID.length||[ident isEqual:targetID])&&([title isEqual:targetName]||[desc isEqual:targetName]))){OK=YES;break;}box=attr(x,@"AXParent");}
    if(!OK)return NO;CGEventType modes[]={kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp};
    for(int i=0;i<3;i++){CGEventRef e=CGEventCreateMouseEvent(NULL,modes[i],c,kCGMouseButtonLeft);if(!e)return NO;if(i)CGEventSetIntegerValueField(e,kCGMouseEventClickState,1);
      CGEventPost(kCGHIDEventTap,e);CFRelease(e);waitMS(42);}
    logEvent(@"physicalMenuAction",@{@"title":targetName,@"id":targetID ?: @"",@"point":@[@(c.x),@(c.y)],@"actualHitPID":@(pid)});
    return YES;
}
static BOOL pidExists(pid_t p){errno=0;return kill(p,0)==0||errno==EPERM;}
static BOOL verifyGone(pid_t pid,int tenths){
    for(int i=0;i<tenths;i++){if(!pidExists(pid))return YES;
        [[NSRunLoop currentRunLoop]runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];}
    return !pidExists(pid);
}
static BOOL quitThroughProductMenu(void) {
    pid_t old=app.processIdentifier;BOOL dispatched=NO;
    for(NSString *attribute in @[@"AXExtrasMenuBar",@"AXMenuBar"]){
        id bar=attr(root,attribute);if(!bar)continue;id owner=nil;
        for(id b in quitChildren(bar,1)){AXUIElementRef x=(__bridge AXUIElementRef)b;
          if([scalar(attr(x,@"AXTitle")) isEqual:@"Nearpane"]||[scalar(attr(x,@"AXDescription")) isEqual:@"Nearpane"]){owner=b;break;}}
        if(!owner)continue;AXUIElementRef item=(__bridge AXUIElementRef)owner;
        BOOL buttonMouse=physicalMenuAction(item,@"Nearpane",@"");
        AXError opening=buttonMouse?kAXErrorSuccess:AXUIElementPerformAction(item,kAXPressAction);waitMS(360);
        NSMutableArray *candidates=[NSMutableArray new];id found=nil;
        for(id b in quitChildren(owner,4)){AXUIElementRef x=(__bridge AXUIElementRef)b;
          NSString *idn=scalar(attr(x,@"AXIdentifier")),*title=scalar(attr(x,@"AXTitle"));
          if([scalar(attr(x,@"AXRole")) isEqual:@"AXMenuItem"]){[candidates addObject:@[idn,title]];
              if([title isEqual:@"退出 Nearpane"]&&([idn isEqual:@"quit"]||[idn isEqual:@"terminate:"])){found=b;break;}}}
        logEvent(@"quitMenu",@{@"origin":attribute,@"openViaMouse":@(buttonMouse),@"openStatus":@(opening),@"items":candidates,@"identified":@(found!=nil)});
        if(!found)continue;
        run(@"/usr/sbin/screencapture",@[@"-x",@"-t",@"png",[out stringByAppendingPathComponent:@"native-quit-menu.png"]]);
        AXUIElementRef quitItem=(__bridge AXUIElementRef)found;NSString *idn=scalar(attr(quitItem,@"AXIdentifier"));
        BOOL mouse=physicalMenuAction(quitItem,@"退出 Nearpane",idn);AXError sent=mouse?kAXErrorSuccess:AXUIElementPerformAction(quitItem,kAXPressAction);
        dispatched=mouse||sent==kAXErrorSuccess||sent==kAXErrorFailure||sent==kAXErrorCannotComplete;
        logEvent(@"quitInvoked",@{@"origin":attribute,@"mouse":@(mouse),@"status":@(sent),@"oldPID":@(old)});
        BOOL gone=verifyGone(old,190);BOOL cached=app.isTerminated;
        NSRunningApplication *fresh=[NSRunningApplication runningApplicationWithProcessIdentifier:old];
        logEvent(@"quitReadback",@{@"bsdPIDGone":@(gone),@"cachedAppTerminatedFlag":@(cached),@"freshWorkspaceLookup":@(fresh!=nil),
            @"freshBundle":fresh.bundleIdentifier ?: @"",@"freshTerminated":@(fresh.terminated),@"front":NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier ?: @""});
        if(gone)return YES;
        if(dispatched){snap(@"quit-pending-after-19s",YES);return NO;}
    }
    if(!dispatched)logEvent(@"quitUnavailable",@{@"reason":@"standard and status menu quit entry could not be invoked"});
    return NO;
}
