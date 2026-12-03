#import "split-owner-state.h"
#import "split-sibling-exit.h"
#import "split-native-visit.h"
#import "../../../Sources/CReadOnlySpaces/include/NativeSplitReceiver.h"

int main(void) {
    @autoreleasepool {
        NSArray *before=@[@1,@0,@0,@0,@0],*after=@[@1,@0,@0,@1,@0];
        NPSplitShortcut posted={.marker=99,.sender=2889,.key=124};
        splitShortcutPhase(&posted,kCGEventKeyDown,99,2889,124,kCGEventFlagMaskControl,false);
        NSCAssert(!splitShortcutCounters(before,posted),@"a keyDown alone does not qualify");
        splitShortcutPhase(&posted,kCGEventKeyUp,99,2889,124,kCGEventFlagMaskControl,false);
        NSCAssert([splitShortcutCounters(before,posted) isEqual:after],@"both marked phases match the single HID increment");
        NSCAssert((![splitShortcutCounters(before,posted) isEqual:@[@1,@0,@0,@2,@0]] &&
                  ![splitShortcutCounters(before,posted) isEqual:@[@1,@0,@0,@1,@1]]),@"another key or wheel is not our event");
        NSArray *overflow=@[@0,@0,@0,@(UINT32_MAX),@0];
        NSCAssert(!splitShortcutCounters(overflow,posted),@"ambiguous counter rollover");
        NPSplitShortcut base={.marker=99,.sender=2889,.key=124},badKey=base;
        splitShortcutPhase(&badKey,kCGEventKeyDown,98,2889,124,kCGEventFlagMaskControl,false);
        NSCAssert(badKey.conflict,@"wrong marker");
        badKey=base;splitShortcutPhase(&badKey,kCGEventKeyDown,99,2890,124,kCGEventFlagMaskControl,false);
        NSCAssert(badKey.conflict,@"wrong sender");
        badKey=base;splitShortcutPhase(&badKey,kCGEventKeyDown,99,2889,123,kCGEventFlagMaskControl,false);
        NSCAssert(badKey.conflict,@"wrong direction");
        badKey=base;splitShortcutPhase(&badKey,kCGEventKeyUp,99,2889,124,kCGEventFlagMaskControl,false);
        NSCAssert(badKey.conflict,@"wrong phase order");
        badKey=base;splitShortcutPhase(&badKey,kCGEventKeyDown,99,2889,124,kCGEventFlagMaskCommand,false);
        NSCAssert(badKey.conflict,@"wrong modifier");
        badKey=base;splitShortcutPhase(&badKey,kCGEventKeyDown,99,2889,124,kCGEventFlagMaskControl,true);
        NSCAssert(badKey.conflict,@"autorepeat");
        badKey=posted;splitShortcutPhase(&badKey,kCGEventKeyDown,99,2889,124,kCGEventFlagMaskControl,false);
        NSCAssert(badKey.conflict&&!splitShortcutCounters(before,badKey),@"extra phase");
        NPStageDesktop firstHome={.display={1},.uuid={8},.id=12,.kind=0,.current=1};
        NPStageDesktop full={.display={1},.id=13,.kind=4};
        NPStageDesktop other={.display={1},.uuid={1},.id=1,.kind=0};
        NPStageDesktop managed[]={other,firstHome,full};
        NSCAssert(splitVisitKey(managed,3,firstHome,13)==124,@"exact right neighbor");
        managed[0]=full;managed[2]=other;
        NSCAssert(splitVisitKey(managed,3,firstHome,13)==123,@"exact left neighbor");
        managed[0]=firstHome;managed[1]=other;managed[2]=full;
        NSCAssert(splitVisitKey(managed,3,firstHome,13)<0,@"another desktop intervenes");
        managed[1]=firstHome;
        NSCAssert(splitVisitKey(managed,3,firstHome,13)<0,@"ambiguous home or currents");
        managed[0]=other;managed[2].display[0]=2;
        NSCAssert(splitVisitKey(managed,3,firstHome,13)<0,@"different display");
        managed[2]=full;managed[1].uuid[0]=9;
        NSCAssert(splitVisitKey(managed,3,firstHome,13)<0,@"reassigned home");
        // Run 46901704289: the original sibling can be absent from a successful
        // app-wide list while its retained AX object still returns its identity.
        NPSplitReceiverRead observed={.pid=2453,.number=53,.titleMatches=true,.complete=true,.listCount=1,
                                      .sourceMatches=1,.sourceEqual=true};
        NSCAssert(NPSplitReceiverMatches(observed,2453,53),@"retained original unlisted");
        NPSplitReceiverRead wrong=observed;wrong.listCount=2;wrong.siblingMatches=1;
        NSCAssert(!NPSplitReceiverMatches(wrong,2453,53),@"conflicting relisted receiver");
        wrong.siblingEqual=true;
        NSCAssert(NPSplitReceiverMatches(wrong,2453,53),@"same receiver relisted");
        wrong.siblingMatches=2;
        NSCAssert(!NPSplitReceiverMatches(wrong,2453,53),@"ambiguous relisted receiver");
        wrong=observed;wrong.listError=kAXErrorCannotComplete;
        NSCAssert(!NPSplitReceiverMatches(wrong,2453,53),@"list read failed");
        wrong=observed;wrong.complete=false;
        NSCAssert(!NPSplitReceiverMatches(wrong,2453,53),@"incomplete list");
        wrong=observed;wrong.titleMatches=false;
        NSCAssert(!NPSplitReceiverMatches(wrong,2453,53),@"nonce does not match");
        wrong=observed;wrong.sourceEqual=false;
        NSCAssert(!NPSplitReceiverMatches(wrong,2453,53),@"source changed");
        wrong=observed;wrong.numberError=kAXErrorInvalidUIElement;
        NSCAssert(!NPSplitReceiverMatches(wrong,2453,53),@"retained read failed");
        NSCAssert(!NPSplitReceiverMatches(observed,2454,53)&&!NPSplitReceiverMatches(observed,2453,54),@"original pid and number");
        NSArray *hardware=@[@1,@2,@3,@4,@5];
        NSDictionary *exit=@{@"pid":@2517,@"birth":@1796216975384180,@"source":@52,@"number":@54,
                             @"deadline":@210,@"input":hardware};
        BOOL (^permits)(NSDictionary *,BOOL,BOOL)=^BOOL(NSDictionary *scope,BOOL firstOrdinary,BOOL secondFull){
            return splitSiblingExitMatches(scope,2517,1796216975384180,52,54,hardware,209.5,firstOrdinary,secondFull);
        };
        NSCAssert(permits(exit,YES,YES)&&!permits(exit,NO,YES)&&!permits(exit,YES,NO),@"confirmed original pair state");
        for(NSDictionary *change in @[@{@"pid":@100},@{@"birth":@1796216975384181},@{@"source":@54},
                                      @{@"number":@52},@{@"number":@56},@{@"input":@[@2,@2,@3,@4,@5]},
                                      @{@"deadline":@209.4},@{@"deadline":@212}]) {
            NSMutableDictionary *wrong=[exit mutableCopy];[wrong addEntriesFromDictionary:change];
            NSCAssert(!permits(wrong,YES,YES),@"wrong identity, input, clock or deadline");
        }
        NSDictionary *first=@{@"pid":@25,@"birth":@12345,@"index":@0,@"number":@52,@"executable":@"/kit/A",@"directory":@"/fixture/A"};
        NSMutableDictionary *second=[first mutableCopy];second[@"index"]=@1;second[@"number"]=@54;
        NSArray *pair=@[first,second];
        NSMutableDictionary *a=[@{@"index":@0,@"number":@52,@"fullScreen":@YES} mutableCopy];
        NSMutableDictionary *b=[@{@"index":@1,@"number":@54,@"fullScreen":@NO} mutableCopy];
        NSMutableDictionary *state=[@{@"pid":@25,@"birth":@12345,@"nonce":@"run",@"bundle":@"com.holdsnow.stage-engine-fixture-a",
                                     @"uptime":@9.5,@"windows":@[b,a]} mutableCopy];
        NSCAssert([splitOwnerState(state,pair,first,@"run",10,YES)[@"fullScreen"] isEqual:@YES],@"source");
        NSCAssert([splitOwnerState(state,pair,second,@"run",10,YES)[@"fullScreen"] isEqual:@NO],@"sibling");
        b[@"number"]=@59;
        NSCAssert(!splitOwnerState(state,pair,first,@"run",10,YES)[@"fullScreen"],@"changed sibling");
        b[@"number"]=@54;b[@"index"]=@0;
        NSCAssert(!splitOwnerState(state,pair,second,@"run",10,YES)[@"fullScreen"],@"changed index");
        b[@"index"]=@1;
        NSCAssert(!splitOwnerState(state,pair,first,@"run",10.5,YES)[@"fullScreen"],@"stale");
        NSCAssert(!splitOwnerState(state,pair,first,@"run",10,NO)[@"fullScreen"],@"different process image");
        state[@"birth"]=@12346;
        NSCAssert(!splitOwnerState(state,pair,first,@"run",10,YES)[@"fullScreen"],@"reused PID");
    }
    return 0;
}
