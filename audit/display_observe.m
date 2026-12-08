#import "Lab.h"
#import <unistd.h>

static id attr(id e, NSString *k) {
    if(!e)return nil; CFTypeRef value=NULL;
    AXError status=AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e,(__bridge CFStringRef)k,&value);
    return status==kAXErrorSuccess&&value?CFBridgingRelease(value):nil;
}
static NSString *str(id e,NSString *key){id value=attr(e,key);return [value isKindOfClass:NSString.class]?value:@"";}
static NSArray *axBox(id e){
    id pos=attr(e,@"AXPosition"),size=attr(e,@"AXSize");CGPoint p;CGSize s;
    if(!pos||!size||CFGetTypeID((__bridge CFTypeRef)pos)!=AXValueGetTypeID()||CFGetTypeID((__bridge CFTypeRef)size)!=AXValueGetTypeID())return @[];
    if(!AXValueGetValue((__bridge AXValueRef)pos,kAXValueCGPointType,&p)||!AXValueGetValue((__bridge AXValueRef)size,kAXValueCGSizeType,&s))return @[];
    return rectArray((CGRect){p,s});
}
static void scan(id e,NSMutableArray *all,NSMutableSet *seen,NSUInteger depth){
    if(!e||depth>28||seen.count>=1200||[seen containsObject:e])return;
    [seen addObject:e];[all addObject:e];for(id child in attr(e,@"AXChildren"))scan(child,all,seen,depth+1);
}
static NSArray *indexed(id app) {
    NSMutableArray *nodes=[NSMutableArray new];NSMutableSet *seen=[NSMutableSet new];
    for(id w in attr(app,@"AXWindows"))scan(w,nodes,seen,0);scan(app,nodes,seen,0);return nodes;
}
static id find(NSArray *nodes,NSString *ident){for(id n in nodes)if([str(n,@"AXIdentifier") isEqual:ident])return n;return nil;}
static NSArray *activeScreens(void){
    CGDirectDisplayID ids[32];uint32_t n=0;if(CGGetActiveDisplayList(32,ids,&n)!=kCGErrorSuccess)return @[];
    NSMutableArray *rows=[NSMutableArray new];for(uint32_t i=0;i<n;i++)[rows addObject:@{@"id":@(ids[i]),@"main":@(CGDisplayIsMain(ids[i])!=0),@"mirrors":@(CGDisplayMirrorsDisplay(ids[i])),@"bounds":rectArray(CGDisplayBounds(ids[i])),@"pixels":@[@(CGDisplayPixelsWide(ids[i])),@(CGDisplayPixelsHigh(ids[i]))]}];return rows;
}
static void press(id e){if(e)AXUIElementPerformAction((__bridge AXUIElementRef)e,kAXPressAction);}
int main(int argc,char **argv){@autoreleasepool{
    if(argc<4||!hosted())return 64;NSString *base=@(argv[1]),*path=[@(argv[2]) stringByResolvingSymlinksInPath],*op=@(argv[3]);
    NSRunningApplication *host=nil;for(NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications)if([a.bundleURL.path.stringByResolvingSymlinksInPath isEqual:path]){host=a;break;}
    if(!host){emit(@{@"error":@"candidate is not running"});return 0;}
    if([op isEqual:@"terminate-owned"]){emit(@{@"candidatePID":@(host.processIdentifier),@"accepted":@([host terminate])});return 0;}
    NSDictionary *a=fixtureIdentity(base,@"A");id app=CFBridgingRelease(AXUIElementCreateApplication(host.processIdentifier));
    id ext=a?CFBridgingRelease(AXUIElementCreateApplication([a[@"pid"] intValue])):nil;
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app,1);NSArray *nodes=indexed(app);
    NSMutableDictionary *report=[@{@"ax":@(AXIsProcessTrusted()),@"candidatePID":@(host.processIdentifier),@"active":activeScreens()} mutableCopy];
    if([op isEqual:@"arrange"]){
        NSDictionary *d=readJSON([base stringByAppendingPathComponent:@"display.json"]);CGDirectDisplayID vd=[d[@"id"] unsignedIntValue];CGRect v=CGDisplayBounds(vd),m=CGDisplayBounds(CGMainDisplayID());CGDisplayConfigRef cfg=NULL;
        if(!vd||vd==CGMainDisplayID()||![d[@"status"] isEqual:@"READY"]||!CGDisplayIsActive(vd))return 65;
        CGError start=CGBeginDisplayConfiguration(&cfg),origin=kCGErrorFailure,done=kCGErrorFailure;
        if(start==0){origin=CGConfigureDisplayOrigin(cfg,vd,m.origin.x,CGRectGetMaxY(m));if(origin==0)done=CGCompleteDisplayConfiguration(cfg,kCGConfigureForSession);else CGCancelDisplayConfiguration(cfg);}
        report[@"start"]=@(start);report[@"origin"]=@(origin);report[@"commit"]=@(done);
    }else if([op isEqual:@"move"]&&argc==7){
        NSString *name=@(argv[4]);id target=nil;if([@[@"A0",@"A1"] containsObject:name]&&a)target=find(attr(ext,@"AXWindows"),name);
        else if([name isEqual:@"nearpane-main-window"])target=find(attr(app,@"AXWindows"),name);
        CGPoint p=CGPointMake(atof(argv[5]),atof(argv[6]));id value=CFBridgingRelease(AXValueCreate(kAXValueCGPointType,&p));
        report[@"moved"]=name;report[@"axSetStatus"]=@(target?AXUIElementSetAttributeValue((__bridge AXUIElementRef)target,kAXPositionAttribute,(__bridge CFTypeRef)value):kAXErrorInvalidUIElement);
    }else if([op isEqual:@"press"]&&argc==5){
        id target=find(nodes,@(argv[4]));report[@"found"]=@(target!=nil);if(target)report[@"axPress"]=@(AXUIElementPerformAction((__bridge AXUIElementRef)target,kAXPressAction));
    }else if([op isEqual:@"set-right"]){
        id group=find(nodes,@"sidebar-position");for(id item in attr(group,@"AXChildren")){
            if([str(item,@"AXRole") isEqual:@"AXRadioButton"]&&[str(item,@"AXDescription") isEqual:@"右侧"]){
                report[@"previous"]=attr(item,@"AXValue")?:NSNull.null;
                report[@"rightPress"]=@(AXUIElementPerformAction((__bridge AXUIElementRef)item,kAXPressAction));break;
            }
        }
    }else if([op isEqual:@"select-virtual"]||[op isEqual:@"select-primary"]){
        id target=find(nodes,@"sidebar-display");NSMutableArray *matches=[NSMutableArray new],*titles=[NSMutableArray new];if(target){press(target);usleep(330000);}
        for(id item in indexed(app))if([str(item,@"AXRole") isEqual:@"AXMenuItem"]){
            NSString *title=str(item,@"AXTitle");if(!title.length)title=str(item,@"AXDescription");if([title containsString:@"显示器"])[titles addObject:title];
            if(([op isEqual:@"select-virtual"]&&[title containsString:@"800"]&&[title containsString:@"600"])||
               ([op isEqual:@"select-primary"]&&[title isEqual:@"主显示器"]))[matches addObject:item];
        }
        report[@"pickerFound"]=@(target!=nil);report[@"menuTitles"]=titles;
        if(matches.count==1)report[@"selectStatus"]=@(AXUIElementPerformAction((__bridge AXUIElementRef)matches.firstObject,kAXPressAction));
        else if(target)AXUIElementPerformAction((__bridge AXUIElementRef)target,kAXCancelAction);
    }else if([op isEqual:@"snapshot"]){
        NSMutableArray *cw=[NSMutableArray new],*ow=[NSMutableArray new],*axRemote=[NSMutableArray new],*hostAX=[NSMutableArray new];
        NSArray *windowList=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly,kCGNullWindowID));
        for(NSDictionary *w in windowList){int pid=[w[(__bridge NSString*)kCGWindowOwnerPID] intValue];
            if(pid!=host.processIdentifier&&(!a||pid!=[a[@"pid"] intValue]))continue;
            CGRect r;id b=w[(__bridge NSString*)kCGWindowBounds];if(!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)b,&r))continue;
            [(pid==host.processIdentifier?cw:ow) addObject:@{@"id":w[(__bridge NSString*)kCGWindowNumber],@"layer":w[(__bridge NSString*)kCGWindowLayer],@"frame":rectArray(r),@"title":w[(__bridge NSString*)kCGWindowName]?:@""}];
        }
        for(id w in attr(ext,@"AXWindows"))[axRemote addObject:@{@"id":str(w,@"AXIdentifier"),@"frame":axBox(w)}];
        for(id w in attr(app,@"AXWindows")){NSMutableArray *sub=[NSMutableArray new];scan(w,sub,[NSMutableSet new],0);NSMutableArray *ids=[NSMutableArray new];for(id el in sub){NSString *s=str(el,@"AXIdentifier");if([s hasPrefix:@"nearpane-domain-"]||[s containsString:@".restore"])[ids addObject:s];}
            [hostAX addObject:@{@"id":str(w,@"AXIdentifier"),@"frame":axBox(w),@"panelControls":ids}];}
        id toggle=find(nodes,@"settings-public-boundary-enabled"),picker=find(nodes,@"sidebar-display");
        id group=find(nodes,@"sidebar-position");for(id item in attr(group,@"AXChildren")){
            if([str(item,@"AXRole") isEqual:@"AXRadioButton"]&&[attr(item,@"AXValue") boolValue])report[@"selectedEdge"]=str(item,@"AXDescription");
        }
        report[@"hostCG"]=cw;report[@"fixtureCG"]=ow;report[@"fixtureAX"]=axRemote;report[@"hostAX"]=hostAX;report[@"fixtureWindowIDs"]=a[@"windows"]?:@[];
        report[@"boundaryEnabled"]=attr(toggle,@"AXValue")?:NSNull.null;report[@"needsPermission"]=@(find(nodes,@"settings-public-boundary-authorize")!=nil);
        report[@"displayChoice"]=[attr(picker,@"AXValue") description]?:@"";report[@"frontPID"]=@(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier);
    }
    emit(report);return 0;
}}
