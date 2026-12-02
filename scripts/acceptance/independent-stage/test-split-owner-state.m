#import "split-owner-state.h"
#import "split-sibling-exit.h"
#import "../../../Sources/CReadOnlySpaces/include/NativeSplitReceiver.h"

int main(void) {
    @autoreleasepool {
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
