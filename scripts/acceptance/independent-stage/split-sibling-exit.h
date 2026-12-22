#import <Foundation/Foundation.h>

// Rebind the original two AppKit documents inside their owning disposable process.
static BOOL splitSiblingExitMatches(NSDictionary *scope, int32_t pid, uint64_t born, NSInteger source, NSInteger number,
                                    NSArray *input, double now, BOOL firstOrdinary, BOOL secondFullscreen) {
    if(![scope isKindOfClass:NSDictionary.class])return NO;
    NSNumber *until=scope[@"deadline"];
    return pid>1&&born&&source>0&&number>0&&number!=source&&
        [scope[@"pid"] isEqual:@(pid)]&&[scope[@"birth"] isEqual:@(born)]&&[scope[@"source"] isEqual:@(source)]&&
        [scope[@"number"] isEqual:@(number)]&&input.count==5&&[scope[@"input"] isEqual:input]&&
        [until isKindOfClass:NSNumber.class]&&now<until.doubleValue&&until.doubleValue-now<=1&&firstOrdinary&&secondFullscreen;
}
