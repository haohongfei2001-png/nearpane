#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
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
          ([mode isEqual:@"prefix"] && [ident hasPrefix:needle]) ||
          ([mode isEqual:@"text"] && ([t isEqual:needle]||[d isEqual:needle]||[v isEqual:needle])) ||
          ([mode isEqual:@"role"] && [role isEqual:needle]);
        if ([mode isEqual:@"collect"] && (ident.length || t.length || d.length || v.length) && seen.count<600) {
            NSMutableArray *rows=(NSMutableArray *)[NSThread currentThread].threadDictionary[@"auditRows"];
            if (rows.count<180 && (role.length>0)) [rows addObject:@{@"identifier":ident,@"role":role,@"title":t,@"description":d,@"value":v.length>150 ? [v substringToIndex:150] : v}];
        }
        if (matches) {
            CGRect r=CGRectZero;
            NSMutableDictionary *row=[@{@"id":ident,@"role":role,@"title":t,@"description":d,@"value":v} mutableCopy];
            if (rect(e,&r)) row[@"frame"]=@[@(r.origin.x),@(r.origin.y),@(r.size.width),@(r.size.height)];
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
int main(int argc, const char **argv) { @autoreleasepool {
    if(argc<2) return 2;
    NSString *op=@(argv[1]);
    if([op isEqual:@"access"]) { output(@{@"ax":@(AXIsProcessTrusted()),@"post":@(CGPreflightPostEventAccess()),@"screen":@(CGPreflightScreenCaptureAccess())}); return 0; }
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
    if([op isEqual:@"hover"] && argc==4) {
        if (!CGPreflightPostEventAccess()) return 4;
        post(kCGEventMouseMoved,CGPointMake(atof(argv[2]),atof(argv[3]))); output(@{@"posted":@YES});return 0;
    }
    if([op isEqual:@"dump"] && argc==3) {
        NSMutableArray *rows=[NSMutableArray array]; [NSThread currentThread].threadDictionary[@"auditRows"]=rows;
        AXUIElementRef a=AXUIElementCreateApplication(atoi(argv[2])); AXUIElementSetMessagingTimeout(a,0.5);
        probe(a,@"collect",@"",NO); CFRelease(a);output(rows);return 0;
    }
    if([op isEqual:@"point"] && argc==4) {
        AXUIElementRef sys=AXUIElementCreateSystemWide(),hit=NULL; pid_t pid=-1;
        AXError rc=AXUIElementCopyElementAtPosition(sys,atof(argv[2]),atof(argv[3]),&hit);
        if(hit) { AXUIElementGetPid(hit,&pid); CFRelease(hit); } CFRelease(sys);output(@{@"pid":@(pid),@"rc":@(rc)});return 0;
    }
    if(([op isEqual:@"click"] && argc==4)||([op isEqual:@"drag"] && argc==6)) {
        if (!CGPreflightPostEventAccess()) return 4;
        CGPoint a=CGPointMake(atof(argv[2]),atof(argv[3])),b=a;
        BOOL drag=[op isEqual:@"drag"];
        if(drag) b=CGPointMake(atof(argv[4]),atof(argv[5]));
        post(kCGEventMouseMoved,a); usleep(110000);post(kCGEventLeftMouseDown,a);usleep(125000);
        if(drag) for(int j=1;j<=48;j++) { CGFloat f=j/48.; post(kCGEventLeftMouseDragged,CGPointMake(a.x+(b.x-a.x)*f,a.y+(b.y-a.y)*f));usleep(18000); }
        usleep(150000);post(kCGEventLeftMouseUp,b); output(@{@"posted":@YES});return 0;
    }
    return 2;
}}
