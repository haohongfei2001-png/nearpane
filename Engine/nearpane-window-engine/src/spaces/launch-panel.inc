// Included by platform.m so the same Apple SDK shim and symbol policy serves both routes.
// Only this class can be a production launch probe. No caller supplies an NSWindow or CGWindowID.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <Security/Security.h>
#import <pthread/qos.h>
#import <stdatomic.h>
#import <stdio.h>
#import <stdlib.h>
#include "launch-readback.h"

static uint64_t launchNowNS(void) {
    return (uint64_t)(CACurrentMediaTime() * NSEC_PER_SEC);
}

@interface NPSpacesLaunchPanel : NSPanel
@end
@implementation NPSpacesLaunchPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface NPSpacesLaunchToken : NSObject {
@public
    NPSpacesLaunchPanel *panel;
    uint32_t window, originalFocus;
    pid_t foreground;
    uint64_t foregroundBirth;
    AXUIElementRef originalReceiver;
    BOOL prepared, opened, closed, closeIssued;
    uint32_t verifiedFrontmostGapWindow;
}
@end
@implementation NPSpacesLaunchToken
- (void)dealloc { if(originalReceiver)CFRelease(originalReceiver); }
@end

static int launchTrace(NPSpacesLaunchToken *t,unsigned op,int result,const char *phase,uint64_t callID) {
    if (getenv("NP_SPACES_LAUNCH_TRACE")) {
        BOOL main=NSThread.isMainThread;
        fprintf(stderr,"{\"event\":\"spacesLaunchPlatform\",\"phase\":\"%s\",\"callID\":%llu,\"operation\":%u,\"result\":%d,\"uptime\":%.9f,\"threadQoS\":%u,\"mainThread\":%d,\"appRunning\":%d,\"prepared\":%d,\"opened\":%d,\"window\":%u,\"closeIssued\":%d}\n",
            phase,(unsigned long long)callID,op,result,CACurrentMediaTime(),(unsigned)qos_class_self(),main,
            main?NSApp.isRunning:-1,main?t->prepared:-1,main?t->opened:-1,main?t->window:0,main?t->closeIssued:-1);
        fflush(stderr);
    }
    return result;
}

// Diagnostic identity only. Immutable before dispatch; a timed-out caller never
// reads the mutable timing slots that the main thread still owns.
static atomic_uint_fast64_t launchTraceSequence=0;
enum { NPSpacesOpenStepLimit=9 };
typedef struct { const char *name; double began,ended; } NPSpacesOpenStep;
@interface NPSpacesMainCall : NSObject {
@public
    atomic_bool expired;
    uint64_t enqueuedNS;
    atomic_uint_fast64_t configuredNS;
    atomic_uint_fast64_t orderedNS;
    NPStageCanary read;
    int result;
    uint64_t traceID;
    unsigned stepCount;
    NPSpacesOpenStep steps[NPSpacesOpenStepLimit];
}
@end
@implementation NPSpacesMainCall
@end

static inline void launchOpenStep(NPSpacesMainCall *call,const char *name) {
    if(!call->traceID)return;
    double now=CACurrentMediaTime();
    if(call->stepCount)call->steps[call->stepCount-1].ended=now;
    if(call->stepCount<NPSpacesOpenStepLimit)
        call->steps[call->stepCount++]=(NPSpacesOpenStep){.name=name,.began=now};
}
static void launchSchedulingExit(NPSpacesMainCall *call,unsigned op,double enqueued,double entered,
                                 unsigned enqueuedQoS,unsigned enteredQoS) {
    if(!call->traceID)return;
    double exited=CACurrentMediaTime();unsigned exitedQoS=(unsigned)qos_class_self();
    if(call->stepCount)call->steps[call->stepCount-1].ended=exited;
    // Buffer the bounded step list, then emit one line so a concurrent timeout
    // cannot interleave half of its JSON with this main-thread completion.
    char steps[3072]={0};size_t used=0;
    for(unsigned i=0;i<call->stepCount;i++) {
        NPSpacesOpenStep step=call->steps[i];char item[320];
        int length=snprintf(item,sizeof(item),"%s{\"phase\":\"%s\",\"beganUptime\":%.9f,\"endedUptime\":%.9f,\"durationMS\":%.3f}",
            i?",":"",step.name,step.began,step.ended,(step.ended-step.began)*1000);
        if(length<0 || (size_t)length>=sizeof(item) || used+(size_t)length>=sizeof(steps))break;
        memcpy(steps+used,item,(size_t)length);used+=(size_t)length;
    }
    fprintf(stderr,"{\"event\":\"spacesLaunchScheduling\",\"phase\":\"exit\",\"callID\":%llu,\"operation\":%u,\"result\":%d,\"enqueuedUptime\":%.9f,\"enteredUptime\":%.9f,\"exitedUptime\":%.9f,\"enqueuedThreadQoS\":%u,\"enteredThreadQoS\":%u,\"exitedThreadQoS\":%u,\"mainQueueMS\":%.3f,\"panelCallMS\":%.3f,\"openSteps\":[%s]}\n",
        (unsigned long long)call->traceID,op,call->result,enqueued,entered,exited,enqueuedQoS,enteredQoS,exitedQoS,
        (entered-enqueued)*1000,(exited-entered)*1000,steps);
    fflush(stderr);
}

static BOOL signedInstalledHost(void) {
    char path[PROC_PIDPATHINFO_MAXSIZE]={0};
    if (proc_pidpath(getpid(),path,sizeof(path))<=0) return NO;
    NSBundle *bundle=NSBundle.mainBundle;
    NSString *root=bundle.bundlePath.stringByResolvingSymlinksInPath;
    NSString *actual=[@(path) stringByResolvingSymlinksInPath];
    if(![root.pathExtension.lowercaseString isEqual:@"app"] ||
       ![actual isEqual:[root stringByAppendingPathComponent:@"Contents/MacOS/NearpaneHost"]] ||
       ![actual isEqual:bundle.executablePath.stringByResolvingSymlinksInPath])return NO;
    SecCodeRef code=NULL;SecRequirementRef req=NULL;
    if (SecCodeCopySelf(kSecCSDefaultFlags,&code)!=errSecSuccess) return NO;
    OSStatus rc=SecRequirementCreateWithString(CFSTR("anchor apple generic and identifier \"com.holdsnow.nearpane.alpha\" and certificate leaf[subject.OU] = \"ZB9D4T66QB\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"),
                                                kSecCSDefaultFlags,&req);
    if (rc==errSecSuccess) rc=SecCodeCheckValidity(code,kSecCSStrictValidate,req);
    if(req)CFRelease(req);CFRelease(code);return rc==errSecSuccess;
}
void *np_stage_launch_token(void) {
    if (!signedInstalledHost() || !np_stage_target_build()) return NULL;
    return (void *)CFBridgingRetain([NPSpacesLaunchToken new]);
}
void *np_stage_launch_candidate_token(void) {
    // An explicit candidate can run from its build directory and an independently
    // launched diagnostic app. It can create only this process's transparent panel;
    // the original signed-install probe remains unchanged for archived receipts.
    if (!np_stage_candidate_supported()) return NULL;
    return (void *)CFBridgingRetain([NPSpacesLaunchToken new]);
}
static BOOL focusFailure(const char *phase,AXError error,BOOL sameOwner) {
    if(getenv("NP_SPACES_LAUNCH_TRACE")) {
        fprintf(stderr,"{\"event\":\"spacesLaunchFocus\",\"phase\":\"%s\",\"axError\":%d,\"sameOwner\":%d}\n",phase,error,sameOwner);
        fflush(stderr);
    }
    return NO;
}
static BOOL focusSession(void) {
    CFDictionaryRef raw=CGSessionCopyCurrentDictionary();
    if(!raw)return focusFailure("console-session",kAXErrorSuccess,NO);
    NSDictionary *session=CFBridgingRelease(raw);
    id locked=session[@"CGSSessionScreenIsLocked"], uid=session[(__bridge NSString *)kCGSessionUserIDKey];
    BOOL active=CFEqual((__bridge CFTypeRef)(session[(__bridge NSString *)kCGSessionOnConsoleKey]?:@NO),kCFBooleanTrue) &&
        CFEqual((__bridge CFTypeRef)(session[(__bridge NSString *)kCGSessionLoginDoneKey]?:@NO),kCFBooleanTrue) &&
        [uid isKindOfClass:NSNumber.class] && [uid unsignedIntValue]==getuid() &&
        (!locked || (CFGetTypeID((__bridge CFTypeRef)locked)==CFBooleanGetTypeID() && ![locked boolValue]));
    return active || focusFailure("inactive-console",kAXErrorSuccess,NO);
}
static BOOL finderDesktopFocus(NSRunningApplication *front,AXUIElementRef app,AXUIElementRef focused,
                               AXError canonicalError,CGWindowID canonicalNumber,BOOL *roleUnavailable) {
    if(roleUnavailable)*roleUnavailable=NO;
    // Match FrontFocus.isFinderDesktop. A zero or unavailable canonical number
    // proves nothing; only the independent positive AX structure proves desktop.
    char executable[PROC_PIDPATHINFO_MAXSIZE]={0};
    BOOL finder=[front.bundleIdentifier isEqualToString:@"com.apple.finder"] &&
        proc_pidpath(front.processIdentifier,executable,sizeof(executable))>0 &&
        !strcmp(executable,"/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder");
    if(!finder)return focusFailure("desktop-system-finder",kAXErrorSuccess,YES);
    AXError timeout=AXUIElementSetMessagingTimeout(focused,.08f);
    if(timeout!=kAXErrorSuccess)return focusFailure("desktop-timeout",timeout,YES);
    CFTypeRef role=NULL,parent=NULL,containing=NULL,rawWindows=NULL;
    AXError roleError=AXUIElementCopyAttributeValue(focused,kAXRoleAttribute,&role);
    AXError parentError=AXUIElementCopyAttributeValue(focused,kAXParentAttribute,&parent);
    AXError containingError=AXUIElementCopyAttributeValue(focused,kAXWindowAttribute,&containing);
    BOOL scroll=roleError==kAXErrorSuccess && role && CFEqual(role,kAXScrollAreaRole);
    BOOL root=parentError==kAXErrorSuccess && parent && CFGetTypeID(parent)==AXUIElementGetTypeID() && CFEqual(parent,app);
    BOOL noWindow=(containingError==kAXErrorNoValue || containingError==kAXErrorAttributeUnsupported) && !containing;
    BOOL windowIsSelf=containingError==kAXErrorSuccess && containing &&
        CFGetTypeID(containing)==AXUIElementGetTypeID() && CFEqual(containing,focused);
    CFIndex expected=0,actual=-1;
    AXError countError=AXUIElementGetAttributeValueCount(app,kAXWindowsAttribute,&expected);
    BOOL countValid=countError!=kAXErrorAPIDisabled && countError!=kAXErrorInvalidUIElement &&
        (countError!=kAXErrorSuccess || (expected>=0 && expected<=64));
    AXError arrayError=countValid?AXUIElementCopyAttributeValue(app,kAXWindowsAttribute,&rawWindows):kAXErrorFailure;
    BOOL complete=arrayError==kAXErrorSuccess && rawWindows && CFGetTypeID(rawWindows)==CFArrayGetTypeID();
    CFIndex occurrences=0;
    if(complete) {
        CFArrayRef windows=(CFArrayRef)rawWindows;actual=CFArrayGetCount(windows);
        complete=actual<=64 && (countError!=kAXErrorSuccess || actual==expected);
        for(CFIndex i=0;complete && i<actual;i++) {
            CFTypeRef item=CFArrayGetValueAtIndex(windows,i);pid_t owner=0;
            complete=item && CFGetTypeID(item)==AXUIElementGetTypeID() &&
                AXUIElementGetPid((AXUIElementRef)item,&owner)==kAXErrorSuccess && owner==front.processIdentifier;
            if(complete && CFEqual(item,focused))occurrences++;
        }
    }
    // A listed desktop form requires the very same AX object as its containing
    // "window" and exactly one occurrence. Matching role/zero CG number alone
    // does not establish that relationship; incomplete or duplicate lists fail.
    BOOL accepted=scroll && root && complete &&
        ((noWindow && occurrences==0) || (windowIsSelf && occurrences==1));
    // The caller must also match the retained original desktop object, process
    // birth and foreground. No other missing field or positive role change can
    // become this narrowly classified, read-only transport gap.
    if(roleUnavailable)*roleUnavailable=roleError==kAXErrorCannotComplete && !role &&
        canonicalError==kAXErrorIllegalArgument && canonicalNumber==0 && root && complete &&
        countError==kAXErrorSuccess &&
        ((noWindow && occurrences==0) || (windowIsSelf && occurrences==1));
    if(getenv("NP_SPACES_LAUNCH_TRACE")) {
        fprintf(stderr,"{\"event\":\"spacesLaunchDesktopFocus\",\"systemFinder\":true,\"canonicalError\":%d,\"canonicalNumber\":%u,\"roleError\":%d,\"desktopScrollArea\":%s,\"parentError\":%d,\"parentIsApplication\":%s,\"containingWindowError\":%d,\"containingWindowReturnedValue\":%s,\"containingWindowIsSelf\":%s,\"countError\":%d,\"reportedCount\":%ld,\"arrayError\":%d,\"actualCount\":%ld,\"windowListComplete\":%s,\"listedAsWindow\":%s,\"listedOccurrences\":%ld,\"confirmedDesktop\":%s}\n",
            canonicalError,canonicalNumber,roleError,scroll?"true":"false",parentError,root?"true":"false",containingError,containing?"true":"false",windowIsSelf?"true":"false",
            countError,(long)expected,arrayError,(long)actual,complete?"true":"false",occurrences>0?"true":"false",(long)occurrences,accepted?"true":"false");
        fflush(stderr);
    }
    if(role)CFRelease(role);if(parent)CFRelease(parent);if(containing)CFRelease(containing);if(rawWindows)CFRelease(rawWindows);
    return accepted;
}
// Only a retained ordinary receiver can qualify this read-only gap. System-wide
// AX and WindowServer must identify the original foreground and visible window
// independently while its own AXFrontmost request is unavailable.
static BOOL retainedFrontmostGap(NPSpacesLaunchToken *t, AXUIElementRef app, pid_t owner,
                                 uint64_t generation, AXError originalError) {
    pid_t appPID=0, receiverPID=0;
    AXUIElementRef system=NULL;
    CFTypeRef sysApp=NULL, focused=NULL, minimized=NULL, role=NULL;
    AXError appError=kAXErrorFailure, focusError=kAXErrorFailure, numberError=kAXErrorFailure;
    CGWindowID number=0;
    if(getenv("NP_SPACES_LAUNCH_TRACE")) {
        fprintf(stderr,"{\"event\":\"spacesLaunchFrontmostReadReturned\",\"axError\":%d,\"owner\":%d,\"birth\":%llu,\"window\":%u}\n",
            originalError,owner,(unsigned long long)generation,t->originalFocus);
        fflush(stderr);
    }
    BOOL sameOwner=t && t->prepared && t->opened && !t->closed && t->foreground==owner &&
        t->foregroundBirth==generation && t->originalFocus>0 && t->originalReceiver &&
        foregroundPID()==owner && birth(owner)==generation;
    BOOL sameReceiver=NO, visible=NO;
    if (sameOwner && originalError==kAXErrorCannotComplete && (system=AXUIElementCreateSystemWide()) &&
        AXUIElementSetMessagingTimeout(system,.04f)==kAXErrorSuccess) {
        appError=AXUIElementCopyAttributeValue(system,kAXFocusedApplicationAttribute,&sysApp);
        if(appError==kAXErrorSuccess && sysApp && CFGetTypeID(sysApp)==AXUIElementGetTypeID() &&
           AXUIElementGetPid((AXUIElementRef)sysApp,&appPID)==kAXErrorSuccess && appPID==owner && CFEqual(sysApp,app) &&
           AXUIElementSetMessagingTimeout((AXUIElementRef)sysApp,.04f)==kAXErrorSuccess) {
            focusError=AXUIElementCopyAttributeValue((AXUIElementRef)sysApp,kAXFocusedWindowAttribute,&focused);
            sameReceiver=focusError==kAXErrorSuccess && focused && CFGetTypeID(focused)==AXUIElementGetTypeID() &&
                CFEqual(focused,t->originalReceiver) && AXUIElementGetPid((AXUIElementRef)focused,&receiverPID)==kAXErrorSuccess &&
                receiverPID==owner;
        }
        if(sameReceiver) {
            AXNumber getNumber=(AXNumber)dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow");
            numberError=getNumber?getNumber((AXUIElementRef)focused,&number):kAXErrorNotImplemented;
            if(numberError==kAXErrorSuccess && number==t->originalFocus &&
               AXUIElementSetMessagingTimeout((AXUIElementRef)focused,.04f)==kAXErrorSuccess &&
               AXUIElementCopyAttributeValue((AXUIElementRef)focused,kAXMinimizedAttribute,&minimized)==kAXErrorSuccess &&
               minimized && CFEqual(minimized,kCFBooleanFalse) &&
               AXUIElementCopyAttributeValue((AXUIElementRef)focused,kAXRoleAttribute,&role)==kAXErrorSuccess &&
               role && CFEqual(role,CFSTR("AXWindow"))) {
                NSArray *rows=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow,number));
                NSDictionary *row=rows.count==1?rows.firstObject:nil;
                CGRect frame=CGRectZero;
                NSDictionary *bounds=row[(__bridge NSString *)kCGWindowBounds];
                visible=[bounds isKindOfClass:NSDictionary.class] &&
                    CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds,&frame) && !CGRectIsEmpty(frame) &&
                    [row[(__bridge NSString *)kCGWindowAlpha] doubleValue]>0 &&
                    [row[(__bridge NSString *)kCGWindowNumber] isEqual:@(number)] &&
                    [row[(__bridge NSString *)kCGWindowOwnerPID] isEqual:@(owner)] &&
                    [row[(__bridge NSString *)kCGWindowLayer] isEqual:@0] &&
                    [row[(__bridge NSString *)kCGWindowIsOnscreen] isEqual:@YES];
            }
        }
    }
    BOOL finalOwner=sameOwner && foregroundPID()==owner &&
        birth(owner)==generation && focusSession();
    if(getenv("NP_SPACES_LAUNCH_TRACE")) {
        fprintf(stderr,"{\"event\":\"spacesLaunchFrontmostGap\",\"axError\":%d,\"originalPID\":%d,\"originalBirth\":%llu,\"originalWindow\":%u,\"observedPID\":%d,\"observedBirth\":%llu,\"ownerAtStart\":%d,\"systemAppError\":%d,\"focusError\":%d,\"numberError\":%d,\"receiverPID\":%d,\"focusNumber\":%u,\"retainedReceiverMatched\":%d,\"visibleOrdinary\":%d,\"ownerAtEnd\":%d}\n",
            originalError,t->foreground,(unsigned long long)t->foregroundBirth,t->originalFocus,owner,(unsigned long long)generation,
            sameOwner,appError,focusError,numberError,receiverPID,number,sameReceiver,visible,finalOwner);
    }
    if(role)CFRelease(role);if(minimized)CFRelease(minimized);if(focused)CFRelease(focused);
    if(sysApp)CFRelease(sysApp);if(system)CFRelease(system);
    return visible && finalOwner;
}
static BOOL readFocusObservation(pid_t *pid,uint64_t *started,uint32_t *window,AXUIElementRef *receiver,
                                 NPSpacesLaunchToken *expected,int32_t *readError,BOOL retainWindow,NPOriginalOwnerReturn *postUnhide) {
    if(receiver)*receiver=NULL;
    if(readError)*readError=0;
    AXUIElementRef retainedReceiver=NULL;
    BOOL unavailableRole=NO,retainedFinderFrontmostMissing=NO;
    if(!focusSession())return NO;
    pid_t owner=foregroundPID();uint64_t generation=birth(owner);CGWindowID n=0;
    if (!generation) return focusFailure("process-birth",kAXErrorSuccess,NO);
    NSRunningApplication *front=[NSRunningApplication runningApplicationWithProcessIdentifier:owner];
    if (owner==getpid()) {
        NSWindow *key=NSApp.keyWindow;
        if(key && (key.windowNumber<=0 || key.windowNumber>UINT32_MAX)) return focusFailure("own-key-number",kAXErrorSuccess,YES);
        n=key ? (CGWindowID)key.windowNumber : 0;
    } else {
        if(!AXIsProcessTrusted())return focusFailure("permission",kAXErrorAPIDisabled,NO);
        // Match the shipping ordinary controller's FrontFocus witness: the
        // frontmost process, its own AX focused window, and a second process check.
        // macOS 27 can fail system-wide AXFocusedApplication while this exact
        // application's AXFocusedWindow remains positively readable.
        AXUIElementRef app=AXUIElementCreateApplication(owner);CFTypeRef focused=NULL,active=NULL;
        pid_t axOwner=0;AXError error=kAXErrorFailure;const char *phase="application-timeout";
        BOOL valid=app && (error=AXUIElementSetMessagingTimeout(app,.08f))==kAXErrorSuccess;
        if(valid){phase="application-frontmost";error=AXUIElementCopyAttributeValue(app,kAXFrontmostAttribute,&active);
            valid=error==kAXErrorSuccess && active && CFEqual(active,kCFBooleanTrue);
            if(!valid && !active && error==kAXErrorCannotComplete && postUnhide && readError) {
                NSArray *prior=postUnhide->returnFocus;
                // AXFrontmost is still missing. Read the original receiver and its
                // complete desktop structure to decide whether one reread is safe.
                postUnhide->finderFrontmostGapAttempted=YES;
                pid_t rootPID=0;
                AXError rootRead=AXUIElementGetPid(app,&rootPID);
                if(getenv("NP_SPACES_LAUNCH_TRACE"))fprintf(stderr,
                    "{\"event\":\"spacesPostUnhideFinderFrontmostError\",\"ticket\":%llu,\"targetWindow\":%u,\"finderPID\":%d,\"finderBirth\":%llu,\"axError\":%d,\"axAppPID\":%d,\"axAppPIDError\":%d,\"uptime\":%.9f}\n",
                    (unsigned long long)postUnhide->ticket,postUnhide->request.window,owner,(unsigned long long)generation,
                    error,rootPID,rootRead,NSProcessInfo.processInfo.systemUptime);
                retainedFinderFrontmostMissing=prior.count==4 && [prior[2] unsignedIntValue]==0 &&
                    owner==[prior[0] intValue] && generation==[prior[1] unsignedLongLongValue] &&
                    foregroundPID()==owner && rootRead==kAXErrorSuccess && rootPID==owner;
                valid=retainedFinderFrontmostMissing;
            }
            if(!valid && !active && error==kAXErrorCannotComplete && expected && readError &&
               retainedFrontmostGap(expected,app,owner,generation,error)) {
                *readError=error;
                expected->verifiedFrontmostGapWindow=expected->originalFocus;
            }}
        if(valid) {
            phase="focused-window";error=AXUIElementCopyAttributeValue(app,kAXFocusedWindowAttribute,&focused);
            if(error==kAXErrorNoValue && !focused) {
                // An explicitly supported, empty focused-window attribute is a
                // known no-window state. Unsupported/failed reads stay unknown.
                CFArrayRef names=NULL;error=AXUIElementCopyAttributeNames(app,&names);
                valid=error==kAXErrorSuccess && names && CFArrayContainsValue(names,
                    CFRangeMake(0,CFArrayGetCount(names)),kAXFocusedWindowAttribute);
                if(names)CFRelease(names);n=0;
            } else {
                AXNumber number=(AXNumber)dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow");
                valid=error==kAXErrorSuccess && focused && CFGetTypeID(focused)==AXUIElementGetTypeID();
                if(valid){phase="focused-window-owner";error=AXUIElementGetPid((AXUIElementRef)focused,&axOwner);
                    valid=error==kAXErrorSuccess && axOwner==owner;}
                if(valid && expected && expected->prepared && expected->originalFocus==0 &&
                   expected->originalReceiver && expected->foreground==owner && expected->foregroundBirth==generation &&
                   CFEqual(expected->originalReceiver,focused)) {
                    // Preparation established this exact Finder desktop endpoint.
                    // Fresh foreground, birth and AXFocusedWindow still name that
                    // retained object; its full role/parent/window-list structure
                    // need not be rediscovered for every preserved-focus check.
                    retainedReceiver=(AXUIElementRef)CFRetain(focused);n=0;
                } else if(valid){phase="focused-window-number";error=number?number((AXUIElementRef)focused,&n):kAXErrorNotImplemented;
                    valid=error==kAXErrorSuccess && n>0;
                    if(valid && retainWindow)retainedReceiver=(AXUIElementRef)CFRetain(focused);
                    if(!valid){
                        BOOL missingRole=NO;
                        phase="focused-desktop-structure";
                        valid=(!retainedFinderFrontmostMissing || (error==kAXErrorIllegalArgument && n==0)) &&
                            finderDesktopFocus(front,app,(AXUIElementRef)focused,error,n,&missingRole);
                        if(!valid && missingRole && readError && expected && expected->prepared &&
                           expected->originalReceiver && expected->originalFocus==0 &&
                           expected->foreground==owner && expected->foregroundBirth==generation &&
                           CFEqual(expected->originalReceiver,focused)) {
                            // Continue through the original final foreground/session
                            // checks, but report no positive focus observation.
                            unavailableRole=YES;valid=YES;
                        }
                        if(valid){retainedReceiver=(AXUIElementRef)CFRetain(focused);n=0;}
                    }}
            }
        }
        if(focused)CFRelease(focused);if(active)CFRelease(active);if(app)CFRelease(app);
        if(!valid)return focusFailure(phase,error,axOwner==owner);
    }
    if(foregroundPID()!=owner || birth(owner)!=generation || !focusSession()) {
        if(retainedReceiver)CFRelease(retainedReceiver);return focusFailure("foreground-changed",kAXErrorSuccess,NO);
    }
    if(retainedFinderFrontmostMissing) {
        BOOL same=retainedReceiver && n==0 && CFEqual(retainedReceiver,(__bridge CFTypeRef)postUnhide->returnFocus[3]);
        if(getenv("NP_SPACES_LAUNCH_TRACE"))fprintf(stderr,
            "{\"event\":\"spacesPostUnhideFinderFrontmostGap\",\"ticket\":%llu,\"targetWindow\":%u,\"targetPID\":%d,\"targetBirth\":%llu,\"finderPID\":%d,\"finderBirth\":%llu,\"axError\":%d,\"retainedReceiverMatched\":%d}\n",
            (unsigned long long)postUnhide->ticket,postUnhide->request.window,postUnhide->request.pid,
            (unsigned long long)postUnhide->request.birth,owner,(unsigned long long)generation,kAXErrorCannotComplete,same);
        if(retainedReceiver && !same)postUnhide->otherReceiverObserved=YES;
        if(retainedReceiver)CFRelease(retainedReceiver);
        if(same)*readError=kAXErrorCannotComplete;
        return NO;
    }
    if(unavailableRole) {
        if(retainedReceiver)CFRelease(retainedReceiver);
        *readError=kAXErrorCannotComplete;
        return focusFailure("retained-desktop-role-unavailable",kAXErrorCannotComplete,YES);
    }
    if(receiver)*receiver=retainedReceiver;else if(retainedReceiver)CFRelease(retainedReceiver);
    *pid=owner;*started=generation;*window=n;return YES;
}
static BOOL readFocus(pid_t *pid,uint64_t *started,uint32_t *window,AXUIElementRef *desktop) {
    return readFocusObservation(pid,started,window,desktop,NULL,NULL,NO,nil);
}
static BOOL originalFocusRead(NPSpacesLaunchToken *t,int32_t *readError) {
    if(readError)*readError=0;
    pid_t pid=0;uint64_t started=0;uint32_t number=0;AXUIElementRef desktop=NULL;
    BOOL same=t->prepared && readFocusObservation(&pid,&started,&number,&desktop,t,readError,YES,nil) && pid==t->foreground &&
        started==t->foregroundBirth && number==t->originalFocus &&
        ((!t->originalReceiver && !desktop) || (t->originalReceiver && desktop && CFEqual(t->originalReceiver,desktop)));
    if(desktop)CFRelease(desktop);return same;
}
static BOOL originalFocus(NPSpacesLaunchToken *t) { return originalFocusRead(t,NULL); }
static BOOL truePanel(NPSpacesLaunchToken *t) {
    NSWindow *p=t->panel;
    return p && t->window && [p isMemberOfClass:NPSpacesLaunchPanel.class] &&
        [NSApp windowWithWindowNumber:t->window]==p && p.windowNumber==t->window && !p.isKeyWindow && !p.isMainWindow &&
        !p.canBecomeKeyWindow && !p.canBecomeMainWindow && p.ignoresMouseEvents && !p.isOpaque && p.alphaValue==0;
}
static BOOL noRegisteredProbe(void) {
    for (NSWindow *w in NSApp.windows) if([w isKindOfClass:NPSpacesLaunchPanel.class])return NO;
    return YES;
}
static int panelCall(NPSpacesLaunchToken *t,unsigned op,NPSpacesMainCall *call,void *authorization,NPStageGuard guard) {
    BOOL (^allowed)(void)=^BOOL{ return !atomic_load(&call->expired) && guard && guard(authorization); };
    if (!NSApp || !NSThread.isMainThread || atomic_load(&call->expired))return launchTrace(t,op,0,"entry",call->traceID);
    if(op==0 && !t->prepared) {
        if(!noRegisteredProbe() || !readFocusObservation(&t->foreground,&t->foregroundBirth,&t->originalFocus,&t->originalReceiver,NULL,NULL,YES,nil))return launchTrace(t,op,0,"prepare-focus",call->traceID);
        t->prepared=YES;
    }
    if(op==1) {
        launchOpenStep(call,"precondition");
        if(!t->prepared || t->opened || t->closed || !noRegisteredProbe() || !originalFocus(t) || !allowed())return launchTrace(t,op,0,"open-precondition",call->traceID);
        launchOpenStep(call,"screen");
        NSScreen *screen=NSApp.mainWindow.screen ?: NSScreen.mainScreen;
        if(!screen)return launchTrace(t,op,0,"open-screen",call->traceID);
        // Transparent but inside a physical display so the original desktop is well defined.
        NSRect frame=NSMakeRect(NSMidX(screen.frame),NSMidY(screen.frame),4,4);
        launchOpenStep(call,"panel-init");
        t->panel=[[NPSpacesLaunchPanel alloc] initWithContentRect:frame
            styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        t->opened=YES;
        launchOpenStep(call,"configure-first-number");
        NPSpacesLaunchPanel *p=t->panel;
        p.releasedWhenClosed=NO;p.opaque=NO;p.backgroundColor=NSColor.clearColor;p.alphaValue=0;p.hasShadow=NO;
        p.ignoresMouseEvents=YES;p.hidesOnDeactivate=NO;p.excludedFromWindowsMenu=YES;p.level=NSNormalWindowLevel;
        p.animationBehavior=NSWindowAnimationBehaviorNone;p.collectionBehavior=NSWindowCollectionBehaviorManaged|NSWindowCollectionBehaviorFullScreenNone;
        if(p.windowNumber>0 && p.windowNumber<=UINT32_MAX)t->window=(uint32_t)p.windowNumber;
        uint64_t configured=launchNowNS();
        if(!p || !np_launch_phase_left(call->enqueuedNS,configured))
            return launchTrace(t,op,0,"open-setup-timeout",call->traceID);
        atomic_store(&call->configuredNS,configured);
        launchOpenStep(call,"before-order");
        if(!allowed() || !originalFocus(t) || !allowed())return launchTrace(t,op,0,"open-before-order",call->traceID);
        launchOpenStep(call,"order-front");
        if(!np_launch_open_left(op,call->enqueuedNS,configured,0,launchNowNS()) || !allowed())
            return launchTrace(t,op,0,"open-order-timeout",call->traceID);
        [p orderFront:nil];
        atomic_store(&call->orderedNS,launchNowNS());
        // Commit the own probe's pending order-in before Rust reads its Space.
        // Upstream's launch probe explicitly flushes here; a registered AppKit
        // number alone does not establish WindowServer membership.
        launchOpenStep(call,"flush");
        [CATransaction flush];
        launchOpenStep(call,"ordered-window-number");
        if(p.windowNumber<=0 || p.windowNumber>UINT32_MAX)return launchTrace(t,op,0,"open-window-number",call->traceID);
        t->window=(uint32_t)p.windowNumber;
    } else if(op==3 && t->panel) {
        NSWindow *p=t->panel;
        if(![p isMemberOfClass:NPSpacesLaunchPanel.class] || p.isKeyWindow || p.isMainWindow ||
           (t->window && p.windowNumber!=t->window) || !allowed())return launchTrace(t,op,0,"close-precondition",call->traceID);
        t->closeIssued=YES;[p close];t->panel=nil;t->closed=YES;
    }
    if(op==1)launchOpenStep(call,"readback");
    BOOL absent=!t->panel && noRegisteredProbe();
    int32_t focusReadError=0;
    call->read=(NPStageCanary){.number=t->window,.pid=getpid(),.birth=birth(getpid()),
        .opened=t->opened,.registered=truePanel(t),.absent=absent};
    t->verifiedFrontmostGapWindow=0;
    // Close and identity-only reads need no external focus proof. The latter
    // also form the main-queue barrier for an earlier uncertain open/close.
    // Launch qualification reads focus explicitly again after the close.
    if(op<=2)call->read.focus_same=op==2?originalFocusRead(t,&focusReadError):originalFocus(t);
    call->read.close_issued=t->closeIssued;
    call->read.focus_read_error=focusReadError;
    call->read.frontmost_gap_window=t->verifiedFrontmostGapWindow;
    return launchTrace(t,op,1,"complete",call->traceID);
}
int32_t np_stage_launch_call(void *handle,uint32_t op,void *ctx,NPStageGuard guard,NPStageFree release,NPStageCanary *out) {
    if(!handle || !out || op>4 || ((op==1 || op==3) && (!guard || !ctx || !release))) {
        if(ctx && release)release(ctx);return 0;
    }
    NPSpacesLaunchToken *token=(__bridge NPSpacesLaunchToken *)handle;
    NPSpacesMainCall *call=[NPSpacesMainCall new];atomic_init(&call->expired,false);
    if(getenv("NP_SPACES_LAUNCH_TRACE"))call->traceID=atomic_fetch_add_explicit(&launchTraceSequence,1,memory_order_relaxed)+1;
    dispatch_semaphore_t done=dispatch_semaphore_create(0);
    double enqueued=CACurrentMediaTime();
    call->enqueuedNS=(uint64_t)(enqueued*NSEC_PER_SEC);
    atomic_init(&call->configuredNS,0);
    atomic_init(&call->orderedNS,0);
    unsigned enqueuedQoS=call->traceID?(unsigned)qos_class_self():0;
    if(call->traceID) {
        fprintf(stderr,"{\"event\":\"spacesLaunchScheduling\",\"phase\":\"enqueue\",\"callID\":%llu,\"operation\":%u,\"uptime\":%.9f,\"threadQoS\":%u}\n",
            (unsigned long long)call->traceID,op,enqueued,enqueuedQoS);
        fflush(stderr);
    }
    void (^perform)(void)=^{
        @autoreleasepool {
            double entered=CACurrentMediaTime();
            unsigned enteredQoS=call->traceID?(unsigned)qos_class_self():0;
            if(call->traceID) {
                fprintf(stderr,"{\"event\":\"spacesLaunchScheduling\",\"phase\":\"main-entry\",\"callID\":%llu,\"operation\":%u,\"uptime\":%.9f,\"threadQoS\":%u}\n",
                    (unsigned long long)call->traceID,op,entered,enteredQoS);
                fflush(stderr);
            }
            @try {call->result=panelCall(token,op,call,ctx,guard);}
            @catch(NSException *e) {call->result=launchTrace(token,op,0,"exception",call->traceID);}
            @finally {
                launchSchedulingExit(call,op,enqueued,entered,enqueuedQoS,enteredQoS);
                if(ctx && release)release(ctx);dispatch_semaphore_signal(done);
            }
        }
    };
    if(NSThread.isMainThread)perform();else dispatch_async(dispatch_get_main_queue(),perform);
    uint64_t waitNS=NP_LAUNCH_PHASE_NS;
    while(dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,(int64_t)waitNS))!=0) {
        // Main owns ctx, token and result until the signal. Observe milestones
        // in reverse publication order. Never redispatch or inspect partial output.
        uint64_t ordered=atomic_load(&call->orderedNS);
        uint64_t configured=atomic_load(&call->configuredNS);
        waitNS=np_launch_open_left(op,call->enqueuedNS,configured,ordered,launchNowNS());
        if(!waitNS) {
            atomic_store(&call->expired,true);
            return launchTrace(token,op,0,ordered?"open-readback-timeout":
                (configured?"open-order-timeout":"main-queue-timeout"),call->traceID);
        }
    }
    if(call->result)*out=call->read;
    return call->result;
}

#ifdef NP_BUILD_EXACT_CANARY_TOOL
// Present only in the separately signed diagnostic executable; never linked into the ordinary Rust archive.
#import <sys/stat.h>
NSDictionary *np_stage_development_checks(void) {
    NSString *identifier=@"com.holdsnow.nearpane.spaces-launch-canary";
    NSBundle *bundle=NSBundle.mainBundle;
    NSURL *folder=bundle.bundleURL.URLByDeletingLastPathComponent;
    char kit[PATH_MAX]={0},exec[PROC_PIDPATHINFO_MAXSIZE]={0},selfPath[PATH_MAX]={0},bundlePath[PATH_MAX]={0},tmp[PATH_MAX]={0};
    BOOL kitReal=realpath(folder.fileSystemRepresentation,kit)!=NULL;
    BOOL tmpReal=realpath("/private/tmp",tmp)!=NULL;
    NSString *kitName=kitReal?[NSString stringWithUTF8String:kit]:@"";
    NSString *expected=[kitName stringByAppendingPathComponent:@"Spaces Launch Canary.app/Contents/MacOS/Canary"];
    BOOL canonicalParent=kitReal && tmpReal && [kitName.stringByDeletingLastPathComponent isEqual:[NSString stringWithUTF8String:tmp]];
    BOOL prefix=[kitName.lastPathComponent hasPrefix:@"nearpane-spaces-canary."];
    struct stat st={0};BOOL isDirectory=kitReal && lstat(kit,&st)==0 && S_ISDIR(st.st_mode);
    BOOL owner=isDirectory && st.st_uid==getuid();
    BOOL mode=isDirectory && (st.st_mode&0777)==0700;
    BOOL identity=[bundle.bundleIdentifier isEqual:identifier];
    BOOL live=proc_pidpath(getpid(),exec,sizeof(exec))>0 && realpath(exec,selfPath)!=NULL;
    BOOL bundleReal=bundle.executableURL && realpath(bundle.executableURL.fileSystemRepresentation,bundlePath)!=NULL;
    BOOL matching=live && bundleReal && !strcmp(selfPath,bundlePath) && [expected isEqual:[NSString stringWithUTF8String:selfPath]];
    BOOL uid=(getuid()==geteuid() && getuid()!=0);
    BOOL target=np_stage_target_build()==1;
    BOOL ax=AXIsProcessTrusted();
    OSStatus reqStatus=errSecParam,selfStatus=errSecParam,guestStatus=errSecParam,selfValidity=errSecParam,guestValidity=errSecParam;
    SecRequirementRef req=NULL;SecCodeRef code=NULL,guest=NULL;
    reqStatus=SecRequirementCreateWithString(CFSTR("anchor apple generic and identifier \"com.holdsnow.nearpane.spaces-launch-canary\" and certificate leaf[subject.OU] = \"ZB9D4T66QB\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"),kSecCSDefaultFlags,&req);
    selfStatus=SecCodeCopySelf(kSecCSDefaultFlags,&code);
    NSDictionary *attrs=@{(__bridge NSString *)kSecGuestAttributePid:@(getpid())};
    guestStatus=SecCodeCopyGuestWithAttributes(NULL,(__bridge CFDictionaryRef)attrs,kSecCSDefaultFlags,&guest);
    if(reqStatus==errSecSuccess && code)selfValidity=SecCodeCheckValidity(code,kSecCSStrictValidate,req);
    if(reqStatus==errSecSuccess && guest)guestValidity=SecCodeCheckValidity(guest,kSecCSStrictValidate,req);
    BOOL equivalent=code && guest && CFEqual(code,guest);
    if(code)CFRelease(code);if(guest)CFRelease(guest);if(req)CFRelease(req);
    BOOL signedSelf=selfStatus==errSecSuccess && selfValidity==errSecSuccess;
    BOOL signedGuest=guestStatus==errSecSuccess && guestValidity==errSecSuccess;
    BOOL accepted=identity && canonicalParent && prefix && owner && mode && matching && uid && target && signedSelf && signedGuest;
    return @{@"event":@"developmentIdentityPreflight",@"systemWrites":@0,@"targetOSBuildAndSIP":@(target),
        @"sipEnabled":@(np_stage_sip_enabled()),@"expectedBundleIdentifier":@(identity),@"nonrootSameUID":@(uid),
        @"kitHasPOSIXRealpath":@(kitReal),@"tmpHasPOSIXRealpath":@(tmpReal),@"canonicalPrivateTmpParent":@(canonicalParent),
        @"privateKitName":@(prefix),@"rootIsDirectory":@(isDirectory),@"rootUserOwned":@(owner),@"rootMode0700":@(mode),
        @"ownProcExecutableRealpath":@(live),@"bundleExecutableRealpath":@(bundleReal),@"sameExpectedExecutable":@(matching),
        @"requirementOSStatus":@(reqStatus),@"copySelfOSStatus":@(selfStatus),@"validateSelfOSStatus":@(selfValidity),
        @"copyPIDGuestOSStatus":@(guestStatus),@"validatePIDGuestOSStatus":@(guestValidity),@"selfAndGuestCFEqual":@(equivalent),
        @"existingOwnAccessibility":@(ax),@"identityAccepted":@(accepted)};
}
void *np_stage_launch_development_token(void) {
    return [np_stage_development_checks()[@"identityAccepted"] boolValue] ? (void *)CFBridgingRetain([NPSpacesLaunchToken new]) : NULL;
}
int32_t np_stage_development_focus(int32_t *pid,uint64_t *started,uint32_t *window) {
    return readFocus(pid,started,window,NULL);
}
#endif
