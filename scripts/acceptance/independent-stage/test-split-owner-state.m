#import "split-owner-state.h"

int main(void) {
    @autoreleasepool {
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
