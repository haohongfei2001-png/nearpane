// Ordinary test documents in a process separate from the Nearpane controller.
// The command channel can address only these newly created windows.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <AppKit/NSWindowScripting.h>
#import <libproc.h>
#import <stdio.h>
#import <unistd.h>
#import "split-sibling-exit.h"

static NSString *directory, *nonce;
static BOOL physicalGestureReceipt, signedCohort, signedYellowObserve, signedSiblingCount, signedGeometry, signedPressure;
static NSArray<NSNumber *> *pressureOriginalNumbers;
static NSUInteger pressureStep;
static NSMutableArray<NSWindow *> *documents;
static NSMutableArray<NSTextField *> *fields;
static NSInteger commandSequence;
static NSWindow *cleanupYellowWindow;
static NSInteger cleanupYellowCommand;
static NSArray<NSNumber *> *cleanupYellowInput;

static NSArray<NSNumber *> *yellowInputCounters(void) {
    const CGEventType kinds[]={kCGEventLeftMouseDown,kCGEventRightMouseDown,kCGEventOtherMouseDown,kCGEventKeyDown,kCGEventScrollWheel};
    NSMutableArray *counts=[NSMutableArray arrayWithCapacity:5];
    for (NSUInteger i=0;i<5;i++) [counts addObject:@(CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState,kinds[i]))];
    return counts;
}
static NSInteger lastCreatedSequence, lastCreatedIndex = -1;
static NSInteger pendingFocus = -1, lastFocusSequence;
static double focusDeadline;
static BOOL lastActivationRequested;
static NSArray *lastAuxiliaryWindowFacts;
static NSUInteger lastAuxiliaryWindowCount = NSNotFound;
#include "yellow-surface-catalog.inc"
static BOOL yellowFocusProbe, applicationHideProbe, surfaceCatalogProbe;
static NSDictionary *lastSurfaceCatalog;
static NSArray<NSWindow *> *preloadedWindows;
static NSWindow *applicationHideOriginal;
static NSInteger applicationHideOriginalNumber;
static NSWindow *visibilityProbeOriginal;
static NSInteger visibilityProbeNumber;
static int64_t probeEventMarker;
static NSUInteger probeAppKeyDownCount, probeUnassignedKeyDownCount;

static BOOL isProbeKeyDown(NSEvent *event) {
    return (!signedCohort || signedSiblingCount) && event.type == NSEventTypeKeyDown && event.keyCode == 79 && event.CGEvent &&
        CGEventGetIntegerValueField(event.CGEvent, kCGEventSourceUserData) == probeEventMarker;
}

@interface YellowProbeApplication : NSApplication
@end
@implementation YellowProbeApplication
- (void)sendEvent:(NSEvent *)event {
    if (isProbeKeyDown(event)) {
        probeAppKeyDownCount++;
        if (!event.window || ![documents containsObject:event.window]) probeUnassignedKeyDownCount++;
    }
    [super sendEvent:event];
}
@end

// Count delivery to this document through the normal AppKit dispatch path.
// Only an event bearing the marker for this disposable run is evidence.
@interface YellowProbeWindow : NSWindow
@property(nonatomic, readonly) NSUInteger probeKeyDownCount;
@end
@implementation YellowProbeWindow
- (void)sendEvent:(NSEvent *)event {
    if (isProbeKeyDown(event)) _probeKeyDownCount++;
    [super sendEvent:event];
}
@end

static void completeRequestedFocus(void) {
    if(pendingFocus<0)return;
    if(NSProcessInfo.processInfo.systemUptime>focusDeadline){pendingFocus=-1;return;}
    if(!NSApp.isActive)return;
    NSWindow *window=documents[(NSUInteger)pendingFocus];
    [window makeKeyAndOrderFront:nil];[window makeFirstResponder:fields[(NSUInteger)pendingFocus]];
    if(window.isKeyWindow)pendingFocus=-1;
}
static uint64_t processBirth(pid_t pid) {
    struct proc_bsdinfo p={0};
    return proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&p,sizeof(p))==sizeof(p)
        ? p.pbi_start_tvsec*1000000+p.pbi_start_tvusec : 0;
}
static uint64_t birth(void) { return processBirth(getpid()); }
#include "cohort-arrival.inc"
// Observe this fixture's own AppKit surfaces, including framework-created
// auxiliary windows. These facts never classify a Host candidate or grant a
// write. In particular, an absent row is not evidence that a CG surface exited.
#include "canary-frontmost-fixture.inc"

static void traceAuxiliaryWindows(uint64_t launch) {
    NSArray<NSWindow *> *all=NSApp.windows;
    NSMutableArray *rows=[NSMutableArray array];
    NSUInteger count=0;
    for(NSWindow *w in all) {
        if([documents containsObject:w])continue;
        count++;
        if(rows.count>=32)continue;
        BOOL visible=w.isVisible;
        NSRect frame=w.frame;
        // Do not ask a never-presented auxiliary object to create a backing
        // window merely to obtain a diagnostic number.
        id number=NSNull.null;
        if(visible)number=@(w.windowNumber);
        [rows addObject:@{@"class":NSStringFromClass(w.class),@"number":number,
            @"visible":@(visible),@"key":@(w.isKeyWindow),@"miniaturized":@(w.isMiniaturized),
            @"level":@(w.level),@"styleMask":@(w.styleMask),
            @"frame":@[@(frame.origin.x),@(frame.origin.y),@(frame.size.width),@(frame.size.height)]}];
    }
    if(count==lastAuxiliaryWindowCount && [rows isEqual:lastAuxiliaryWindowFacts])return;
    lastAuxiliaryWindowCount=count;lastAuxiliaryWindowFacts=[rows copy];
    NSDictionary *event=@{@"event":@"fixtureAuxiliaryWindowInventory",@"pid":@(getpid()),
        @"birth":@(launch),@"uptime":@(NSProcessInfo.processInfo.systemUptime),
        @"commandSequence":@(commandSequence),@"coordinateSystem":@"AppKit-screen",
        @"count":@(count),@"truncated":@(count>rows.count),@"windows":rows};
    NSData *data=[NSJSONSerialization dataWithJSONObject:event options:NSJSONWritingSortedKeys error:NULL];
    if(data){fwrite(data.bytes,1,data.length,stderr);fputc('\n',stderr);fflush(stderr);}
}
static NSNumber *fixtureFullscreenFlag(NSWindowStyleMask mask) {
    // JSON consumers distinguish a boolean from the integer produced by boxing a C comparison.
    return [NSNumber numberWithBool:(mask&NSWindowStyleMaskFullScreen)!=0];
}
static NSArray *preloadFacts(void) {
    NSMutableArray *facts=[NSMutableArray array];
    for(NSWindow *window in preloadedWindows){
        NSRect f=window.frame;
        [facts addObject:@{@"kind":[window isKindOfClass:NSPanel.class]?@"nonactivatingPanel":@"document",
            @"number":@(window.windowNumber),@"frame":@[@(f.origin.x),@(f.origin.y),@(f.size.width),@(f.size.height)],
            @"canBecomeKey":@(window.canBecomeKeyWindow),@"canBecomeMain":@(window.canBecomeMainWindow),
            @"style":@(window.styleMask),@"listed":[NSNumber numberWithBool:[NSApp.windows containsObject:window]],
            @"visible":@(window.isVisible),@"miniaturized":@(window.isMiniaturized),@"key":@(window.isKeyWindow),
            @"main":@(window.isMainWindow),@"hasParent":[NSNumber numberWithBool:window.parentWindow!=nil],
            @"sheet":@(window.isSheet),@"retainedByFixture":@YES}];
    }
    return facts;
}
// Report only this fixture's Apple-generated split divider while its original
// first document is in fullscreen. Unknown additional UI prevents cancellation.
static NSDictionary *splitPickerOwnerState(void) {
    NSWindow *first=documents.firstObject;
    if(documents.count!=2 || !(first.styleMask&NSWindowStyleMaskFullScreen))return nil;
    NSMutableArray *dividers=[NSMutableArray array];
    BOOL clear=NSApp.modalWindow==nil && NSApp.windows.count<=32;
    for(NSWindow *w in NSApp.windows) {
        if(w.attachedSheet || w.isSheet)clear=NO;
        if(!w.isVisible || [documents containsObject:w])continue;
        NSString *name=NSStringFromClass(w.class);
        BOOL appKit=[[NSBundle bundleForClass:w.class].bundleIdentifier isEqual:@"com.apple.AppKit"];
        if(appKit && [name isEqual:@"_NSFullScreenTileDividerWindow"] && w.windowNumber>0) {
            NSRect f=w.frame;
            [dividers addObject:@{@"number":@(w.windowNumber),@"frame":@[@(f.origin.x),@(f.origin.y),@(f.size.width),@(f.size.height)]}];
        } else {
            // AppKit keeps the auto-hidden toolbar window visible just outside
            // the display. Its full frame still includes the toolbar height.
            NSScreen *screen=first.screen;
            BOOL toolbar=appKit && [name isEqual:@"NSToolbarFullScreenWindow"];
            if(!toolbar || !screen || NSHeight(NSIntersectionRect(screen.frame,w.frame))>1)clear=NO;
        }
    }
    return dividers.count ? @{@"unobstructed":[NSNumber numberWithBool:clear],@"dividers":dividers} : nil;
}
static void writeState(void) {
    NSMutableArray *rows=[NSMutableArray array];
    for (NSUInteger i=0;i<documents.count;i++) {
        NSWindow *w=documents[i];
        if (physicalGestureReceipt) {
            [rows addObject:@{@"number":@(w.windowNumber),@"index":@(i)}];
            continue;
        }
        NSRect f=w.frame;
        NSMutableDictionary *row=[@{@"index":@(i),@"number":@(w.windowNumber),@"visible":@(w.isVisible),
            @"miniaturized":@(w.isMiniaturized),@"key":@(w.isKeyWindow),@"fullScreen":fixtureFullscreenFlag(w.styleMask),
            @"onActiveSpace":@(w.isOnActiveSpace),
            @"frame":@[@(f.origin.x),@(f.origin.y),@(f.size.width),@(f.size.height)]} mutableCopy];
        if (yellowFocusProbe) {
            NSResponder *responder=w.firstResponder;
            row[@"main"]=@(w.isMainWindow);row[@"collectionBehavior"]=@(w.collectionBehavior);
            row[@"firstResponderClass"]=responder ? NSStringFromClass(responder.class) : NSNull.null;
            row[@"firstResponderIsDocumentInput"]=@(responder && (responder==fields[i] || responder==fields[i].currentEditor));
            row[@"probeKeyDownCount"]=@(((YellowProbeWindow *)w).probeKeyDownCount);
        } else if (!signedCohort) {
            row[@"text"]=fields[i].stringValue;
        }
        [rows addObject:row];
    }
    NSMutableDictionary *state=[@{@"schema":@1,@"nonce":nonce,@"pid":@(getpid()),@"birth":@(birth()),
        @"bundle":NSBundle.mainBundle.bundleIdentifier?:@"",@"commandSequence":@(commandSequence),@"windows":rows,
        @"applicationActive":@(NSApp.isActive),@"lastFocusSequence":@(lastFocusSequence),
        @"focusActivationRequested":@(lastActivationRequested),
        @"lastCreatedSequence":@(lastCreatedSequence),@"lastCreatedIndex":@(lastCreatedIndex)} mutableCopy];
    if(signedCohort)state[@"signedFixtureMode"]=signedPressure?@"pressure":signedGeometry?@"geometry":signedSiblingCount?@"sibling-count":(signedYellowObserve?@"yellow-observe":@"ordinary");
    if (!physicalGestureReceipt) state[@"uptime"]=@(NSProcessInfo.processInfo.systemUptime);
    if (!physicalGestureReceipt) {
        NSDictionary *picker=splitPickerOwnerState();
        if(picker)state[@"nativeSplitPicker"]=picker;
    }
    if (yellowFocusProbe) {
        if (applicationHideProbe) {
            NSUInteger otherInteractive=0;
            for (NSWindow *other in NSApp.windows)
                if (![documents containsObject:other] && (other.isVisible || other.isMiniaturized || other.isKeyWindow || other.isMainWindow)) otherInteractive++;
            state[@"applicationHidden"]=@(NSApp.isHidden);
            state[@"otherInteractiveWindowCount"]=@(otherInteractive);
        }
        state[@"probeEventMarker"]=@(probeEventMarker);
        if(surfaceCatalogProbe){
            // Only the disposable read-only catalog experiment enables these samples.
            if(!lastSurfaceCatalog||NSProcessInfo.processInfo.systemUptime-[lastSurfaceCatalog[@"uptime"] doubleValue]>=.10)
                lastSurfaceCatalog=surfaceCatalog(getpid(),YES);
            state[@"ownSurfaceCatalog"]=lastSurfaceCatalog;
            if(preloadedWindows)state[@"neverOrderedControls"]=preloadFacts();
            state[@"applicationHidden"]=@(NSApp.isHidden);
        }
        state[@"probeAppKeyDownCount"]=@(probeAppKeyDownCount);
        state[@"probeUnassignedKeyDownCount"]=@(probeUnassignedKeyDownCount);
    }
    NSData *data=[NSJSONSerialization dataWithJSONObject:state options:NSJSONWritingSortedKeys error:NULL];
    [data writeToFile:[directory stringByAppendingPathComponent:@"state.json"] options:NSDataWritingAtomic error:NULL];
    if (!physicalGestureReceipt && !signedCohort) traceAuxiliaryWindows([state[@"birth"] unsignedLongLongValue]);
}
static NSWindow *appendDocument(NSRect rect, NSColor *color) {
    NSUInteger index=documents.count;
    Class windowClass=yellowFocusProbe ? YellowProbeWindow.class : NSWindow.class;
    NSWindow *w=[[windowClass alloc] initWithContentRect:rect
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed=NO;w.tabbingMode=NSWindowTabbingModeDisallowed;
    w.title=[NSString stringWithFormat:@"Nearpane Fixture %@ %@ %lu",nonce.lowercaseString,NSBundle.mainBundle.bundleIdentifier,(unsigned long)index];
    w.collectionBehavior=NSWindowCollectionBehaviorManaged|NSWindowCollectionBehaviorFullScreenPrimary|NSWindowCollectionBehaviorFullScreenAllowsTiling;
    w.contentView.wantsLayer=YES;w.contentView.layer.backgroundColor=color.CGColor;
    NSTextField *field=[[NSTextField alloc] initWithFrame:NSMakeRect(12,70,226,26)];
    field.stringValue=[NSString stringWithFormat:@"Fixture %lu / ready",(unsigned long)index];
    NSTextField *marker=[NSTextField wrappingLabelWithString:w.title];
    marker.frame=NSMakeRect(12,112,226,40);marker.font=[NSFont systemFontOfSize:8];
    NSString *suffix=index==0?@"a":(index==1?@"b":@"c");
    [marker setAccessibilityIdentifier:[NSString stringWithFormat:@"nearpane-split-marker-%@-%@",nonce.lowercaseString,suffix]];
    [w.contentView addSubview:marker];[w.contentView addSubview:field];
    [documents addObject:w];[fields addObject:field];[w orderFront:nil];return w;
}
static void command(void) {
    NSData *data=[NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:@"command.json"]];
    NSDictionary *request=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]:nil;
    if (![request isKindOfClass:NSDictionary.class] || ![request[@"nonce"] isEqual:nonce] ||
        [request[@"sequence"] integerValue]<=commandSequence) return;
    NSInteger index=[request[@"index"] integerValue]; NSString *action=request[@"action"];
    if (index<0 || (NSUInteger)index>=documents.count || ![action isKindOfClass:NSString.class]) return;
    if (physicalGestureReceipt && ![action isEqual:@"quit"]) return;
    // During explicit chooser cancellation only the original picker can receive
    // the exit input. A Host request for an ordinary toggle remains unacknowledged.
    if ([NSProcessInfo.processInfo.environment[@"NEARPANE_SPLIT_CANCEL_FIXTURE"] isEqual:nonce] &&
        ([action isEqual:@"fullscreen"] || [action isEqual:@"exitSplitSibling"])) return;
    NSWindow *w=documents[(NSUInteger)index];
    pendingFocus=-1;
    if (signedPressure && [action hasPrefix:@"pressure"]) {
        NSArray *actions=@[@"pressureZero",@"pressureThree",@"pressureEight",@"pressureZero"];
        BOOL restore=[action isEqual:@"pressureRestore"];
        if (index!=0 || ![request[@"pid"] isEqual:@(getpid())] || ![request[@"birth"] isEqual:@(birth())] ||
            ![request[@"originalNumbers"] isEqual:pressureOriginalNumbers] ||
            (!restore && (pressureStep>=actions.count || ![actions[pressureStep] isEqual:action]))) return;
        NSUInteger base=pressureOriginalNumbers.count;
        if (documents.count<base || (documents.count!=base && !(base==2 && documents.count==base+5))) return;
        for(NSUInteger i=0;i<base;i++)if(![pressureOriginalNumbers[i] isEqual:@(documents[i].windowNumber)])return;
        if (restore || [action isEqual:@"pressureZero"]) {
            while(documents.count>base){
                [documents.lastObject close];[documents removeLastObject];[fields removeLastObject];
            }
            for(NSWindow *original in documents){
                if (restore) [original orderFront:nil]; else [original orderOut:nil];
            }
        } else if ([action isEqual:@"pressureThree"]) {
            for(NSWindow *original in documents)[original orderFront:nil];
        } else if (base==2) {
            NSRect visible=NSScreen.mainScreen.visibleFrame;
            if (visible.size.width<550 || visible.size.height<400 || documents.count!=base)return;
            for (NSUInteger i=0;i<5;i++) {
                NSRect rect=NSMakeRect(NSMinX(visible)+55+i*52,NSMinY(visible)+55+i*30,230,150);
                appendDocument(rect,NSColor.systemPurpleColor);
            }
        }
        if(restore) pressureStep=actions.count; else pressureStep++;
        [CATransaction flush];
    } else if ([action isEqual:@"focus"]) {
        // Use AppKit's current self-activation request. Its return type is void:
        // only subsequent real application/key/system-focus reads prove success.
        lastFocusSequence=[request[@"sequence"] integerValue];pendingFocus=index;
        focusDeadline=NSProcessInfo.processInfo.systemUptime+2.5;
        lastActivationRequested=YES;[NSApp activate];
        completeRequestedFocus();
    } else if ([action isEqual:@"minimize"]) {
        // This is the actual AppKit action of the yellow title-bar button, not orderOut.
        NSButton *yellow=[w standardWindowButton:NSWindowMiniaturizeButton];
        if ([request[@"trackFixtureYellow"] isEqual:@YES]) {
            cleanupYellowWindow=!w.isMiniaturized && yellow.isEnabled ? w : nil;
            cleanupYellowCommand=[request[@"sequence"] integerValue];
            cleanupYellowInput=yellowInputCounters();
        }
        [yellow performClick:nil];
    } else if ([action isEqual:@"probeConstructNeverOrdered"]||[action isEqual:@"probeCloseNeverOrdered"]) {
        double now=NSProcessInfo.processInfo.systemUptime,deadline=[request[@"deadline"] doubleValue];
        if(!surfaceCatalogProbe||!applicationHideProbe||![NSProcessInfo.processInfo.environment[@"NEARPANE_YELLOW_DOCUMENT_CONTROL"] isEqual:@"1"]||
           ![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-b"]||documents.count!=1||index!=0||
           w!=applicationHideOriginal||![request[@"pid"] isEqual:@(getpid())]||![request[@"birth"] isEqual:@(birth())]||
           ![request[@"number"] isEqual:@(applicationHideOriginalNumber)]||!isfinite(deadline)||deadline<=now||deadline-now>3)return;
        if([action isEqual:@"probeCloseNeverOrdered"]){
            if(preloadedWindows.count!=2)return;
            for(NSWindow *extra in preloadedWindows)[extra close];
            preloadedWindows=nil;
        } else {
            if(preloadedWindows||!NSApp.isActive||!w.isMiniaturized||NSApp.keyWindow)return;
            NSRect frame=NSMakeRect(0,0,500,500);
            NSUInteger style=NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable;
            NSWindow *document=[[NSWindow alloc] initWithContentRect:frame styleMask:style|NSWindowStyleMaskMiniaturizable
                backing:NSBackingStoreBuffered defer:NO];
            NSPanel *panel=[[NSPanel alloc] initWithContentRect:frame styleMask:style|NSWindowStyleMaskNonactivatingPanel
                backing:NSBackingStoreBuffered defer:NO];
            preloadedWindows=@[document,panel];
            for(NSWindow *extra in preloadedWindows){
                extra.releasedWhenClosed=NO;extra.tabbingMode=NSWindowTabbingModeDisallowed;
                [extra setFrame:frame display:NO];
                NSTextField *field=[[NSTextField alloc] initWithFrame:NSMakeRect(10,10,90,24)];
                [extra.contentView addSubview:field];
            }
        }
        [CATransaction flush];lastSurfaceCatalog=nil;
    } else if ([action isEqual:@"probeMatchAuxiliaryFrame"]||[action isEqual:@"probeRestoreDocumentFrame"]){
        static NSWindow *resized;static NSRect saved;
        double now=NSProcessInfo.processInfo.systemUptime,deadline=[request[@"deadline"] doubleValue];
        if(!surfaceCatalogProbe||![NSProcessInfo.processInfo.environment[@"NEARPANE_YELLOW_DOCUMENT_CONTROL"] isEqual:@"1"]||
           ![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-a"]||documents.count!=2||index!=1||
           ![request[@"pid"] isEqual:@(getpid())]||![request[@"birth"] isEqual:@(birth())]||
           ![request[@"number"] isEqual:@(w.windowNumber)]||!isfinite(deadline)||deadline<=now||deadline-now>3)return;
        if([action isEqual:@"probeRestoreDocumentFrame"]){if(w!=resized)return;[w setFrame:saved display:YES];resized=nil;}
        else{
            if(resized||!w.isVisible||w.isMiniaturized||w.isKeyWindow||w.isMainWindow)return;
            NSWindow *match=nil;
            for(NSWindow *candidate in NSApp.windows)if([NSStringFromClass(candidate.class) isEqual:@"TUINSWindow"]){
                if(match)return;match=candidate;
            }
            if(!match||match.isVisible||match.canBecomeKeyWindow||match.canBecomeMainWindow||
               NSWidth(match.frame)<=0||NSHeight(match.frame)<=0)return;
            saved=w.frame;resized=w;[w setFrame:match.frame display:YES];
        }
        [CATransaction flush];
    } else if ([action isEqual:@"probeOrderOutDocument"]||[action isEqual:@"probeReorderDocument"]){
        BOOL returning=[action isEqual:@"probeReorderDocument"];
        double deadline=[request[@"deadline"] doubleValue],now=NSProcessInfo.processInfo.systemUptime;
        static NSWindow *ordered;static NSInteger originalNumber;
        if(!surfaceCatalogProbe||![NSProcessInfo.processInfo.environment[@"NEARPANE_YELLOW_DOCUMENT_CONTROL"] isEqual:@"1"]||
           ![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-a"]||documents.count!=2||index!=1||
           ![request[@"pid"] isEqual:@(getpid())]||![request[@"birth"] isEqual:@(birth())]||
           ![request[@"number"] isEqual:@(returning?originalNumber:w.windowNumber)]||!isfinite(deadline)||deadline<=now||deadline-now>3)return;
        if(returning){if(ordered!=w)return;[w orderFront:nil];ordered=nil;}
        else {if(ordered||!w.isVisible||w.isMiniaturized||w.isKeyWindow||w.isMainWindow)return;
            ordered=w;originalNumber=w.windowNumber;[w orderOut:nil];}
        [CATransaction flush];
    } else if ([action isEqual:@"probeSetOriginalInvisible"] || [action isEqual:@"probeReturnOriginal"] ||
               [action isEqual:@"probeSetParkedKeyInvisible"] || [action isEqual:@"probeReorderParkedOriginal"]) {
        // Public Cocoa Standard Suite window setter, executed inside its own
        // disposable fixture. Never expose a general remote-window command.
        NSDictionary *env=NSProcessInfo.processInfo.environment;
        double now=NSProcessInfo.processInfo.systemUptime;
        double deadline=[request[@"deadline"] doubleValue];
        BOOL parked=[action isEqual:@"probeSetParkedKeyInvisible"]||[action isEqual:@"probeReorderParkedOriginal"];
        BOOL returning=[action isEqual:@"probeReturnOriginal"]||[action isEqual:@"probeReorderParkedOriginal"];
        NSInteger expectedNumber=returning&&visibilityProbeOriginal==w?visibilityProbeNumber:w.windowNumber;
        NSString *permission=parked?@"NEARPANE_YELLOW_PARKED_OWNER":@"NEARPANE_YELLOW_OWNER_VISIBILITY";
        BOOL scope=yellowFocusProbe && [env[permission] isEqual:@"1"] &&
            [env[@"GITHUB_ACTIONS"] isEqual:@"true"] && [env[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"] &&
            [env[@"GITHUB_REPOSITORY"] isEqual:@"haohongfei2001-png/nearpane"] &&
            [NSBundle.mainBundle.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-a"] &&
            index==0 && documents.count==2 && [request[@"pid"] isEqual:@(getpid())] &&
            [request[@"birth"] isEqual:@(birth())] && [request[@"number"] isEqual:@(expectedNumber)] &&
            isfinite(deadline) && now < deadline && deadline-now <= 3;
        if(!scope)return;
        if(!returning) {
            if(visibilityProbeOriginal||!NSApp.isActive)return;
            if(parked){
                if(w.isMiniaturized||NSApp.keyWindow!=w||NSApp.mainWindow!=w||![w isKindOfClass:YellowProbeWindow.class]||
                   ((YellowProbeWindow *)w).probeKeyDownCount!=1||probeAppKeyDownCount!=1||probeUnassignedKeyDownCount!=0)return;
            } else if(!w.isMiniaturized||NSApp.keyWindow||NSApp.mainWindow)return;
            visibilityProbeOriginal=w;visibilityProbeNumber=w.windowNumber;
            [w setIsVisible:NO];
        } else if(!parked||visibilityProbeOriginal==w){
            if(w.isMiniaturized)[w deminiaturize:nil];
            [w orderFront:nil];
        }
        [CATransaction flush];
    } else if ([action isEqual:@"probeUnhideWithoutActivation"] || [action isEqual:@"probeHideSingletonOwner"]) {
        // Only this singleton fixture can undo its process-wide hide.
        double now=NSProcessInfo.processInfo.systemUptime,deadline=[request[@"deadline"] doubleValue];
        BOOL peer=[NSProcessInfo.processInfo.environment[@"NEARPANE_YELLOW_HELD_PEER"] isEqual:@"1"]&&
            [NSBundle.mainBundle.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-a"]&&documents.count==2;
        if (!applicationHideProbe || (!peer&&documents.count!=1) || (peer&&![action isEqual:@"probeUnhideWithoutActivation"]) ||
            index!=0 || w!=applicationHideOriginal || !isfinite(deadline) ||
            now>=deadline || deadline-now>3 || ![request[@"pid"] isEqual:@(getpid())] ||
            ![request[@"birth"] isEqual:@(birth())] || ![request[@"number"] isEqual:@(applicationHideOriginalNumber)]) return;
        if([action isEqual:@"probeHideSingletonOwner"]) {
            if(!w.isMiniaturized || !NSApp.isActive || NSApp.isHidden || NSApp.keyWindow || NSApp.mainWindow)return;
            for(NSWindow *other in NSApp.windows)
                if(other!=w&&(other.isVisible||other.isMiniaturized||other.isKeyWindow||other.isMainWindow))return;
            [NSApp hide:nil];
        } else [NSApp unhideWithoutActivation];
    } else if ([action isEqual:@"restore"]) {
        NSDictionary *scope=request[@"yellowCleanup"];
        if (scope) {
            if (![scope isKindOfClass:NSDictionary.class]) return;
            double now=NSProcessInfo.processInfo.systemUptime, deadline=[scope[@"deadline"] doubleValue];
            pid_t front=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
            if (front<=1 || ![scope[@"frontPID"] isEqual:@(front)] || ![scope[@"frontBirth"] isEqual:@(processBirth(front))] ||
                documents.count!=2 || index!=0 ||
                ![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-a"] ||
                w!=cleanupYellowWindow || !w.isMiniaturized || NSApp.isHidden || !w.isOnActiveSpace ||
                commandSequence!=cleanupYellowCommand || ![scope[@"yellowCommand"] isEqual:@(commandSequence)] ||
                ![scope[@"pid"] isEqual:@(getpid())] || ![scope[@"birth"] isEqual:@(birth())] ||
                ![scope[@"number"] isEqual:@(w.windowNumber)] || !(now<deadline && deadline-now<=1) ||
                ![scope[@"input"] isEqual:cleanupYellowInput] || ![yellowInputCounters() isEqual:cleanupYellowInput]) return;
            cleanupYellowWindow=nil;
        }
        [w deminiaturize:nil];
    } else if ([action isEqual:@"exitSplitSibling"]) {
        if(![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-a"]||documents.count!=2||index!=1||
           NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=getpid()||NSScreen.screens.count!=1)return;
        NSWindow *first=documents[0];NSRect expected=NSScreen.screens[0].frame,frame=w.frame;
        BOOL entire=fabs(NSMinX(frame)-NSMinX(expected))<=2&&fabs(NSMinY(frame)-NSMinY(expected))<=2&&
            fabs(NSWidth(frame)-NSWidth(expected))<=2&&fabs(NSHeight(frame)-NSHeight(expected))<=2;
        const CGEventType kinds[]={kCGEventLeftMouseDown,kCGEventRightMouseDown,kCGEventOtherMouseDown,kCGEventKeyDown,kCGEventScrollWheel};
        NSMutableArray *input=[NSMutableArray array];for(int i=0;i<5;i++)[input addObject:@(CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState,kinds[i]))];
        if([request[@"splitExit"][@"requireActiveSpace"] isEqual:@YES]&&!w.isOnActiveSpace)return;
        if(!splitSiblingExitMatches(request[@"splitExit"],getpid(),birth(),first.windowNumber,w.windowNumber,input,
              NSProcessInfo.processInfo.systemUptime,!first.isMiniaturized&&!(first.styleMask&NSWindowStyleMaskFullScreen),
              entire&&!w.isMiniaturized&&(w.styleMask&NSWindowStyleMaskFullScreen)))return;
        [w toggleFullScreen:nil];
    } else if ([action isEqual:@"fullscreen"]) {
        NSDictionary *scope=request[@"operatorFullscreen"];
        if(scope) {
            NSArray *counts=scope[@"input"];
            double now=NSProcessInfo.processInfo.systemUptime,deadline=[scope[@"deadline"] doubleValue];
            const CGEventType kinds[]={kCGEventLeftMouseDown,kCGEventRightMouseDown,kCGEventOtherMouseDown,kCGEventKeyDown,kCGEventScrollWheel};
            if(![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-b"]||documents.count!=1||
               index!=0||counts.count!=5||![scope[@"pid"] isEqual:@(getpid())]||![scope[@"birth"] isEqual:@(birth())]||
               ![scope[@"number"] isEqual:@(w.windowNumber)]||![scope[@"wasFullscreen"] isEqual:@((w.styleMask&NSWindowStyleMaskFullScreen)!=0)]||
               !NSApp.isActive||!w.isKeyWindow||NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=getpid()||
               !(now<deadline&&deadline-now<=1))return;
            for(int i=0;i<5;i++)if(![counts[i] isEqual:@(CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState,kinds[i]))])return;
        }
        [w toggleFullScreen:nil];
    } else if ([action isEqual:@"create"]) {
        // One real additional AppKit document, only in the existing two-window
        // fixture. Stable indices keep the earlier three-window checks intact.
        if(index!=0 || documents.count!=2 || lastCreatedSequence!=0 ||
           ![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-a"])return;
        NSRect rect=NSMakeRect(NSMinX(w.frame)+30,NSMinY(w.frame)+80,250,170);
        NSScreen *screen=w.screen;
        if(screen){NSRect limit=screen.visibleFrame;
            rect.origin.x=MAX(NSMinX(limit),MIN(rect.origin.x,NSMaxX(limit)-rect.size.width));
            rect.origin.y=MAX(NSMinY(limit),MIN(rect.origin.y,NSMaxY(limit)-rect.size.height-32));}
        NSWindow *created=appendDocument(rect,NSColor.systemPurpleColor);
        lastCreatedSequence=[request[@"sequence"] integerValue];lastCreatedIndex=(NSInteger)documents.count-1;
        [created makeKeyAndOrderFront:nil];[created makeFirstResponder:fields.lastObject];[CATransaction flush];
    } else if ([action isEqual:@"close"]) {
        [w close];
        // Release only the extra trailing document after closing it. Retaining
        // its NSWindow could retain a WindowServer device; screen removal alone
        // cannot satisfy the independent CG/AX destruction observation.
        if(index==2 && documents.count==3){[documents removeLastObject];[fields removeLastObject];}
    } else if ([action isEqual:@"quit"]) {
        for(NSWindow *extra in preloadedWindows)[extra close];preloadedWindows=nil;
        for (NSWindow *document in documents) [document close];
        commandSequence=[request[@"sequence"] integerValue]; writeState(); [NSApp terminate:nil]; return;
    } else { return; }
    commandSequence=[request[@"sequence"] integerValue]; writeState();
}
int main(int argc,const char **argv) {
    @autoreleasepool {
        physicalGestureReceipt=argc==6 && strcmp(argv[5],"physical-gesture")==0;
        signedYellowObserve=argc==6 && strcmp(argv[5],"signed-cohort-yellow-observe")==0;
        signedSiblingCount=argc==6 && strcmp(argv[5],"signed-cohort-sibling-count")==0;
        signedGeometry=argc==6 && strcmp(argv[5],"signed-cohort-geometry")==0;
        signedPressure=argc==6 && strcmp(argv[5],"signed-cohort-pressure")==0;
        signedCohort=signedPressure || signedGeometry || signedYellowObserve || signedSiblingCount || (argc==6 && strcmp(argv[5],"signed-cohort")==0);
        if(argc!=5 && !physicalGestureReceipt && !signedCohort) return 2;
        directory=@(argv[1]);nonce=@(argv[2]);NSInteger count=[@(argv[3]) integerValue], offset=[@(argv[4]) integerValue];
        if (![[NSUUID alloc] initWithUUIDString:nonce] || count<1 || count>2 || !birth()) return 2;
        if(signedCohort) {
            NSString *role=count==2?@"A":@"B";
            NSString *expected=[NSString stringWithFormat:@"/private/tmp/nearpane-r4-product.%@/%@",nonce.lowercaseString,role];
            NSString *bundle=[@"com.holdsnow.stage-engine-fixture-" stringByAppendingString:role.lowercaseString];
            NSString *app=[directory stringByAppendingPathComponent:[NSString stringWithFormat:@"Fixture%@.app",role]];
            struct stat base;
            if(![directory isEqual:expected]||![directory.stringByResolvingSymlinksInPath isEqual:directory]||
               ![NSBundle.mainBundle.bundlePath isEqual:app]||![NSBundle.mainBundle.bundleIdentifier isEqual:bundle]||
               lstat(directory.fileSystemRepresentation,&base)||!S_ISDIR(base.st_mode)||base.st_uid!=getuid()||(base.st_mode&077))return 2;
        }
        yellowFocusProbe=signedYellowObserve || signedSiblingCount || (!physicalGestureReceipt && !signedCohort &&
            [NSProcessInfo.processInfo.environment[@"NEARPANE_YELLOW_FOCUS_PROBE"] isEqual:@"1"]);
        NSDictionary *scope=NSProcessInfo.processInfo.environment;
        applicationHideProbe=yellowFocusProbe && [scope[@"NEARPANE_YELLOW_APPLICATION_HIDE"] isEqual:@"1"] &&
            [scope[@"GITHUB_ACTIONS"] isEqual:@"true"] && [scope[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"] &&
            [scope[@"GITHUB_REPOSITORY"] isEqual:@"haohongfei2001-png/nearpane"] &&
            (([NSBundle.mainBundle.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-b"] && count==1) ||
             ([scope[@"NEARPANE_YELLOW_HELD_PEER"] isEqual:@"1"] && [NSBundle.mainBundle.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-a"] && count==2));
        surfaceCatalogProbe=yellowFocusProbe&&[scope[@"NEARPANE_YELLOW_OWNER_SURFACES"] isEqual:@"1"]&&
            [scope[@"GITHUB_ACTIONS"] isEqual:@"true"]&&[scope[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"]&&
            [scope[@"GITHUB_REPOSITORY"] isEqual:@"haohongfei2001-png/nearpane"];
        if (yellowFocusProbe) {
            probeEventMarker=INT64_C(0x4E50000000000000) | strtoull([nonce substringToIndex:8].UTF8String,NULL,16);
        }
        if ([scope[@"NEARPANE_CANARY_FOCUS_MODE"] isEqual:@"receiver-delay"] && !signedCohort && count==2 &&
            [scope[@"GITHUB_ACTIONS"] isEqual:@"true"] && [scope[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"] &&
            [scope[@"GITHUB_REPOSITORY"] isEqual:@"haohongfei2001-png/nearpane"] &&
            [NSBundle.mainBundle.bundleIdentifier isEqual:@"com.holdsnow.stage-engine-fixture-a"])
            [CanaryFocusApplication sharedApplication];
        else if (yellowFocusProbe) [YellowProbeApplication sharedApplication];
        else [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        NSWindow.allowsAutomaticWindowTabbing=NO;
        // AppKit supplies the real Full Screen / Tile menu for a normal Window menu.
        // The acceptance helper discovers that system menu instead of inventing one.
        NSMenu *mainMenu=[NSMenu new], *applicationMenu=[NSMenu new], *windowMenu=[[NSMenu alloc] initWithTitle:@"Window"];
        NSMenuItem *applicationItem=[NSMenuItem new], *windowItem=[NSMenuItem new];
        applicationItem.submenu=applicationMenu;windowItem.submenu=windowMenu;
        [applicationMenu addItemWithTitle:@"Quit" action:@selector(terminate:) keyEquivalent:@"q"];
        [windowMenu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
        [windowMenu addItemWithTitle:@"Zoom" action:@selector(performZoom:) keyEquivalent:@""];
        [mainMenu addItem:applicationItem];[mainMenu addItem:windowItem];NSApp.mainMenu=mainMenu;NSApp.windowsMenu=windowMenu;
        [NSApp finishLaunching];
        documents=[NSMutableArray array];fields=[NSMutableArray array];
        for(NSInteger i=0;i<count;i++) {
            appendDocument(NSMakeRect(120+offset+i*280,180,signedGeometry && count==1 ? 326 : 250,signedGeometry && count==1 ? 206 : 170),
                i==0?(offset==0?NSColor.systemRedColor:NSColor.systemGreenColor):NSColor.systemBlueColor);
        }
        if(signedPressure) {
            NSMutableArray *numbers=[NSMutableArray array];
            for(NSWindow *w in documents)[numbers addObject:@(w.windowNumber)];
            pressureOriginalNumbers=numbers.copy;
        }
        if(applicationHideProbe){
            applicationHideOriginal=documents.firstObject;
            applicationHideOriginalNumber=applicationHideOriginal.windowNumber;
        }
        if(signedCohort && count==2 && !openArrival())return 2;
        [CATransaction flush]; writeState();
        double deadline=NSProcessInfo.processInfo.systemUptime+(signedCohort?1200:600);
        NSTimer *timer=[NSTimer timerWithTimeInterval:.04 repeats:YES block:^(NSTimer *t){
            command();completeRequestedFocus();writeState();
            if(NSProcessInfo.processInfo.systemUptime>=deadline){for(NSWindow *w in documents)[w close];[t invalidate];[NSApp terminate:nil];}
        }];
        [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];[NSApp run];[timer invalidate];if(signedCohort)closeArrival();
        return 0;
    }
}
