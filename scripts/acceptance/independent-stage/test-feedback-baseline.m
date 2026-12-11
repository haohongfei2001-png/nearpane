#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <unistd.h>
static NSArray *r4Frame(CGRect r) { return @[@(r.origin.x),@(r.origin.y),@(r.size.width),@(r.size.height)]; }
#import "r4-feedback-baseline.h"

int main(void) {
    @autoreleasepool {
        NSDictionary *host=@{@"pid":@9367,@"birth":@1234567,@"number":@70};
        CGRect panel=CGRectMake(768,47,240,376), card=CGRectMake(768,239,240,184);
        NSMutableDictionary *display=[@{@"status":@"FRAME",@"panel":r4Frame(panel),@"strip":@[@858,@47,@60,@376],
            @"nonce":@"original",@"captureID":@"first",@"ticks":@11000000,@"scopeRevision":@2,
            @"requiresPanelExclusion":@YES,@"top":@[],@"bottom":@[],@"lightTop":@[],@"lightBottom":@[],
            @"hid":@[@0,@0,@0,@0,@0],@"low":@461.88,@"high":@461.880001,@"callback":@461.90} mutableCopy];
        [display addEntriesFromDictionary:host];
        NSMutableDictionary *control=[display mutableCopy];control[@"status"]=@"FRAME_WITHOUT_TARGET_PANEL";
        NSDictionary *(^ready)(NSArray *)=^NSDictionary *(NSArray *rows) {
            return r4CleanBaseline(rows,host,@"original",panel,card,462.10);
        };
        NSCAssert(ready(@[control,display]) && ready(@[display,control]),@"Either order of an actual matched frame");
        NSCAssert(!ready(@[]) && !ready(@[display]) && !ready(@[display,control,control]),@"Missing/ambiguous physical counterfactual");
        NSCAssert(!ready(@[display,control,@{@"status":@"CAPTURE_STOPPING"}]),@"Interrupted scope");
        for (NSString *key in @[@"ticks",@"captureID",@"nonce",@"strip",@"panel",@"hid",@"birth",@"low",@"lightBottom"]) {
            NSMutableDictionary *wrong=[control mutableCopy];
            wrong[key]=[@{@"ticks":@11000001,@"captureID":@"second",@"nonce":@"other",@"strip":@[@857,@47,@60,@376],
                @"panel":@[@768,@47,@240,@568],@"hid":@[@1,@0,@0,@0,@0],@"birth":@6543,
                @"low":@461.881,@"lightBottom":@[@422]} objectForKey:key];
            NSCAssert(!ready(@[display,wrong]),@"Changed original counterfactual %@",key);
        }
        display[@"top"]=@[@239];
        NSCAssert(!ready(@[display,control]),@"Pending source border cannot become a clean baseline");
        display[@"top"]=@[];
        NSCAssert(!r4CleanBaseline(@[display,control],host,@"original",CGRectMake(768,47,240,568),card,462.10),@"Pre-press height changed");
        NSCAssert(!r4CleanBaseline(@[display,control],host,@"original",panel,card,463.10),@"Old frame");
        NSCAssert(!r4CleanBaseline(@[display,control],host,@"original",panel,card,460.10),@"First press before capture ready");
        NSCAssert(!r4RecentRawFrames(@"/does/not/exist"),@"No observer is no baseline");
    }
    return 0;
}
