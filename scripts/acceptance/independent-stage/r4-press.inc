// Included by Controller. The launching acceptance Host can request a single
// exported AX button press or an independent read-only observation of its sidebar.
#import <Security/Security.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <errno.h>
#import <limits.h>
#import <stdint.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#include "r4-file-identity.h"
#include "r4-signed-host.h"

static BOOL r4Integer(id value,uint64_t *number) {
    if(![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value)==CFBooleanGetTypeID())return NO;
    if(!strchr("csilqCSILQ",[value objCType][0]) || [value objCType][1])return NO;
    NSString *text=[value stringValue];
    if(!text.length || [text rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location!=NSNotFound)return NO;
    errno=0;char *end=NULL;unsigned long long parsed=strtoull(text.UTF8String,&end,10);
    if(errno || !end || *end)return NO;
    *number=(uint64_t)parsed;return YES;
}
static NSString *r4Canonical(NSString *path) {
    if(![path isKindOfClass:NSString.class] || !path.isAbsolutePath)return nil;
    char resolved[PATH_MAX]={0};return realpath(path.fileSystemRepresentation,resolved)?@(resolved):nil;
}
static NSDictionary *r4ReadFile(NSString *path,NSData **bytes) {
    if(![path isKindOfClass:NSString.class] || !path.isAbsolutePath)return nil;
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK);
    if(fd<0)return nil;
    struct stat info={0};NSMutableData *data=[NSMutableData data];BOOL valid=fstat(fd,&info)==0 && S_ISREG(info.st_mode) &&
        info.st_uid==getuid() && info.st_nlink==1 && info.st_size>0 && info.st_size<=262144;
    char buffer[8192];
    while(valid) {
        ssize_t count=read(fd,buffer,sizeof(buffer));
        if(count<0 && errno==EINTR)continue;
        if(count<0){valid=NO;break;}if(count==0)break;
        [data appendBytes:buffer length:(NSUInteger)count];if(data.length>262144)valid=NO;
    }
    close(fd);
    id parsed=valid?[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]:nil;
    if(![parsed isKindOfClass:NSDictionary.class])return nil;
    if(bytes)*bytes=data;return parsed;
}
static BOOL r4HostMatches(NSDictionary *host) {
    uint64_t pid=0,started=0,number=0,device=0,inode=0;
    if(!r4Integer(host[@"pid"],&pid) || pid<=1 || pid>INT32_MAX || pid!=(uint64_t)getppid() ||
       !r4Integer(host[@"birth"],&started) || !started || !r4Integer(host[@"number"],&number) ||
       !number || number>UINT32_MAX || !r4Integer(host[@"device"],&device) ||
       !r4Integer(host[@"inode"],&inode) || ![host[@"executable"] isKindOfClass:NSString.class])return NO;
    char path[PROC_PIDPATHINFO_MAXSIZE]={0};
    if(birth((int32_t)pid)!=started || proc_pidpath((int32_t)pid,path,sizeof(path))<=0)return NO;
    // Foundation may spell /private/tmp as /tmp. Compare both canonical files
    // against the Host's original file identity, never a path-prefix exception.
    return r4FileIdentityMatches([host[@"executable"] fileSystemRepresentation],path,device,inode) &&
        pid==(uint64_t)getppid() && birth((int32_t)pid)==started;
}
static BOOL r4HostSignature(NSDictionary *host, NSString *phase, NSString *nonce) {
    if(!r4HostMatches(host))return NO;
    NSString *exe=r4Canonical(host[@"executable"]);
    NSString *app=exe.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
    NSBundle *bundle=app?[NSBundle bundleWithPath:app]:nil;uint64_t marker=0;
    if ([bundle.bundleIdentifier isEqual:@"com.holdsnow.nearpane.alpha"])
        return NPVerifiedR4Host([host[@"pid"] intValue], [host[@"birth"] unsignedLongLongValue], phase, nonce) && r4HostMatches(host);
    if(![exe.lastPathComponent isEqual:@"NearpaneHost"] ||
       ![r4Canonical(bundle.executablePath) isEqual:exe] ||
       ![bundle.bundleIdentifier isEqual:@"com.holdsnow.nearpane.independent-stage-candidate"] ||
       !r4Integer(bundle.infoDictionary[@"NearpaneIndependentStageAcceptance"],&marker) || marker!=1 ||
       bundle.infoDictionary[@"NearpaneIndependentStageWorkspace"]!=nil)return NO;
    SecRequirementRef requirement=NULL;SecCodeRef live=NULL;SecStaticCodeRef disk=NULL;
    OSStatus status=SecRequirementCreateWithString(CFSTR("identifier \"com.holdsnow.nearpane.independent-stage-candidate\""),kSecCSDefaultFlags,&requirement);
    NSDictionary *attributes=@{(__bridge NSString *)kSecGuestAttributePid:host[@"pid"]};
    if(status==errSecSuccess)status=SecCodeCopyGuestWithAttributes(NULL,(__bridge CFDictionaryRef)attributes,kSecCSDefaultFlags,&live);
    if(status==errSecSuccess)status=SecCodeCheckValidity(live,kSecCSStrictValidate,requirement);
    if(status==errSecSuccess)status=SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:app],kSecCSDefaultFlags,&disk);
    if(status==errSecSuccess)status=SecStaticCodeCheckValidity(disk,kSecCSStrictValidate,requirement);
    if(disk)CFRelease(disk);if(live)CFRelease(live);if(requirement)CFRelease(requirement);
    return status==errSecSuccess && r4HostMatches(host);
}
static BOOL r4Identifier(NSString *value,BOOL companionControls) {
    if(![value isKindOfClass:NSString.class] || !value.length || value.length>320)return NO;
    if([value hasPrefix:@"held-window:"]) return [[NSUUID alloc] initWithUUIDString:[value substringFromIndex:@"held-window:".length]] != nil;
    if(companionControls && [value hasPrefix:@"task-board-toggle-"])
        return [[NSUUID alloc] initWithUUIDString:[value substringFromIndex:@"task-board-toggle-".length]] != nil;
    for(NSString *prefix in @[@"current-desktop-window:",@"native-space-window:",@"stage-group-select:",@"native-held-group:"])
        if([value hasPrefix:prefix] && value.length>prefix.length)return YES;
    return NO;
}
static id r4Attribute(AXUIElementRef element,CFStringRef attribute,AXError *error) {
    CFTypeRef value=NULL;AXError result=AXUIElementCopyAttributeValue(element,attribute,&value);
    if(error)*error=result;
    if(result!=kAXErrorSuccess){if(value)CFRelease(value);return nil;}
    return CFBridgingRelease(value);
}
static BOOL r4Element(id value) { return value && CFGetTypeID((__bridge CFTypeRef)value)==AXUIElementGetTypeID(); }
static BOOL r4RectValues(id position,id size,CGRect *frame) {
    CGPoint p=CGPointZero;CGSize s=CGSizeZero;
    if(!position || !size || CFGetTypeID((__bridge CFTypeRef)position)!=AXValueGetTypeID() ||
       CFGetTypeID((__bridge CFTypeRef)size)!=AXValueGetTypeID() ||
       !AXValueGetValue((__bridge AXValueRef)position,kAXValueCGPointType,&p) ||
       !AXValueGetValue((__bridge AXValueRef)size,kAXValueCGSizeType,&s) ||
       !isfinite(p.x) || !isfinite(p.y) || !isfinite(s.width) || !isfinite(s.height) || s.width<=0 || s.height<=0)return NO;
    *frame=CGRectMake(p.x,p.y,s.width,s.height);return YES;
}
static BOOL r4Rect(AXUIElementRef element,CGRect *frame,AXError *error) {
    AXError a=kAXErrorFailure,b=kAXErrorFailure;
    id position=r4Attribute(element,kAXPositionAttribute,&a),size=r4Attribute(element,kAXSizeAttribute,&b);
    if(error)*error=a!=kAXErrorSuccess?a:b;
    return r4RectValues(position,size,frame);
}
static NSArray *r4Frame(CGRect frame) { return @[@(frame.origin.x),@(frame.origin.y),@(frame.size.width),@(frame.size.height)]; }
// A member button is drawn inside its group card. Observe the original AX
// ancestor to locate that card's feedback border without inferring padding.
static NSDictionary *r4MemberCard(AXUIElementRef button,AXUIElementRef panel,pid_t pid,CGRect panelFrame,double deadline) {
    id cursor=(__bridge id)button;
    for(unsigned depth=0;depth<12 && NSProcessInfo.processInfo.systemUptime<deadline;depth++) {
        cursor=r4Attribute((__bridge AXUIElementRef)cursor,kAXParentAttribute,NULL);
        if(!r4Element(cursor) || CFEqual((__bridge CFTypeRef)cursor,panel))return nil;
        AXUIElementRef parent=(__bridge AXUIElementRef)cursor;
        pid_t owner=0;
        if(AXUIElementGetPid(parent,&owner)!=kAXErrorSuccess || owner!=pid)return nil;
        id identifier=r4Attribute(parent,kAXIdentifierAttribute,NULL);
        NSString *prefix=@"native-window-group:";
        if(![identifier isKindOfClass:NSString.class] || ![identifier hasPrefix:prefix])continue;
        if(![[NSUUID alloc] initWithUUIDString:[identifier substringFromIndex:prefix.length]])return nil;
        id window=r4Attribute(parent,kAXWindowAttribute,NULL);
        CGRect frame;
        if(!r4Element(window) || !CFEqual((__bridge CFTypeRef)window,panel) ||
           !r4Rect(parent,&frame,NULL) || !CGRectContainsRect(panelFrame,frame))return nil;
        return @{@"identifier":identifier,@"frame":r4Frame(frame),@"ownerPID":@(owner),@"sameRetainedPanel":@YES};
    }
    return nil;
}
static BOOL r4SameFrame(CGRect a,CGRect b) {
    return fabs(a.origin.x-b.origin.x)<=2 && fabs(a.origin.y-b.origin.y)<=2 &&
        fabs(a.size.width-b.size.width)<=2 && fabs(a.size.height-b.size.height)<=2;
}
static BOOL r4ContextCheck(NSMutableDictionary *checks,NSString *key,BOOL value) {
    checks[key]=@(value);return value;
}
static BOOL r4CGPanel(NSDictionary *host,CGRect *frame) {
    CFArrayRef raw=CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly,kCGNullWindowID);
    NSArray *rows=CFBridgingRelease(raw);if(![rows isKindOfClass:NSArray.class] || rows.count>16384)return NO;
    NSUInteger found=0;CGRect result=CGRectNull;
    for(id item in rows) {
        if(![item isKindOfClass:NSDictionary.class])return NO;
        uint64_t number=0;if(!r4Integer(item[(__bridge NSString *)kCGWindowNumber],&number))return NO;
        if(number!=[host[@"number"] unsignedLongLongValue])continue;
        uint64_t pid=0;id bounds=item[(__bridge NSString *)kCGWindowBounds],alpha=item[(__bridge NSString *)kCGWindowAlpha];
        if(!r4Integer(item[(__bridge NSString *)kCGWindowOwnerPID],&pid) || pid!=[host[@"pid"] unsignedLongLongValue] ||
           ![bounds isKindOfClass:NSDictionary.class] || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds,&result) ||
           CGRectIsNull(result) || CGRectIsInfinite(result) || CGRectIsEmpty(result) ||
           ![alpha isKindOfClass:NSNumber.class] || !isfinite([alpha doubleValue]) || [alpha doubleValue]<=0)return NO;
        id on=item[(__bridge NSString *)kCGWindowIsOnscreen];
        if(on && (CFGetTypeID((__bridge CFTypeRef)on)!=CFBooleanGetTypeID() || ![on boolValue]))return NO;
        found++;
    }
    if(found!=1 || !r4HostMatches(host))return NO;*frame=result;return YES;
}
typedef AXError (*R4WindowNumber)(AXUIElementRef,CGWindowID *);
static BOOL r4MapsToPanel(AXUIElementRef element,NSDictionary *host,R4WindowNumber reader,NSMutableDictionary *diagnostic) {
    pid_t pid=0;CGWindowID number=0;
    AXError ownerError=element?AXUIElementGetPid(element,&pid):kAXErrorInvalidUIElement;
    BOOL ownerMatches=ownerError==kAXErrorSuccess && pid==[host[@"pid"] intValue];
    BOOL attempted=element && reader && ownerMatches;
    AXError numberError=attempted?reader(element,&number):kAXErrorFailure;
    if(diagnostic) {
        diagnostic[@"ownerRead"]=@(ownerError);diagnostic[@"ownerMatches"]=@(ownerMatches);
        diagnostic[@"canonicalNumberRead"]=attempted?@(numberError):@"NOT_RUN";
        diagnostic[@"canonicalNumber"]=attempted && numberError==kAXErrorSuccess?@(number):NSNull.null;
        diagnostic[@"expectedNumber"]=host[@"number"];
    }
    return attempted && numberError==kAXErrorSuccess && number==[host[@"number"] unsignedIntValue];
}
static AXUIElementRef r4CopyPanel(AXUIElementRef application,NSDictionary *host,R4WindowNumber reader,AXError *error) CF_RETURNS_RETAINED;
static AXUIElementRef r4CopyPanel(AXUIElementRef application,NSDictionary *host,R4WindowNumber reader,AXError *error) {
    id rows=r4Attribute(application,kAXWindowsAttribute,error);
    if(![rows isKindOfClass:NSArray.class] || [rows count]>128)return NULL;
    AXUIElementRef found=NULL;
    for(id row in rows) {
        if(!r4Element(row))return NULL;
        AXUIElementRef element=(__bridge AXUIElementRef)row;
        if(r4MapsToPanel(element,host,reader,nil)) {
            if(found && !CFEqual(found,element))return NULL;found=element;
        }
    }
    return found?(AXUIElementRef)CFRetain(found):NULL;
}
static id r4BatchField(AXError status,id fields,NSUInteger index,AXError *error) {
    if(status!=kAXErrorSuccess || ![fields isKindOfClass:NSArray.class] || [fields count]!=6 || index>=6) {
        *error=status==kAXErrorSuccess?kAXErrorFailure:status;return nil;
    }
    id value=fields[index];CFTypeRef raw=(__bridge CFTypeRef)value;
    if(CFGetTypeID(raw)==AXValueGetTypeID() && AXValueGetType((AXValueRef)raw)==kAXValueAXErrorType) {
        AXError actual=kAXErrorFailure;
        if(!AXValueGetValue((AXValueRef)raw,kAXValueAXErrorType,&actual))actual=kAXErrorFailure;
        *error=actual;return nil;
    }
    if(raw==kCFNull){*error=kAXErrorNoValue;return nil;}
    *error=kAXErrorSuccess;return value;
}
static BOOL r4Button(AXUIElementRef element,AXUIElementRef panel,NSDictionary *host,NSSet<NSString *> *identifiers,
                     CGRect panelFrame,BOOL discoverActions,NSMutableDictionary *diagnostic) {
    // Exported SwiftUI AX reads may briefly wait for the real Host's main queue.
    // This only bounds discovery/readback; it does not retry an issued action.
    AXUIElementSetMessagingTimeout(element,.25f);
    NSArray *keys=@[(__bridge NSString *)kAXRoleAttribute,@"AXIdentifier",(__bridge NSString *)kAXEnabledAttribute,
        (__bridge NSString *)kAXWindowAttribute,(__bridge NSString *)kAXPositionAttribute,(__bridge NSString *)kAXSizeAttribute];
    CFArrayRef raw=NULL;
    AXError batch=AXUIElementCopyMultipleAttributeValues(element,(__bridge CFArrayRef)keys,0,&raw);
    id fields=CFBridgingRelease(raw);
    diagnostic[@"batchRead"]=@(batch);
    diagnostic[@"batchFieldCount"]=@([fields isKindOfClass:NSArray.class]?[fields count]:0);
    AXError error=kAXErrorFailure;
    id role=r4BatchField(batch,fields,0,&error);
    diagnostic[@"role"]=[role isKindOfClass:NSString.class] && [role length]<=64?role:@"unknown";
    diagnostic[@"roleRead"]=@(error);
    id identifier=r4BatchField(batch,fields,1,&error);
    diagnostic[@"identifier"]=r4Identifier(identifier,identifier && [identifiers containsObject:identifier])?identifier:@"<redacted-or-absent>";
    diagnostic[@"identifierRead"]=@(error);
    if(![role isEqual:(__bridge NSString *)kAXButtonRole] || ![identifier isKindOfClass:NSString.class] ||
       ![identifiers containsObject:identifier])return NO;
    id enabled=r4BatchField(batch,fields,2,&error);
    BOOL enabledKnown=enabled && CFGetTypeID((__bridge CFTypeRef)enabled)==CFBooleanGetTypeID();
    BOOL isEnabled=enabledKnown && [enabled boolValue];
    diagnostic[@"enabledRead"]=@(error);diagnostic[@"enabled"]=enabledKnown?enabled:NSNull.null;
    id window=r4BatchField(batch,fields,3,&error);
    BOOL mapped=panel && r4Element(window) && CFEqual((__bridge AXUIElementRef)window,panel);
    diagnostic[@"windowRead"]=@(error);diagnostic[@"windowMatches"]=@(mapped);
    diagnostic[@"sameRetainedPanel"]=@(mapped);
    AXError positionError=kAXErrorFailure,sizeError=kAXErrorFailure;
    id position=r4BatchField(batch,fields,4,&positionError),size=r4BatchField(batch,fields,5,&sizeError);
    diagnostic[@"positionRead"]=@(positionError);diagnostic[@"sizeRead"]=@(sizeError);
    error=positionError!=kAXErrorSuccess?positionError:sizeError;
    CGRect bounds=CGRectNull;BOOL framed=r4RectValues(position,size,&bounds);
    if(framed)diagnostic[@"frame"]=r4Frame(bounds);
    diagnostic[@"frameRead"]=@(error);
    BOOL inside=framed && CGRectContainsRect(CGRectInset(panelFrame,-1,-1),bounds);
    diagnostic[@"insidePanel"]=@(inside);
    pid_t owner=0;AXError ownerRead=AXUIElementGetPid(element,&owner);
    BOOL own=ownerRead==kAXErrorSuccess && owner==[host[@"pid"] intValue];
    diagnostic[@"ownerRead"]=@(ownerRead);diagnostic[@"ownerMatches"]=@(own);
    BOOL presses=YES;
    if(discoverActions) {
        CFArrayRef actions=NULL;AXError actionRead=AXUIElementCopyActionNames(element,&actions);
        BOOL actionsKnown=actionRead==kAXErrorSuccess && actions && CFGetTypeID(actions)==CFArrayGetTypeID();
        presses=actionsKnown && CFArrayContainsValue(actions,CFRangeMake(0,CFArrayGetCount(actions)),kAXPressAction);
        if(actions)CFRelease(actions);diagnostic[@"pressSupported"]=actionsKnown?@(presses):NSNull.null;
        diagnostic[@"actionRead"]=@(actionRead);
    }
    // An offscreen match may be scrolled into view, but is never pressable.
    // Keep the same complete identity/ownership/action checks for that match.
    BOOL verified=isEnabled && mapped && framed && own && presses;
    diagnostic[@"verifiedControl"]=@(verified);
    return verified && inside;
}
static NSArray *r4Buttons(AXUIElementRef panel,NSDictionary *host,NSSet<NSString *> *identifiers,
                         CGRect frame,double deadline,NSMutableDictionary *report,NSMutableArray *offscreen) {
    NSMutableArray *queue=[NSMutableArray arrayWithObject:(__bridge id)panel],*matches=[NSMutableArray array],*rows=[NSMutableArray array];
    CFMutableSetRef visited=CFSetCreateMutable(NULL,0,&kCFTypeSetCallBacks);BOOL complete=YES;NSUInteger count=0;
    while(queue.count) {
        if(count>=768 || NSProcessInfo.processInfo.systemUptime>=deadline) {
            complete=NO;report[@"discoveryStopped"]=count>=768?@"nodeLimit":@"deadline";break;
        }
        id object=queue.lastObject;[queue removeLastObject];
        if(!r4Element(object)) {
            complete=NO;if(!report[@"firstIncompleteRead"])report[@"firstIncompleteRead"]=@{@"reason":@"invalidElement",@"visited":@(count)};
            continue;
        }
        AXUIElementRef node=(__bridge AXUIElementRef)object;
        if(CFSetContainsValue(visited,node))continue;CFSetAddValue(visited,node);count++;
        pid_t pid=0;AXError ownerRead=AXUIElementGetPid(node,&pid);
        if(ownerRead!=kAXErrorSuccess || pid!=[host[@"pid"] intValue]) {
            complete=NO;if(!report[@"firstIncompleteRead"])report[@"firstIncompleteRead"]=@{@"reason":@"ownerUnreadableOrChanged",
                @"visited":@(count),@"ownerRead":@(ownerRead),@"ownerMatches":@(ownerRead==kAXErrorSuccess && pid==[host[@"pid"] intValue])};
            continue;
        }
        NSMutableDictionary *row=[NSMutableDictionary dictionary];
        if(r4Button(node,panel,host,identifiers,frame,YES,row))
            [matches addObject:@{@"element":object,@"identifier":row[@"identifier"]}];
        else if(offscreen && [row[@"verifiedControl"] isEqual:@YES] && [row[@"insidePanel"] isEqual:@NO])
            [offscreen addObject:@{@"element":object,@"identifier":row[@"identifier"],@"offscreen":@YES}];
        if(rows.count<48)[rows addObject:row];
        AXError error=kAXErrorFailure;id children=r4Attribute(node,kAXChildrenAttribute,&error);
        row[@"childrenRead"]=@(error);row[@"childrenCount"]=[children isKindOfClass:NSArray.class]?@([children count]):NSNull.null;
        if(error==kAXErrorAttributeUnsupported || error==kAXErrorNoValue)continue;
        if(error!=kAXErrorSuccess || ![children isKindOfClass:NSArray.class] || [children count]>128) {
            complete=NO;if(!report[@"firstIncompleteRead"])report[@"firstIncompleteRead"]=@{@"reason":@"childrenUnreadableOrInvalid",
                @"visited":@(count),@"childrenRead":@(error),@"childrenCount":row[@"childrenCount"]};
            continue;
        }
        [queue addObjectsFromArray:children];
    }
    CFRelease(visited);report[@"visited"]=@(count);report[@"complete"]=@(complete);report[@"nodes"]=rows;
    report[@"remainingNodes"]=@(queue.count);
    report[@"matchingButtons"]=@(matches.count);
    if(offscreen)report[@"offscreenMatchingButtons"]=@(offscreen.count);
    return complete?matches:nil;
}
// Follow the actual target's AX ancestors. A scroll operation is confined to
// its original Host panel; nested scroll areas also clip the visible viewport.
static NSDictionary *r4ScrollContainer(AXUIElementRef button,AXUIElementRef panel,NSDictionary *host,
                                      CGRect panelFrame,double deadline) {
    id cursor=(__bridge id)button,nearest=nil;CGRect viewport=panelFrame;
    for(unsigned depth=0;depth<24 && NSProcessInfo.processInfo.systemUptime<deadline;depth++) {
        cursor=r4Attribute((__bridge AXUIElementRef)cursor,kAXParentAttribute,NULL);
        if(!r4Element(cursor))return nil;
        AXUIElementRef parent=(__bridge AXUIElementRef)cursor;pid_t pid=0;
        if(AXUIElementGetPid(parent,&pid)!=kAXErrorSuccess || pid!=[host[@"pid"] intValue])return nil;
        if(CFEqual(parent,panel))return nearest?@{@"element":nearest,@"viewport":[NSValue valueWithRect:viewport]}:nil;
        id role=r4Attribute(parent,kAXRoleAttribute,NULL);
        if(![role isEqual:(__bridge NSString *)kAXScrollAreaRole])continue;
        id window=r4Attribute(parent,kAXWindowAttribute,NULL);CGRect frame=CGRectNull;
        if(!r4Element(window) || !CFEqual((__bridge CFTypeRef)window,panel) || !r4Rect(parent,&frame,NULL))return nil;
        viewport=CGRectIntersection(viewport,frame);
        if(CGRectIsNull(viewport) || CGRectIsEmpty(viewport))return nil;
        if(!nearest)nearest=cursor;
    }
    return nil;
}
static NSArray *r4ScrollActions(AXUIElementRef element,NSMutableDictionary *report) {
    CFArrayRef actions=NULL;AXError read=AXUIElementCopyActionNames(element,&actions);
    NSArray *names=CFBridgingRelease(actions);
    BOOL valid=read==kAXErrorSuccess && [names isKindOfClass:NSArray.class] && names.count<=64;
    if(valid)for(id name in names)if(![name isKindOfClass:NSString.class])valid=NO;
    if(report){report[@"scrollbarActionsRead"]=@(read);report[@"scrollbarActions"]=valid?names:NSNull.null;}
    return valid?names:nil;
}
static BOOL r4SupportsAction(AXUIElementRef element,CFStringRef action) {
    return [r4ScrollActions(element,nil) containsObject:(__bridge NSString *)action];
}
static BOOL r4ScrollNumber(id value,double *number) {
    if(!value || CFGetTypeID((__bridge CFTypeRef)value)!=CFNumberGetTypeID())return NO;
    *number=[value doubleValue];return isfinite(*number);
}
static BOOL r4NextScrollValue(double minimum,double maximum,double current,int direction,
                              double *lower,double *upper,double *next) {
    if(!isfinite(minimum) || !isfinite(maximum) || !isfinite(current) || minimum>=maximum ||
       current<minimum || current>maximum || (direction!=1 && direction!=-1) ||
       !isfinite(*lower) || !isfinite(*upper) || *lower<minimum || *upper>maximum || *lower>*upper)return NO;
    if(direction>0)*lower=fmax(*lower,current);else *upper=fmin(*upper,current);
    if(*lower>*upper)return NO;
    *next=*lower+(*upper-*lower)/2;
    return isfinite(*next) && (direction>0?*next>current:*next<current);
}
static NSArray *r4ScrollInput(void) {
    const CGEventType types[]={kCGEventLeftMouseDown,kCGEventRightMouseDown,kCGEventOtherMouseDown,kCGEventKeyDown,kCGEventScrollWheel};
    NSMutableArray *counts=[NSMutableArray array];
    for(unsigned i=0;i<5;i++)[counts addObject:@(CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState,types[i]))];
    return counts;
}
static BOOL r4ScrollInputUnchanged(NSDictionary *state) {
    return [state[@"originalInput"] isEqual:r4ScrollInput()];
}
static BOOL r4OperatorStillCurrent(NSDictionary *config,NSDictionary *host);

// Only the actual original scroll area under this point can receive the wheel.
// A same-PID overlay or another module's scroll view is not a matching hit.
static BOOL r4ScrollViewportHit(AXUIElementRef area,AXUIElementRef panel,NSDictionary *host,CGPoint point,
                                double deadline,NSMutableDictionary *report) {
    AXUIElementRef system=AXUIElementCreateSystemWide(),hit=NULL;
    AXUIElementSetMessagingTimeout(system,.25f);
    AXError error=AXUIElementCopyElementAtPosition(system,point.x,point.y,&hit);CFRelease(system);
    report[@"hitRead"]=@(error);id cursor=CFBridgingRelease(hit);
    if(error!=kAXErrorSuccess || !r4Element(cursor))return NO;
    for(unsigned depth=0;depth<24 && NSProcessInfo.processInfo.systemUptime<deadline && r4Element(cursor);depth++) {
        AXUIElementRef element=(__bridge AXUIElementRef)cursor;pid_t pid=0;
        AXUIElementSetMessagingTimeout(element,.25f);
        id window=r4Attribute(element,kAXWindowAttribute,NULL);
        if(AXUIElementGetPid(element,&pid)!=kAXErrorSuccess || pid!=[host[@"pid"] intValue] ||
           !r4Element(window) || !CFEqual((__bridge CFTypeRef)window,panel))return NO;
        if(CFEqual(element,area)){report[@"sameOriginalScrollArea"]=@YES;return YES;}
        if(CFEqual(element,panel))return NO;
        cursor=r4Attribute(element,kAXParentAttribute,NULL);
    }
    return NO;
}
static BOOL r4ScrollWheel(AXUIElementRef button,AXUIElementRef panel,NSDictionary *host,NSDictionary *config,
                          CGRect panelFrame,NSDictionary *container,BOOL vertical,int direction,double deadline,
                          NSMutableDictionary *state,NSMutableDictionary *report) {
    CGRect viewport=[container[@"viewport"] rectValue];
    CGPoint point=CGPointMake(CGRectGetMidX(viewport),CGRectGetMidY(viewport));
    report[@"point"]=@[@(point.x),@(point.y)];report[@"action"]=@"CGEventScrollWheel";
    report[@"originalHIDInput"]=state[@"originalInput"];report[@"hidBefore"]=r4ScrollInput();
    report[@"postAccess"]=@(CGPreflightPostEventAccess());
    if(![report[@"postAccess"] boolValue] || !r4ScrollInputUnchanged(state) ||
       !r4OperatorStillCurrent(config,host) || !r4ScrollViewportHit((__bridge AXUIElementRef)container[@"element"],
           panel,host,point,deadline,report)) {
        report[@"reason"]=@"wheelContextOrHitUnconfirmed";return NO;
    }
    NSDictionary *fresh=r4ScrollContainer(button,panel,host,panelFrame,deadline);CGRect cg=CGRectNull,ax=CGRectNull;
    if(!fresh || !CFEqual((__bridge CFTypeRef)fresh[@"element"],(__bridge CFTypeRef)container[@"element"]) ||
       !CGRectEqualToRect([fresh[@"viewport"] rectValue],viewport) || !r4CGPanel(host,&cg) ||
       !r4SameFrame(cg,panelFrame) || !r4Rect(panel,&ax,NULL) || !r4SameFrame(ax,panelFrame) ||
       !r4HostMatches(host) || !r4ScrollInputUnchanged(state) || !r4OperatorStillCurrent(config,host) ||
       NSProcessInfo.processInfo.systemUptime>=deadline) {
        report[@"reason"]=@"wheelViewportOrInputChanged";return NO;
    }
    // The private state table identifies only this helper's event. Never
    // subtract an assumed event from the original HID/operator counters.
    CGEventSourceRef source=CGEventSourceCreate(kCGEventSourceStatePrivate);
    if(source)CGEventSourceSetLocalEventsSuppressionInterval(source,0);
    int32_t amount=(int32_t)fmax(1,fmin(320,floor((vertical?viewport.size.height:viewport.size.width)/3)));
    int32_t delta=-direction*amount;
    CGEventRef event=source?CGEventCreateScrollWheelEvent(source,kCGScrollEventUnitPixel,2,
        vertical?delta:0,vertical?0:delta):NULL;
    if(!event){if(source)CFRelease(source);report[@"reason"]=@"wheelCreationFailed";return NO;}
    CGEventSourceStateID own=CGEventSourceGetSourceStateID(source);
    report[@"privateSourceState"]=@(own);report[@"axis"]=vertical?@"vertical":@"horizontal";report[@"delta"]=@(delta);
    if(own==kCGEventSourceStatePrivate || own==kCGEventSourceStateCombinedSessionState || own==kCGEventSourceStateHIDSystemState) {
        CFRelease(event);CFRelease(source);report[@"reason"]=@"wheelPrivateSourceUnconfirmed";return NO;
    }
    uint64_t marker=0;arc4random_buf(&marker,sizeof(marker));
    CGEventSetFlags(event,0);CGEventSetLocation(event,point);
    CGEventSetIntegerValueField(event,kCGEventSourceUserData,(int64_t)marker);
    uint32_t before=CGEventSourceCounterForEventType(own,kCGEventScrollWheel),after=before;
    report[@"privateCounterBefore"]=@(before);report[@"marker"]=@(marker);
    if(!r4ScrollInputUnchanged(state) || !r4OperatorStillCurrent(config,host) || NSProcessInfo.processInfo.systemUptime>=deadline) {
        CFRelease(event);CFRelease(source);report[@"reason"]=@"wheelInputChangedBeforePost";return NO;
    }
    double started=NSProcessInfo.processInfo.systemUptime;
    report[@"actionStartedUptime"]=@(started);CGEventPost(kCGSessionEventTap,event);report[@"posted"]=@YES;
    double until=fmin(deadline,started+.25);
    do {
        pump(.01);after=CGEventSourceCounterForEventType(own,kCGEventScrollWheel);
    } while(after==before && r4ScrollInputUnchanged(state) && NSProcessInfo.processInfo.systemUptime<until);
    report[@"privateCounterAfter"]=@(after);report[@"hidAfter"]=r4ScrollInput();
    BOOL observed=(uint32_t)(after-before)==1 && r4ScrollInputUnchanged(state) && r4OperatorStillCurrent(config,host);
    report[@"privateEventObserved"]=@(observed);report[@"actionReturnedUptime"]=@(NSProcessInfo.processInfo.systemUptime);
    report[@"reason"]=observed?@"wheelObservedRequiresRediscovery":@"wheelEventOrInputUnconfirmed";
    CFRelease(event);CFRelease(source);return observed;
}
static BOOL r4RequestWheel(NSMutableDictionary *state,NSMutableDictionary *report,NSString *reason) {
    state[@"wheelFallback"]=@YES;report[@"rediscoverForWheel"]=@YES;report[@"reason"]=reason;return NO;
}
static BOOL r4ScrollButton(NSDictionary *selected,AXUIElementRef panel,NSDictionary *host,CGRect panelFrame,
                           NSDictionary *config,double deadline,NSMutableDictionary *state,NSMutableDictionary *report) {
    AXUIElementRef button=(__bridge AXUIElementRef)selected[@"element"];
    NSMutableDictionary *fresh=[NSMutableDictionary dictionary];
    r4Button(button,panel,host,[NSSet setWithObject:selected[@"identifier"]],panelFrame,YES,fresh);
    report[@"target"]=fresh;
    if(![fresh[@"verifiedControl"] isEqual:@YES]){report[@"reason"]=@"scrollTargetChanged";return NO;}
    NSDictionary *container=r4ScrollContainer(button,panel,host,panelFrame,deadline);
    if(!container){report[@"reason"]=@"scrollAncestorUnconfirmed";return NO;}
    CGRect viewport=[container[@"viewport"] rectValue],bounds=CGRectNull;
    if(!r4Rect(button,&bounds,NULL)){report[@"reason"]=@"scrollTargetFrameUnreadable";return NO;}
    report[@"viewport"]=r4Frame(viewport);report[@"targetFrame"]=r4Frame(bounds);
    if(CGRectContainsRect(CGRectInset(viewport,-1,-1),bounds)) {
        report[@"reason"]=@"targetAlreadyInViewport";return YES;
    }
    if(bounds.size.width>viewport.size.width+2 || bounds.size.height>viewport.size.height+2) {
        report[@"reason"]=@"targetLargerThanViewport";return NO;
    }
    BOOL vertical=CGRectGetMinY(bounds)<CGRectGetMinY(viewport)-1 || CGRectGetMaxY(bounds)>CGRectGetMaxY(viewport)+1;
    int direction=vertical?(CGRectGetMinY(bounds)<CGRectGetMinY(viewport)?-1:1):
        (CGRectGetMinX(bounds)<CGRectGetMinX(viewport)?-1:1);
    if([state[@"wheelFallback"] boolValue])
        return r4ScrollWheel(button,panel,host,config,panelFrame,container,vertical,direction,deadline,state,report);
    AXUIElementRef actionElement=button;CFStringRef action=NULL;id value=nil;BOOL pageAction=NO;
    if(![state[@"scrollToVisibleAttempted"] boolValue] && r4SupportsAction(button,CFSTR("AXScrollToVisible"))) {
        state[@"scrollToVisibleAttempted"]=@YES;action=CFSTR("AXScrollToVisible");
    } else {
        AXUIElementRef area=(__bridge AXUIElementRef)container[@"element"];
        CFStringRef page=vertical?(direction>0?CFSTR("AXScrollDownByPage"):CFSTR("AXScrollUpByPage")):
            (direction>0?CFSTR("AXScrollRightByPage"):CFSTR("AXScrollLeftByPage"));
        if(![state[@"pageActionFailed"] boolValue] && r4SupportsAction(area,page)) {
            actionElement=area;action=page;pageAction=YES;
        }
        else {
            id bar=r4Attribute(area,vertical?kAXVerticalScrollBarAttribute:kAXHorizontalScrollBarAttribute,NULL);
            if(!r4Element(bar))return r4RequestWheel(state,report,@"scrollbarUnavailable");
            actionElement=(__bridge AXUIElementRef)bar;pid_t pid=0;
            id role=r4Attribute(actionElement,kAXRoleAttribute,NULL),window=r4Attribute(actionElement,kAXWindowAttribute,NULL);
            if(![role isEqual:(__bridge NSString *)kAXScrollBarRole] || !r4Element(window) ||
               !CFEqual((__bridge CFTypeRef)window,panel) || AXUIElementGetPid(actionElement,&pid)!=kAXErrorSuccess ||
               pid!=[host[@"pid"] intValue]){report[@"reason"]=@"scrollbarIdentityUnconfirmed";return NO;}
            Boolean settable=0;AXError settableRead=AXUIElementIsAttributeSettable(actionElement,kAXValueAttribute,&settable);
            report[@"scrollbarValueSettableRead"]=@(settableRead);report[@"scrollbarValueSettable"]=@(settable);
            if(![state[@"scrollbarValueFailed"] boolValue] && settableRead==kAXErrorSuccess && settable) {
                double minimum=0,maximum=0,current=0,next=0;
                AXError minimumRead=kAXErrorFailure,maximumRead=kAXErrorFailure,currentRead=kAXErrorFailure;
                BOOL minOK=r4ScrollNumber(r4Attribute(actionElement,kAXMinValueAttribute,&minimumRead),&minimum);
                BOOL maxOK=r4ScrollNumber(r4Attribute(actionElement,kAXMaxValueAttribute,&maximumRead),&maximum);
                BOOL currentOK=r4ScrollNumber(r4Attribute(actionElement,kAXValueAttribute,&currentRead),&current);
                report[@"scrollbarRange"]=@{@"minimumRead":@(minimumRead),@"maximumRead":@(maximumRead),@"valueRead":@(currentRead),
                    @"minimum":minOK?@(minimum):NSNull.null,@"maximum":maxOK?@(maximum):NSNull.null,@"value":currentOK?@(current):NSNull.null};
                if(minOK && maxOK && currentOK) {
                    BOOL sameBar=r4Element(state[@"bar"]) && CFEqual((__bridge CFTypeRef)state[@"bar"],actionElement) &&
                        [state[@"minimum"] isEqual:@(minimum)] && [state[@"maximum"] isEqual:@(maximum)];
                    double lower=sameBar?[state[@"lower"] doubleValue]:minimum,upper=sameBar?[state[@"upper"] doubleValue]:maximum;
                    if(r4NextScrollValue(minimum,maximum,current,direction,&lower,&upper,&next)) {
                        // Visit an actual end once, then narrow by fresh target geometry.
                        if(!sameBar)next=direction>0?maximum:minimum;
                        state[@"bar"]=bar;state[@"minimum"]=@(minimum);state[@"maximum"]=@(maximum);
                        state[@"lower"]=@(lower);state[@"upper"]=@(upper);value=@(next);
                        report[@"scrollbarBefore"]=@(current);report[@"scrollbarRequested"]=value;
                    } else report[@"scrollbarValueReason"]=@"scrollbarCannotAdvance";
                } else report[@"scrollbarValueReason"]=@"scrollbarRangeUnreadable";
            }
            if(!value) {
                action=direction>0?kAXIncrementAction:kAXDecrementAction;
                NSArray *actions=r4ScrollActions(actionElement,report);
                if(![actions containsObject:(__bridge NSString *)action]) {
                    report[@"scrollbarActionUnavailable"]=@YES;
                    return r4RequestWheel(state,report,report[@"scrollbarValueReason"] ?: @"scrollbarActionUnavailable");
                }
            }
        }
    }
    if(!r4HostMatches(host) || NSProcessInfo.processInfo.systemUptime>=deadline) {
        report[@"reason"]=@"scrollContextExpired";return NO;
    }
    report[@"action"]=value?@"AXValue":(__bridge NSString *)action;
    report[@"actionStartedUptime"]=@(NSProcessInfo.processInfo.systemUptime);
    AXError error=value?AXUIElementSetAttributeValue(actionElement,kAXValueAttribute,(__bridge CFTypeRef)value):
        AXUIElementPerformAction(actionElement,action);
    report[@"axError"]=@(error);report[@"actionReturnedUptime"]=@(NSProcessInfo.processInfo.systemUptime);
    report[@"reason"]=error==kAXErrorSuccess?@"scrollIssuedRequiresRediscovery":@"scrollActionReturnedError";
    if(error!=kAXErrorSuccess && (pageAction || (action && CFEqual(action,CFSTR("AXScrollToVisible"))) || value)) {
        // An advertised AX scroll can fail after moving partially (or not at
        // all). Retain its actual error and never replay it for this target.
        // The caller must rediscover the same card/panel and current viewport
        // before the existing bounded scrollbar path may run.
        if(pageAction)state[@"pageActionFailed"]=@YES;
        if(value)state[@"scrollbarValueFailed"]=@YES;
        report[@"rediscoverForScrollbar"]=@YES;
    } else if(error!=kAXErrorSuccess) {
        return r4RequestWheel(state,report,@"scrollActionReturnedError");
    }
    return error==kAXErrorSuccess;
}
static BOOL r4Save(int descriptor,NSDictionary *report) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:NULL];
    if(!data)return NO;NSUInteger offset=0;
    while(offset<data.length) {
        ssize_t count=write(descriptor,(const char *)data.bytes+offset,data.length-offset);
        if(count<0 && errno==EINTR)continue;if(count<=0)return NO;offset+=(NSUInteger)count;
    }
    return fsync(descriptor)==0;
}
// Physical operator receipts bind the original pair and HID epoch to the
// final AX action, after potentially slow out-of-process element discovery.
#include "r4-feedback-baseline.h"

static BOOL r4OperatorStillCurrent(NSDictionary *config,NSDictionary *host) {
    NSDictionary *scope=config[@"operatorRapid"];
    if(!scope)return YES;
    if(![config[@"productScenario"] isEqual:@"rapidTakeover"]||![scope[@"nonce"] isEqual:config[@"nonce"]]||
       [NSProcessInfo.processInfo.environment[@"GITHUB_ACTIONS"] isEqual:@"true"]||!fixtureConsoleAvailable())return NO;
    NSArray *input=scope[@"input"],*pair=scope[@"pair"];
    const CGEventType types[]={kCGEventLeftMouseDown,kCGEventRightMouseDown,kCGEventOtherMouseDown,kCGEventKeyDown,kCGEventScrollWheel};
    if(input.count!=5||pair.count!=2)return NO;
    int32_t front=frontmostApplication().processIdentifier;
    BOOL allowed=front==[host[@"pid"] intValue]&&r4HostMatches(host);
    for(NSDictionary *f in config[@"fixtures"])if(front==[f[@"pid"] intValue]&&ownerMatches(f))allowed=YES;
    if(!allowed)return NO;
    NPStageDesktop list[512];int n=np_stage_desktops(np_stage_connection(),list,512),currents=0;
    NSMutableSet *matched=[NSMutableSet set];
    for(int i=0;i<n&&n<=512;i++) {
        NPStageDesktop d=list[i];
        if(d.current){currents++;if(d.kind!=0||d.id!=[scope[@"home"] unsignedLongLongValue])return NO;}
        if(d.kind||![[[NSUUID alloc] initWithUUIDBytes:d.display] isEqual:[[NSUUID alloc] initWithUUIDString:scope[@"display"]]])continue;
        for(NSDictionary *original in pair)if(d.id==[original[@"id"] unsignedLongLongValue]&&
            [[[NSUUID alloc] initWithUUIDBytes:d.uuid] isEqual:[[NSUUID alloc] initWithUUIDString:original[@"uuid"]]])[matched addObject:@(d.id)];
    }
    if(currents!=1||matched.count!=2||![matched containsObject:scope[@"home"]])return NO;
    for(int i=0;i<5;i++)if(![input[i] isEqual:@(CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState,types[i]))])return NO;
    return YES;
}

// Read only the three original fixture surfaces. The optional rapid gate observes
// a real window change, not a product job, worker phase, or button highlight.
static NSArray *r4RapidWindows(NSDictionary *config, NPStageDesktop *originalHome, BOOL initial) {
    NSArray *fixtures=config[@"fixtures"];
    if(![fixtures isKindOfClass:NSArray.class] || fixtures.count!=2)return nil;
    int c=np_stage_connection();if(c<=0)return nil;
    NSMutableArray *rows=[NSMutableArray array];NSMutableSet *numbers=[NSMutableSet set];
    uint64_t homeID=initial?0:originalHome->id;
    for(NSDictionary *fixture in fixtures) {
        if(![fixture isKindOfClass:NSDictionary.class] || !ownerMatches(fixture) ||
           ![fixture[@"windows"] isKindOfClass:NSArray.class])return nil;
        for(NSDictionary *window in fixture[@"windows"]) {
            uint64_t number=0;NPStageWindow cg={0};uint64_t spaces[128],members[8192];
            if(![window isKindOfClass:NSDictionary.class] || !r4Integer(window[@"number"],&number) ||
               !number || number>UINT32_MAX || [numbers containsObject:@(number)] || rows.count>=3 ||
               np_stage_window((uint32_t)number,&cg)!=1 || cg.pid!=[fixture[@"pid"] intValue] ||
               cg.birth!=[fixture[@"birth"] unsignedLongLongValue] || cg.layer_zero!=1 || cg.onboard>1 ||
               np_stage_membership(c,(uint32_t)number,spaces,128)!=1 || !spaces[0])return nil;
            for(int i=0;i<4;i++)if(!isfinite(cg.rect[i]) || (i>=2&&cg.rect[i]<=0))return nil;
            if(!homeID)homeID=spaces[0];
            if(initial && (spaces[0]!=homeID || cg.onboard!=1))return nil;
            int count=np_stage_occupants(c,spaces[0],members,8192),found=0;
            if(count<=0||count>8192)return nil;
            for(int i=0;i<count;i++)if(members[i]==number)found++;
            if(found!=1)return nil;
            if(spaces[0]!=homeID) {
                count=np_stage_occupants(c,homeID,members,8192);
                if(count<0||count>8192)return nil;
                for(int i=0;i<count;i++)if(members[i]==number)return nil;
            }
            if(!ownerMatches(fixture))return nil;
            [numbers addObject:@(number)];
            [rows addObject:@{@"pid":@(cg.pid),@"birth":@(cg.birth),@"number":@(number),@"home":@(homeID),
                @"space":@(spaces[0]),@"spaceContainsWindow":@YES,@"homeContainsWindow":[NSNumber numberWithBool:(spaces[0]==homeID)],
                @"onScreen":[NSNumber numberWithBool:(cg.onboard==1)],@"frame":@[@(cg.rect[0]),@(cg.rect[1]),@(cg.rect[2]),@(cg.rect[3])]}];
        }
    }
    if(rows.count!=3)return nil;
    NPStageDesktop desktops[64],matched={0};int count=np_stage_desktops(c,desktops,64),found=0;
    if(count<=0||count>64)return nil;
    for(int i=0;i<count;i++)if(desktops[i].id==homeID && desktops[i].current && desktops[i].kind==0){matched=desktops[i];found++;}
    if(found!=1)return nil;
    if(initial)*originalHome=matched;
    else if(matched.id!=originalHome->id || memcmp(matched.uuid,originalHome->uuid,16) ||
            memcmp(matched.display,originalHome->display,16))return nil;
    return rows;
}
static BOOL r4WaitForFirstWindowChange(NSDictionary *config,NSDictionary *host,NSString *path,NSData *bytes,
                                      NPStageDesktop home,NSArray *before,NSArray *input,double until,NSMutableDictionary *report) {
    NSMutableDictionary *proof=[@{@"status":@"NOT_PROVEN",@"before":before,@"deadlineUptime":@(until),
        @"originalInput":input,@"waitedForProductSettlement":@NO} mutableCopy];
    report[@"firstWindowChange"]=proof;
    do {
        if(!r4HostMatches(host) || ![input isEqual:r4ScrollInput()] ||
           ![[NSData dataWithContentsOfFile:path] isEqual:bytes] || !r4OperatorStillCurrent(config,host)) {
            proof[@"reason"]=@"originalHostInputOrConfigurationChanged";return NO;
        }
        NSArray *after=r4RapidWindows(config,&home,NO);
        if(!after){proof[@"reason"]=@"originalFixtureOrHomeReadUnconfirmed";return NO;}
        NSMutableArray *changed=[NSMutableArray array];
        for(NSUInteger i=0;i<before.count;i++) {
            NSDictionary *a=before[i],*b=after[i];
            BOOL moved=![a[@"space"] isEqual:b[@"space"]] && [b[@"onScreen"] isEqual:@NO];
            BOOL resized=[a[@"space"] isEqual:b[@"space"]] && [b[@"onScreen"] isEqual:@YES] &&
                         ![a[@"frame"] isEqual:b[@"frame"]];
            if(moved||resized)[changed addObject:b[@"number"]];
        }
        if(![input isEqual:r4ScrollInput()] || !r4HostMatches(host)) {
            proof[@"reason"]=@"originalHostOrInputChangedDuringRead";return NO;
        }
        if(changed.count && NSProcessInfo.processInfo.systemUptime<until) {
            proof[@"status"]=@"OBSERVED";proof[@"after"]=after;proof[@"changedWindows"]=changed;
            proof[@"observedUptime"]=@(NSProcessInfo.processInfo.systemUptime);return YES;
        }
        pump(.01);
    } while(NSProcessInfo.processInfo.systemUptime<until);
    proof[@"reason"]=@"firstWindowChangeNotObservedWithinOriginalBudget";return NO;
}

// The frozen split diagnostic runs the original Host. A later AX selection is
// permitted only after the original pair action and a visible source on its home.
static BOOL r4ReturnedFromSplit(NSString *output, NSDictionary *config, NSMutableDictionary *report) {
    NSString *requestPath=[output stringByAppendingPathComponent:@"split-tile-request.json"];
    if(![NSFileManager.defaultManager fileExistsAtPath:requestPath])return YES;
    NSDictionary *request=r4ReadFile(requestPath,NULL);
    NSDictionary *tile=r4ReadFile([output stringByAppendingPathComponent:@"split-tile-receipt.json"],NULL);
    NSDictionary *pair=r4ReadFile([output stringByAppendingPathComponent:@"split-pair-receipt.json"],NULL);
    BOOL paired=([pair[@"issued"] isEqual:@YES]&&(!pair[@"axError"]||[pair[@"axError"] isEqual:@0]))||
                [pair[@"alreadyTogether"] isEqual:@YES];
    NSArray *fixtures=config[@"fixtures"];if(![fixtures isKindOfClass:NSArray.class])return NO;
    NSDictionary *fixture=fixtures.firstObject;if(![fixture isKindOfClass:NSDictionary.class])return NO;
    NSArray *windows=fixture[@"windows"];if(![windows isKindOfClass:NSArray.class]||windows.count!=2)return NO;
    NSDictionary *document=windows.firstObject;if(![document isKindOfClass:NSDictionary.class])return NO;
    NSArray *numbers=request[@"numbers"],*frame=tile[@"originalSourceCGFrame"];
    if(!paired||![tile[@"issued"] isEqual:@YES]||![tile[@"axError"] isEqual:@0]||
       ![request[@"nonce"] isEqual:config[@"nonce"]]||![request[@"fixturePID"] isEqual:fixture[@"pid"]]||
       ![request[@"fixtureBirth"] isEqual:fixture[@"birth"]]||![request[@"fixtureExecutable"] isEqual:fixture[@"executable"]]||
       ![numbers isKindOfClass:NSArray.class]||numbers.count!=2||
       ![numbers.firstObject isEqual:document[@"number"]]||
       ![frame isKindOfClass:NSArray.class]||frame.count!=4)return NO;
    for(id coordinate in frame)if(![coordinate isKindOfClass:NSNumber.class]||!isfinite([coordinate doubleValue]))return NO;
    uint64_t targetHome=0;if(!r4Integer(request[@"home"],&targetHome)||targetHome==0)return NO;
    connection=np_stage_connection();
    NPStageDesktop catalog[512];int n=np_stage_desktops(connection,catalog,512),current=0;
    if(n<=0||n>512)return NO;
    for(int i=0;i<n;i++)if(catalog[i].current){if(catalog[i].kind!=0||catalog[i].id!=targetHome)return NO;current++;}
    if(current!=1)return NO;
    NSMutableDictionary *target=[fixture mutableCopy];target[@"number"]=numbers.firstObject;target[@"frame"]=frame;
    NSDictionary *observed=observe(target,targetHome,YES);report[@"splitSourceCheck"]=observed;
    return [observed[@"verified"] isEqual:@YES];
}

// AX exports a control's full frame even when its scroll ancestors clip it.
// Probe the actually visible interior, then require the original retained
// control in the system hit's ancestry; never press or scroll an invisible one.
static NSDictionary *r4SidebarHit(CGRect bounds, AXUIElementRef control, AXUIElementRef panel,
                                  NSDictionary *host, CGRect panelFrame, NSDictionary *buttons,
                                  NSSet *allowed, double deadline) {
    NSMutableDictionary *sample=[@{@"requestedFrame":r4Frame(bounds),@"matched":@NO} mutableCopy];
    NSDictionary *container=r4ScrollContainer(control,panel,host,panelFrame,deadline);
    if(!container){sample[@"reason"]=@"scrollViewportUnconfirmed";return sample;}
    CGRect viewport=[container[@"viewport"] rectValue],visible=CGRectIntersection(bounds,viewport);
    sample[@"scrollViewport"]=r4Frame(viewport);
    sample[@"visibleFrame"]=CGRectIsNull(visible)?NSNull.null:r4Frame(visible);
    // Keep the center at least one point inside both axes, not on a clipped edge.
    if(CGRectIsNull(visible) || CGRectIsEmpty(visible) || visible.size.width<2 || visible.size.height<2) {
        sample[@"status"]=@"NOT_VISIBLE";sample[@"reason"]=@"controlHasNoVisibleInterior";return sample;
    }
    CGPoint point=CGPointMake(CGRectGetMidX(visible),CGRectGetMidY(visible));
    AXUIElementRef system=AXUIElementCreateSystemWide(),hit=NULL;
    AXUIElementSetMessagingTimeout(system,.25f);
    AXError status=AXUIElementCopyElementAtPosition(system,point.x,point.y,&hit);
    CFRelease(system);
    sample[@"point"]=@[@(point.x),@(point.y)];sample[@"hitRead"]=@(status);
    id cursor=CFBridgingRelease(hit);
    if(status!=kAXErrorSuccess || !r4Element(cursor))return sample;
    AXUIElementRef element=(__bridge AXUIElementRef)cursor;
    AXUIElementSetMessagingTimeout(element,.25f);
    pid_t owner=0;
    AXError ownerRead=AXUIElementGetPid(element,&owner);
    sample[@"ownerRead"]=@(ownerRead);sample[@"ownerPID"]=@(owner);
    pid_t pid=[host[@"pid"] intValue];
    if(ownerRead!=kAXErrorSuccess || owner!=pid)return sample;
    id window=r4Attribute(element,kAXWindowAttribute,NULL);
    BOOL mapped=r4Element(window) && CFEqual((__bridge CFTypeRef)window,panel);
    sample[@"sameRetainedPanel"]=@(mapped);
    if(!mapped)return sample;
    for(unsigned depth=0;depth<12 && r4Element(cursor) && NSProcessInfo.processInfo.systemUptime<deadline;depth++) {
        element=(__bridge AXUIElementRef)cursor;
        if(CFEqual(element,panel) || AXUIElementGetPid(element,&owner)!=kAXErrorSuccess || owner!=pid)break;
        for(NSString *identifier in buttons) {
            if(!CFEqual(element,(__bridge AXUIElementRef)buttons[identifier]))continue;
            sample[@"identifier"]=identifier;sample[@"depth"]=@(depth);
            sample[@"matched"]=@([allowed containsObject:identifier]);return sample;
        }
        cursor=r4Attribute(element,kAXParentAttribute,NULL);
    }
    return sample;
}

static BOOL r4ObserveSidebar(AXUIElementRef panel,NSDictionary *host,NSSet *identifiers,
                             NSDictionary *scope,CGRect panelFrame,double deadline,NSMutableDictionary *report) {
    NSString *visible=scope[@"visible"],*held=scope[@"held"],*member=scope[@"selected"],*parked=scope[@"heldMember"];
    for(NSString *field in @[@"visible",@"held",@"selected",@"heldMember"])
        if(![scope[field] isKindOfClass:NSString.class])return NO;
    if(![identifiers containsObject:visible] || ![identifiers containsObject:held] ||
       ![identifiers containsObject:member] || ![identifiers containsObject:parked] ||
       ![visible hasPrefix:@"stage-group-select:"] || ![held hasPrefix:@"native-held-group:"] ||
       ![member hasPrefix:@"native-space-window:"] || ![parked hasPrefix:@"held-window:"])return NO;
    report[@"scope"]=scope;report[@"panelFrame"]=r4Frame(panelFrame);
    report[@"observationStartUptime"]=@(NSProcessInfo.processInfo.systemUptime);
    NSMutableDictionary *tree=[NSMutableDictionary dictionary],*elements=[NSMutableDictionary dictionary];
    NSMutableDictionary *frames=[NSMutableDictionary dictionary],*parents=[NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *,NSValue *> *rectangles=[NSMutableDictionary dictionary];
    NSArray *buttons=r4Buttons(panel,host,identifiers,panelFrame,deadline,tree,nil);
    report[@"tree"]=tree; report[@"controlFrames"]=frames; report[@"visibleMemberCards"]=parents;
    if(!buttons)return NO;
    NSArray *nodes=tree[@"nodes"];
    BOOL completeControls=nodes.count==[tree[@"visited"] unsignedIntegerValue];
    NSMutableSet *seen=[NSMutableSet set];
    for(NSDictionary *node in nodes) {
        NSString *key=node[@"identifier"];
        if(!r4Identifier(key,NO))continue;
        if(![identifiers containsObject:key] || [seen containsObject:key])completeControls=NO;
        [seen addObject:key];
    }
    report[@"completeEnrolledControlCensus"]=@(completeControls);
    pid_t pid=[host[@"pid"] intValue];
    for(NSDictionary *button in buttons) {
        NSString *identifier=button[@"identifier"];AXUIElementRef element=(__bridge AXUIElementRef)button[@"element"];
        CGRect bounds=CGRectNull;
        if(elements[identifier] || !r4Rect(element,&bounds,NULL) || !CGRectContainsRect(panelFrame,bounds))return NO;
        elements[identifier]=button[@"element"];frames[identifier]=r4Frame(bounds);
        rectangles[identifier]=[NSValue valueWithRect:bounds];
        if([identifier hasPrefix:@"native-space-window:"]) {
            NSDictionary *card=r4MemberCard(element,panel,pid,panelFrame,deadline);
            if(card)parents[identifier]=card;
        }
    }
    // A held member tile is exported only when it has historical pixels. Its
    // original group's background remains a real AX control in either case.
    NSMutableSet *required=[identifiers mutableCopy];[required removeObject:parked];
    if(![required isSubsetOfSet:[NSSet setWithArray:elements.allKeys]])return NO;
    CGRect visibleBounds=rectangles[visible].rectValue,heldBounds=rectangles[held].rectValue,memberBounds=rectangles[member].rectValue;
    report[@"visibleControlFrame"]=r4Frame(visibleBounds);
    report[@"heldControlFrame"]=r4Frame(heldBounds);
    BOOL disjoint=!CGRectIntersectsRect(visibleBounds,heldBounds);
    report[@"groupControlFramesDisjoint"]=@(disjoint);
    NSDictionary *visibleHit=r4SidebarHit(memberBounds,(__bridge AXUIElementRef)elements[member],panel,host,panelFrame,
                                         elements,[NSSet setWithObject:member],deadline);
    NSDictionary *heldHit=r4SidebarHit(heldBounds,(__bridge AXUIElementRef)elements[held],panel,host,panelFrame,
                                      elements,[NSSet setWithObjects:held,parked,nil],deadline);
    report[@"visibleHit"]=visibleHit;report[@"heldHit"]=heldHit;
    if([visibleHit[@"status"] isEqual:@"NOT_VISIBLE"] || [heldHit[@"status"] isEqual:@"NOT_VISIBLE"])
        report[@"reason"]=@"sidebarControlNotVisible";
    NSString *parent=[@"native-window-group:" stringByAppendingString:[visible substringFromIndex:@"stage-group-select:".length]];
    BOOL oneCard=parents.count==2;
    for(NSDictionary *card in parents.allValues)oneCard=oneCard && [card[@"identifier"] isEqual:parent] &&
        [card[@"frame"] isEqual:parents[member][@"frame"]];
    report[@"bothMembersOnOriginalVisibleCard"]=@(oneCard);
    if(oneCard) {
        NSArray *f=parents[member][@"frame"];
        CGRect outer=CGRectMake([f[0] doubleValue],[f[1] doubleValue],[f[2] doubleValue],[f[3] doubleValue]);
        report[@"visibleCardAndHeldControlDisjoint"]=@(!CGRectIntersectsRect(outer,heldBounds));
        NSSet *pair=[NSSet setWithArray:parents.allKeys];
        for(NSString *other in pair) {
            if([other isEqual:member])continue;
            CGRect intersection=CGRectIntersection(memberBounds,rectangles[other].rectValue);
            if(!CGRectIsEmpty(intersection)) {
                report[@"memberIntersection"]=r4Frame(intersection);
                report[@"memberIntersectionHit"]=r4SidebarHit(intersection,(__bridge AXUIElementRef)elements[member],
                                                              panel,host,panelFrame,elements,pair,deadline);
            }
        }
    }
    NSMutableDictionary *closing=[NSMutableDictionary dictionary];
    BOOL stationary=YES;
    for(NSString *identifier in elements) {
        AXUIElementRef element=(__bridge AXUIElementRef)elements[identifier];CGRect final=CGRectNull;
        id window=r4Attribute(element,kAXWindowAttribute,NULL);
        if(!r4Element(window) || !CFEqual((__bridge CFTypeRef)window,panel) || !r4Rect(element,&final,NULL)) {
            stationary=NO;continue;
        }
        closing[identifier]=r4Frame(final);
        if(!CGRectEqualToRect(rectangles[identifier].rectValue,final))stationary=NO;
    }
    report[@"closingControlFrames"]=closing;report[@"controlsStationaryThroughHits"]=@(stationary);
    CGRect finalPanel=CGRectNull;
    BOOL samePanel=r4CGPanel(host,&finalPanel)&&CGRectEqualToRect(finalPanel,panelFrame);
    report[@"samePanelAfterHits"]=@(samePanel);
    return stationary && completeControls && disjoint && oneCard && [report[@"visibleCardAndHeldControlDisjoint"] boolValue] &&
        CGRectContainsRect(visibleBounds,memberBounds) &&
        [visibleHit[@"matched"] boolValue] && [heldHit[@"matched"] boolValue] &&
        samePanel && NSProcessInfo.processInfo.systemUptime<deadline;
}

static int runR4Control(NSString *requestPath,NSString *originalConfiguration,BOOL observeOnly) {
    @autoreleasepool {
        NSDictionary *request=r4ReadFile(requestPath,NULL),*host=request[@"host"];
        NSString *nonce=request[@"nonce"],*configuration=request[@"configuration"],*resultPath=request[@"result"];
        NSMutableDictionary *report=[@{@"schema":@1,@"status":@"BLOCKED",@"issued":@NO,@"axError":@(kAXErrorFailure),
            @"reason":@"requestInvalid",@"nonce":[nonce isKindOfClass:NSString.class]?nonce:@"",
            @"physicalPointerGesture":@NO,@"directEngineInvocation":@NO,@"qualificationGranted":@NO} mutableCopy];
        uint64_t schema=0;int result=2,descriptor=-1;
        AXUIElementRef application=NULL,panel=NULL;
        do {
            if(!r4Integer(request[@"schema"],&schema) || schema!=1 || ![host isKindOfClass:NSDictionary.class] ||
               ![nonce isKindOfClass:NSString.class] || ![[NSUUID alloc] initWithUUIDString:nonce] ||
               ![configuration isKindOfClass:NSString.class] || ![resultPath isKindOfClass:NSString.class])break;
            // The verified direct parent supplies its actual launch configuration
            // independently of the mutable request. Restart retains a different
            // filename in the same phase; neither request may choose another file.
            R4FileIdentity configIdentity={0};
            BOOL originalConfig=r4ReadFileIdentity(originalConfiguration.fileSystemRepresentation,&configIdentity);
            NSData *configBytes=nil;NSDictionary *config=r4ReadFile(configuration,&configBytes);
            NSString *output=r4Canonical(config[@"output"]),*requestReal=r4Canonical(requestPath),*configReal=r4Canonical(configuration);
            NSString *hostApp=r4Canonical(host[@"executable"]).stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
            BOOL signedHost=hostApp && [[NSBundle bundleWithPath:hostApp].bundleIdentifier isEqual:@"com.holdsnow.nearpane.alpha"];
            struct stat folder={0};
            if(!output || stat(output.fileSystemRepresentation,&folder)!=0 || !S_ISDIR(folder.st_mode) || folder.st_uid!=getuid() ||
               !r4Integer(config[@"schema"],&schema) || schema!=1 || ![config[@"nonce"] isEqual:nonce] ||
               !originalConfig || !r4FileIdentityMatches(configuration.fileSystemRepresentation,originalConfiguration.fileSystemRepresentation,
                                                        configIdentity.device,configIdentity.inode) ||
               ![configReal.stringByDeletingLastPathComponent isEqual:output] ||
               (signedHost &&
                ![configReal isEqual:[output stringByAppendingPathComponent:@"config.json"]]) ||
               ![requestReal.stringByDeletingLastPathComponent isEqual:output] ||
               ![r4Canonical(resultPath.stringByDeletingLastPathComponent) isEqual:output] ||
               ![resultPath.lastPathComponent hasSuffix:@".json"] || [resultPath.lastPathComponent isEqual:@"config.json"] ||
               [resultPath.lastPathComponent isEqual:configReal.lastPathComponent] ||
               [resultPath.lastPathComponent isEqual:requestReal.lastPathComponent]){report[@"reason"]=@"configurationScopeMismatch";break;}
            NSString *destination=[output stringByAppendingPathComponent:resultPath.lastPathComponent];
            descriptor=open(destination.fileSystemRepresentation,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0600);
            if(descriptor<0){report[@"reason"]=@"resultMustBeNew";break;}
            id values=request[@"identifiers"];
            if(![values isKindOfClass:NSArray.class] || ![values count] || [values count]>8)break;
            // The full engineering Host also observes one live task action while
            // R4 owns windows. A signed cohort retains its original R4-only scope.
            BOOL companionControls=!signedHost && [config[@"productScenario"] isEqual:@"full"] &&
                (!config[@"purpose"] || [config[@"purpose"] isEqual:@"product"]);
            NSMutableSet<NSString *> *identifiers=[NSMutableSet set];BOOL valid=YES;
            for(id value in values){if(!r4Identifier(value,companionControls) || [identifiers containsObject:value]){valid=NO;break;}[identifiers addObject:value];}
            if(!valid || observeOnly!=[request[@"sidebarObservation"] isKindOfClass:NSDictionary.class] ||
               (!observeOnly && request[@"sidebarObservation"]))break;
            if(!r4HostSignature(host,output,nonce)){report[@"reason"]=@"directAcceptanceParentUnconfirmed";break;}
            if(!AXIsProcessTrusted()){report[@"reason"]=@"controllerAccessibilityUnavailable";break;}
            if([NSProcessInfo.processInfo.environment[@"NEARPANE_SPLIT_BOUNDARY_DIAGNOSTIC"] isEqual:@"1"] &&
               !r4ReturnedFromSplit(output,config,report)){
                report[@"reason"]=@"unconfirmedNativeSplitReturnBeforeNextSelection";break;
            }
            R4WindowNumber reader=(R4WindowNumber)dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow");
            if(!reader){report[@"reason"]=@"windowNumberReaderUnavailable";break;}
            application=AXUIElementCreateApplication([host[@"pid"] intValue]);AXUIElementSetMessagingTimeout(application,.25f);
            double deadline=NSProcessInfo.processInfo.systemUptime+6;
            if(observeOnly) {
                report[@"reason"]=@"sidebarGeometryOrHitUnconfirmed";report[@"host"]=host;
                AXError error=kAXErrorFailure;
                panel=r4CopyPanel(application,host,reader,&error);
                report[@"windowListRead"]=@(error);
                CGRect frame=CGRectNull,axFrame=CGRectNull;
                if(panel && r4CGPanel(host,&frame) && r4Rect(panel,&axFrame,&error) && r4SameFrame(axFrame,frame) &&
                   r4ObserveSidebar(panel,host,identifiers,request[@"sidebarObservation"],frame,deadline,report)) {
                    report[@"status"]=@"OBSERVED";report[@"reason"]=@"originalGroupControlsAndMemberHits";result=0;
                }
                break;
            }
            id hostDeadline=request[@"buttonDeadlineUptime"];
            if(hostDeadline){
                if(CFGetTypeID((__bridge CFTypeRef)hostDeadline)!=CFNumberGetTypeID()||!isfinite([hostDeadline doubleValue])){
                    report[@"reason"]=@"invalidReturnControlDeadline";break;
                }
                deadline=MIN(deadline,[hostDeadline doubleValue]);
                report[@"buttonDeadlineUptime"]=@(deadline);
                if(NSProcessInfo.processInfo.systemUptime>=deadline){report[@"reason"]=@"returnControlDeadlineExpired";break;}
            }
            NSDictionary *selected=nil;NSString *selectedIdentifier=nil;CGRect frame=CGRectNull;
            NSMutableDictionary *scrollState=[@{@"originalInput":r4ScrollInput()} mutableCopy];
            NSMutableArray *scrolls=[NSMutableArray array];
            NSString *framePath=[output stringByAppendingPathComponent:@"feedback-frames.jsonl"];
            BOOL armFrames=[config[@"productScenario"] isEqual:@"mixedSelection"] &&
                [NSFileManager.defaultManager fileExistsAtPath:framePath];
            for (NSString *idString in identifiers)
                if (![idString hasPrefix:@"native-held-group:"] && ![idString hasPrefix:@"stage-group-select:"]) armFrames=NO;
            report[@"discoveryBudgetMS"]=@6000;report[@"attributeTimeoutMS"]=@250;report[@"prePressRediscoveries"]=@0;
            do {
                if(!r4HostMatches(host)){report[@"reason"]=@"parentChanged";break;}
                if(panel){CFRelease(panel);panel=NULL;}
                AXError error=kAXErrorFailure;panel=r4CopyPanel(application,host,reader,&error);report[@"windowListRead"]=@(error);
                if(panel && r4CGPanel(host,&frame)) {
                    CGRect axFrame=CGRectNull;AXUIElementSetMessagingTimeout(panel,.25f);
                    if(r4Rect(panel,&axFrame,&error) && r4SameFrame(axFrame,frame)) {
                        report[@"panelFrame"]=r4Frame(frame);
                        NSMutableDictionary *tree=[NSMutableDictionary dictionary];
                        NSSet<NSString *> *expected=selectedIdentifier?[NSSet setWithObject:selectedIdentifier]:identifiers;
                        NSMutableArray *offscreen=[NSMutableArray array];
                        NSArray *buttons=r4Buttons(panel,host,expected,frame,deadline,tree,offscreen);report[@"tree"]=tree;
                        if(buttons)buttons=[buttons arrayByAddingObjectsFromArray:offscreen];
                        NSMutableArray *groups=[NSMutableArray array];
                        for(NSDictionary *button in buttons) {
                            NSString *key=button[@"identifier"];
                            if([key hasPrefix:@"stage-group-select:"])[groups addObject:button];
                        }
                        if(groups.count==1)selected=groups.firstObject;
                        else if(groups.count==0 && buttons.count==1)selected=buttons.firstObject;
                        if(selected && !selectedIdentifier) {
                            // Pin the first completely discovered semantic target;
                            // another allowed presentation is not a retry target.
                            selectedIdentifier=[selected[@"identifier"] copy];
                            report[@"selectedIdentifier"]=selectedIdentifier;
                        }
                        report[@"reason"]=buttons?@"buttonMissingOrAmbiguous":@"accessibilityTreeIncomplete";
                    } else {report[@"reason"]=@"panelAXGeometryUnconfirmed";report[@"panelFrameRead"]=@(error);}
                } else report[@"reason"]=@"panelIdentityOrVisibilityUnconfirmed";
                if(selected && (scrolls.count || [selectedIdentifier hasPrefix:@"task-board-toggle-"]) && ![selected[@"offscreen"] boolValue]) {
                    NSDictionary *container=r4ScrollContainer((__bridge AXUIElementRef)selected[@"element"],panel,host,frame,deadline);
                    CGRect bounds=CGRectNull;
                    if(!container || !r4Rect((__bridge AXUIElementRef)selected[@"element"],&bounds,NULL)) {
                        report[@"reason"]=@"scrolledViewportUnconfirmed";selected=nil;break;
                    }
                    if(!CGRectContainsRect(CGRectInset([container[@"viewport"] rectValue],-1,-1),bounds)) {
                        NSMutableDictionary *clipped=[selected mutableCopy];clipped[@"offscreen"]=@YES;selected=clipped;
                    }
                }
                if(selected && [selected[@"offscreen"] boolValue]) {
                    report[@"scrollPreparation"]=scrolls;
                    if(scrolls.count>=16){report[@"reason"]=@"scrollDiscoveryBudgetExhausted";selected=nil;break;}
                    NSData *freshBytes=nil;r4ReadFile(configuration,&freshBytes);CGRect currentPanel=CGRectNull;
                    if(![configBytes isEqual:freshBytes] ||
                       !r4FileIdentityMatches(configuration.fileSystemRepresentation,originalConfiguration.fileSystemRepresentation,
                                              configIdentity.device,configIdentity.inode) || !r4HostSignature(host,output,nonce) ||
                       !r4CGPanel(host,&currentPanel) || !r4SameFrame(frame,currentPanel) ||
                       !r4MapsToPanel(panel,host,reader,nil) || !r4OperatorStillCurrent(config,host) || !r4ScrollInputUnchanged(scrollState)) {
                        report[@"reason"]=@"scrollContextChanged";selected=nil;break;
                    }
                    NSMutableDictionary *step=[@{@"identifier":selectedIdentifier} mutableCopy];[scrolls addObject:step];
                    BOOL scrolled=r4ScrollButton(selected,panel,host,currentPanel,config,deadline,scrollState,step);
                    selected=nil;
                    // SwiftUI can discard the discovered card before its scroll
                    // preparation read. No AXPress has been sent. Reacquire the
                    // same pinned identifier through the complete loop below;
                    // keep its original parent, input checks and deadline.
                    BOOL rediscoverControl=[report[@"issued"] isEqual:@NO] &&
                        [step[@"reason"] isEqual:@"scrollTargetChanged"] &&
                        [step[@"target"][@"batchRead"] isEqual:@(kAXErrorInvalidUIElement)];
                    if(rediscoverControl) {
                        step[@"rediscoverForControl"]=@YES;
                        report[@"prePressRediscoveries"]=@([report[@"prePressRediscoveries"] unsignedIntegerValue]+1);
                    }
                    if(!scrolled && ![step[@"rediscoverForScrollbar"] isEqual:@YES] &&
                       ![step[@"rediscoverForWheel"] isEqual:@YES] && !rediscoverControl) {
                        report[@"reason"]=step[@"reason"] ?: @"scrollUnconfirmed";break;
                    }
                    // Re-enumerate the exact pinned semantic target. No retained
                    // offscreen element can reach the single press below.
                    pump(.06);continue;
                }
                if (selected && armFrames) {
                    // Keep the ordinary discovery deadline. Read the actual original control and reacquire it
                    // through all normal AX/CG/owner checks after the independent pre-input observation.
                    armFrames=NO;
                    CGRect card=CGRectNull; AXError frameError=kAXErrorFailure;
                    double began=NSProcessInfo.processInfo.systemUptime,limit=MIN(began+2.5,deadline-.75);
                    NSDictionary *match=nil;
                    if (r4Rect((__bridge AXUIElementRef)selected[@"element"],&card,&frameError)) {
                        do {
                            match=r4CleanBaseline(r4RecentRawFrames(framePath),host,nonce,frame,card,NSProcessInfo.processInfo.systemUptime);
                            if (match || !r4HostMatches(host)) break;
                            pump(.04);
                        } while (NSProcessInfo.processInfo.systemUptime<limit);
                    }
                    report[@"feedbackPreparation"]=@{@"beganUptime":@(began),@"endedUptime":@(NSProcessInfo.processInfo.systemUptime),
                        @"cleanBaseline":match ?: (id)NSNull.null,@"panel":r4Frame(frame),
                        @"card":CGRectIsNull(card)?(id)NSNull.null:r4Frame(card)};
                    selected=nil;
                    continue;
                }
                if(selected) {
                    NSData *freshBytes=nil;r4ReadFile(configuration,&freshBytes);
                    NSMutableDictionary *last=[NSMutableDictionary dictionary];CGRect freshFrame=CGRectNull;
                    NSMutableDictionary *context=[@{@"configurationBytes":@"NOT_RUN",@"parentSignatureAndIdentity":@"NOT_RUN",
                        @"onScreenCGPanel":@"NOT_RUN",@"retainedAXPanelIdentity":@"NOT_RUN",@"panelFrameChanged":@"NOT_RUN"} mutableCopy];
                    report[@"prePressContext"]=context;
                    [report removeObjectForKey:@"prePressContextFailure"];
                    NSMutableDictionary *panelIdentity=[NSMutableDictionary dictionary];
                    report[@"prePressPanelIdentity"]=panelIdentity;
                    NSString *contextFailure=nil;
                    if(!r4ContextCheck(context,@"configurationBytes",[configBytes isEqual:freshBytes] &&
                        r4FileIdentityMatches(configuration.fileSystemRepresentation,originalConfiguration.fileSystemRepresentation,
                                              configIdentity.device,configIdentity.inode)))contextFailure=@"configurationBytesChangedOrUnreadable";
                    else if(!r4ContextCheck(context,@"parentSignatureAndIdentity",r4HostSignature(host,output,nonce)))contextFailure=@"parentSignatureOrIdentityUnconfirmed";
                    else if(!r4ContextCheck(context,@"onScreenCGPanel",r4CGPanel(host,&freshFrame)))contextFailure=@"onScreenCGPanelUnconfirmed";
                    else {
                        BOOL mapped=r4MapsToPanel(panel,host,reader,panelIdentity),retried=NO;
                        // Complete discovery already established this unique control.
                        // A busy original panel is not a changed tree. Retain both
                        // AX objects and repeat only its unreadable number, before
                        // the ordinary final mutable-button and input checks.
                        while(!mapped && [report[@"issued"] isEqual:@NO] &&
                              [panelIdentity[@"ownerMatches"] isEqual:@YES] &&
                              [panelIdentity[@"canonicalNumberRead"] isEqual:@(kAXErrorCannotComplete)] &&
                              NSProcessInfo.processInfo.systemUptime<deadline) {
                            NSMutableArray *failures=report[@"prePressIncompleteReads"];
                            if(!failures){failures=[NSMutableArray array];report[@"prePressIncompleteReads"]=failures;}
                            if(failures.count<8)[failures addObject:@{@"uptime":@(NSProcessInfo.processInfo.systemUptime),
                                @"panelIdentity":[panelIdentity copy],@"sameOriginalPanelAndControl":@YES}];
                            report[@"prePressPanelReadRetries"]=@([report[@"prePressPanelReadRetries"] unsignedIntegerValue]+1);
                            retried=YES;mapped=r4MapsToPanel(panel,host,reader,panelIdentity);
                        }
                        if(!r4ContextCheck(context,@"retainedAXPanelIdentity",mapped))contextFailure=@"retainedAXPanelIdentityUnconfirmed";
                        else if(retried && !r4ContextCheck(context,@"onScreenCGPanel",r4CGPanel(host,&freshFrame)))contextFailure=@"onScreenCGPanelUnconfirmed";
                    }
                    if(!CGRectIsNull(freshFrame)) {
                        report[@"prePressPanelFrame"]=r4Frame(freshFrame);
                        // Semantic AXPress uses the same object, not an old point.
                        // The button's latest bounds must still fit the fresh panel.
                        context[@"panelFrameChanged"]=@(!r4SameFrame(frame,freshFrame));
                    }
                    if(contextFailure) {
                        report[@"prePressContextFailure"]=contextFailure;
                        report[@"reason"]=@"prePressContextChanged";selected=nil;
                        int numberError=[panelIdentity[@"canonicalNumberRead"] intValue];
                        BOOL incomplete=[contextFailure isEqual:@"retainedAXPanelIdentityUnconfirmed"] &&
                            [panelIdentity[@"ownerMatches"] isEqual:@YES] &&
                            (numberError==kAXErrorCannotComplete || numberError==kAXErrorInvalidUIElement);
                        if(!incomplete || NSProcessInfo.processInfo.systemUptime>=deadline)break;
                        // No action was issued. Repeat complete discovery only for
                        // an explicitly incomplete read, within the same deadline.
                        // A positively different panel number remains a rejection.
                        report[@"prePressRediscoveries"]=@([report[@"prePressRediscoveries"] unsignedIntegerValue]+1);
                        NSMutableArray *failures=report[@"prePressIncompleteReads"];
                        if(!failures){failures=[NSMutableArray array];report[@"prePressIncompleteReads"]=failures;}
                        if(failures.count<8)[failures addObject:@{@"uptime":@(NSProcessInfo.processInfo.systemUptime),@"panelIdentity":panelIdentity}];
                        pump(.06);continue;
                    }
                    // Selection retains the exact AX element whose discovery read
                    // already confirmed AXPress. Recheck its mutable attributes,
                    // not the same action list. The actual action is attempted once.
                    last[@"sameOriginalElement"]=@YES;last[@"actionsPreviouslyConfirmed"]=@YES;
                    last[@"actionRead"]=@"NOT_REPEATED";
                    if([config[@"productScenario"] isEqual:@"mixedSelection"] && [selectedIdentifier hasPrefix:@"native-space-window:"]) {
                        NSDictionary *card=r4MemberCard((__bridge AXUIElementRef)selected[@"element"],panel,[host[@"pid"] intValue],
                                                        freshFrame,MIN(deadline,NSProcessInfo.processInfo.systemUptime+.20));
                        if(card)last[@"enclosingGroupCard"]=card;
                    }
                    BOOL validButton=r4Button((__bridge AXUIElementRef)selected[@"element"],panel,host,
                        [NSSet setWithObject:selectedIdentifier],freshFrame,NO,last);
                    if(validButton && (scrolls.count || [selectedIdentifier hasPrefix:@"task-board-toggle-"])) {
                        NSDictionary *container=r4ScrollContainer((__bridge AXUIElementRef)selected[@"element"],panel,host,freshFrame,deadline);
                        CGRect bounds=CGRectNull;
                        BOOL visible=container && r4Rect((__bridge AXUIElementRef)selected[@"element"],&bounds,NULL) &&
                            CGRectContainsRect(CGRectInset([container[@"viewport"] rectValue],-1,-1),bounds);
                        last[@"insideScrollViewport"]=@(visible);
                        if(container)last[@"scrollViewport"]=r4Frame([container[@"viewport"] rectValue]);
                        validButton=visible;
                    }
                    BOOL sameParent=r4HostMatches(host);report[@"prePress"]=last;
                    if(!validButton || !sameParent) {
                        // A pre-press attribute read can be incomplete or refer to
                        // an invalid AX object. No action has been sent: rediscover
                        // the exact identifier/panel within the original budget.
                        // Never retry an attempted AXPress or changed parent/context.
                        int roleError=[last[@"roleRead"] intValue],idError=[last[@"identifierRead"] intValue];
                        BOOL transientRead=(roleError==kAXErrorInvalidUIElement || roleError==kAXErrorCannotComplete ||
                                            idError==kAXErrorInvalidUIElement || idError==kAXErrorCannotComplete);
                        BOOL discardedElement=[report[@"issued"] isEqual:@NO] && sameParent &&
                            [context[@"configurationBytes"] isEqual:@YES] && [context[@"parentSignatureAndIdentity"] isEqual:@YES] &&
                            [context[@"onScreenCGPanel"] isEqual:@YES] && [context[@"retainedAXPanelIdentity"] isEqual:@YES] &&
                            [context[@"panelFrameChanged"] isEqual:@NO] && [last[@"batchRead"] isEqual:@(kAXErrorSuccess)] &&
                            [last[@"batchFieldCount"] isEqual:@6] && roleError==kAXErrorSuccess &&
                            [last[@"role"] isEqual:(__bridge NSString *)kAXStaticTextRole] && idError==kAXErrorNoValue;
                        selected=nil;report[@"reason"]=@"prePressEvidenceChanged";
                        if(!sameParent || (!transientRead && !discardedElement))break;
                        report[@"prePressRediscoveries"]=@([report[@"prePressRediscoveries"] unsignedIntegerValue]+1);
                        NSString *history=discardedElement?@"prePressDiscardedElements":@"prePressIncompleteReads";
                        NSMutableArray *failures=report[history];
                        if(!failures){failures=[NSMutableArray array];report[history]=failures;}
                        if(failures.count<8)[failures addObject:@{@"uptime":@(NSProcessInfo.processInfo.systemUptime),
                            @"identifier":selectedIdentifier,@"attributes":last}];
                    } else {
                        if(NSProcessInfo.processInfo.systemUptime>=deadline) {
                            report[@"reason"]=@"discoveryDeadlineBeforePress";selected=nil;
                        }
                        break;
                    }
                }
                pump(.06);
            } while(NSProcessInfo.processInfo.systemUptime<deadline);
            if(!selected)break;
            // The retained element's 250 ms timeout bounded the attribute reads.
            // Give this one action its own bounded acknowledgement wait; a returned
            // error remains a failure and never permits rediscovery or another press.
            AXUIElementRef button=(__bridge AXUIElementRef)selected[@"element"];
            if(hostDeadline)report[@"controlReadyUptime"]=@(NSProcessInfo.processInfo.systemUptime);
            report[@"actionTimeoutMS"]=@1000;
            AXError timeoutSet=AXUIElementSetMessagingTimeout(button,1.0f);
            report[@"actionTimeoutSetError"]=@(timeoutSet);
            if(timeoutSet!=kAXErrorSuccess){report[@"reason"]=@"actionTimeoutUnavailable";break;}
            if(!r4OperatorStillCurrent(config,host) || (scrolls.count && !r4ScrollInputUnchanged(scrollState))) {
                report[@"reason"]=@"operatorInputOrOriginalDesktopChanged";break;
            }
            BOOL firstChange=[NSProcessInfo.processInfo.environment[@"NEARPANE_R4_RAPID_FIRST_WINDOW_CHANGE"] isEqual:@"1"] &&
                [config[@"productScenario"] isEqual:@"rapidSelection"];
            NSArray *rapidBefore=nil,*rapidInput=nil;NPStageDesktop rapidHome={0};
            if(firstChange) {
                NSArray *fixtures=config[@"fixtures"];
                NSDictionary *fixture=[fixtures isKindOfClass:NSArray.class]?fixtures.firstObject:nil;
                NSArray *windows=[fixture isKindOfClass:NSDictionary.class]?fixture[@"windows"]:nil;
                NSDictionary *window=[windows isKindOfClass:NSArray.class]?windows.firstObject:nil;
                if(![window isKindOfClass:NSDictionary.class]){report[@"reason"]=@"rapidFixtureMissing";break;}
                NSString *first=[NSString stringWithFormat:@"current-desktop-window:%@:%@",fixture[@"pid"],window[@"number"]];
                firstChange=[identifiers containsObject:first];
                if(firstChange) {
                    rapidInput=r4ScrollInput();rapidBefore=r4RapidWindows(config,&rapidHome,YES);
                    if(!rapidBefore || ![rapidInput isEqual:r4ScrollInput()]) {
                        report[@"reason"]=@"firstWindowChangeBaselineUnconfirmed";break;
                    }
                }
            }
            double actionStarted=NSProcessInfo.processInfo.systemUptime;
            if(actionStarted>=deadline){report[@"reason"]=@"discoveryDeadlineBeforePress";break;}
            report[@"issued"]=@YES;
            report[@"inputUptime"]=@(actionStarted);report[@"actionStartedUptime"]=@(actionStarted);
            AXError pressed=AXUIElementPerformAction(button,kAXPressAction);
            double actionReturned=NSProcessInfo.processInfo.systemUptime;
            report[@"actionReturnedUptime"]=@(actionReturned);
            report[@"actionDurationMS"]=@((actionReturned-actionStarted)*1000);
            report[@"axError"]=@(pressed);report[@"status"]=pressed==kAXErrorSuccess?@"ISSUED":@"BLOCKED";
            report[@"reason"]=pressed==kAXErrorSuccess?@"realAccessibilityPressIssued":@"accessibilityPressReturnedError";
            result=pressed==kAXErrorSuccess?0:2;
            if(firstChange && pressed==kAXErrorSuccess && !r4WaitForFirstWindowChange(config,host,configuration,configBytes,
                rapidHome,rapidBefore,rapidInput,MIN(deadline,actionStarted+2.5),report)) {
                report[@"status"]=@"BLOCKED";report[@"reason"]=@"firstWindowChangeUnconfirmed";result=2;
            }
        } while(NO);
        if(panel)CFRelease(panel);if(application)CFRelease(application);
        report[@"uptime"]=@(NSProcessInfo.processInfo.systemUptime);
        BOOL saved=descriptor>=0 && r4Save(descriptor,report);if(descriptor>=0)close(descriptor);
        NSData *json=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingSortedKeys error:NULL];
        if(json){fwrite(json.bytes,1,json.length,stdout);puts("");fflush(stdout);}
        return saved?result:3;
    }
}
