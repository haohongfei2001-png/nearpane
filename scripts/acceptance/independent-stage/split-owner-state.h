#import <Foundation/Foundation.h>

// Only the original two FixtureA documents may supply a split-transition flag.
static NSDictionary *splitOwnerState(NSDictionary *state, NSArray<NSDictionary *> *pair,
                                    NSDictionary *target, NSString *nonce, double now, BOOL processMatches) {
    if(!processMatches || pair.count!=2 || ![pair containsObject:target])return @{@"reason":@"originalProcessOrPairChanged"};
    NSDictionary *first=pair[0],*second=pair[1];
    if(![first[@"pid"] isEqual:second[@"pid"]] || ![first[@"birth"] isEqual:second[@"birth"]] ||
       ![first[@"executable"] isEqual:second[@"executable"]] || ![first[@"directory"] isEqual:second[@"directory"]] ||
       [first[@"number"] isEqual:second[@"number"]] || ![first[@"index"] isEqual:@0] || ![second[@"index"] isEqual:@1])
        return @{@"reason":@"originalPairIdentityChanged"};
    if(![state[@"nonce"] isEqual:nonce] || ![state[@"pid"] isEqual:target[@"pid"]] ||
       ![state[@"birth"] isEqual:target[@"birth"]] || ![state[@"bundle"] isEqual:@"com.holdsnow.stage-engine-fixture-a"])
        return @{@"reason":@"originalOwnerStateChanged"};
    NSNumber *stamp=state[@"uptime"];
    if(![stamp isKindOfClass:NSNumber.class] || !isfinite(stamp.doubleValue) || now<stamp.doubleValue || now-stamp.doubleValue>=1)
        return @{@"reason":@"ownerStateNotFresh"};
    NSArray *windows=state[@"windows"];
    if(![windows isKindOfClass:NSArray.class] || windows.count!=2)return @{@"reason":@"twoOriginalWindowsRequired"};
    NSNumber *flag=nil;NSDictionary *boundRow=nil;
    for(NSDictionary *original in pair){
        NSUInteger matches=0;
        for(id row in windows){
            if(![row isKindOfClass:NSDictionary.class] || ![row[@"index"] isEqual:original[@"index"]] ||
               ![row[@"number"] isEqual:original[@"number"]])continue;
            matches++;
            if([original isEqual:target]){flag=row[@"fullScreen"];boundRow=row;}
        }
        if(matches!=1)return @{@"reason":@"originalWindowNumberOrIndexChanged"};
    }
    if(!flag || CFGetTypeID((__bridge CFTypeRef)flag)!=CFBooleanGetTypeID())return @{@"reason":@"invalidOwnerFullscreenFlag"};
    return @{@"number":target[@"number"],@"index":target[@"index"],@"pid":target[@"pid"],@"birth":target[@"birth"],
             @"fullScreen":flag,@"onActiveSpace":boundRow[@"onActiveSpace"]?:NSNull.null,@"key":boundRow[@"key"]?:NSNull.null,
             @"main":boundRow[@"main"]?:NSNull.null,@"collectionBehavior":boundRow[@"collectionBehavior"]?:NSNull.null,
             @"applicationActive":state[@"applicationActive"]?:NSNull.null,@"stateUptime":stamp,@"readUptime":@(now)};
}
