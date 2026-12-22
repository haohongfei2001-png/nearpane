// Only the disposable hosted A fixture uses this subclass. Delay its real
// AXFrontmost getter once; the returned value is always AppKit's. The caller
// must actually time out in macOS. No return status is supplied by the fixture.
static NSArray *canaryTrace(void) {
    NSString *file=[directory.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"engine.stderr.log"];
    NSDictionary *info=[NSFileManager.defaultManager attributesOfItemAtPath:file error:NULL];
    if(!info || [info fileSize]>512*1024)return @[];
    NSString *raw=[NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:NULL];
    NSMutableArray *rows=[NSMutableArray array];
    for(NSString *line in [raw componentsSeparatedByString:@"\n"]) {
        if(![line containsString:@"spacesLaunchHome"] && ![line containsString:@"spacesLaunchFrontmostReadReturned"])continue;
        id row=[NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
        if([row isKindOfClass:NSDictionary.class])[rows addObject:row];
    }
    return rows;
}
@interface CanaryFocusApplication : NSApplication
@end
@implementation CanaryFocusApplication
- (BOOL)isAccessibilityFrontmost {
    static BOOL used=NO;
    BOOL actual=[super isAccessibilityFrontmost];
    if(used || !actual || documents.count!=2 || self.keyWindow!=documents[0] || ![documents[0] isMainWindow])return actual;
    BOOL confirmedHome=NO;
    for(NSDictionary *row in canaryTrace())
        if([row[@"event"] isEqual:@"spacesLaunchHome"] && [row[@"phase"] isEqual:@"sample"] &&
           [row[@"confirmedHome"] unsignedLongLongValue]>0 && [row[@"focusSame"] isEqual:@1] &&
           [row[@"focusReadError"] isEqual:@0] && [row[@"reverseContains"] isEqual:@YES] &&
           [row[@"twoMatchingHomes"] isEqual:@NO])confirmedHome=YES;
    if(!confirmedHome)return actual;
    used=YES;
    double began=CACurrentMediaTime();
    pid_t pid=getpid();uint64_t born=birth();NSInteger window=[documents[0] windowNumber];BOOL returned=NO;
    do {
        for(NSDictionary *row in canaryTrace()) {
            returned=[row[@"event"] isEqual:@"spacesLaunchFrontmostReadReturned"] && [row[@"axError"] isEqual:@(-25204)] &&
                [row[@"owner"] isEqual:@(pid)] && [row[@"birth"] isEqual:@(born)] && [row[@"window"] isEqual:@(window)];
            if(returned)break;
        }
        if(!returned)usleep(1000);
    } while(!returned && CACurrentMediaTime()-began<.19);
    actual=[super isAccessibilityFrontmost];
    NSDictionary *observation=@{@"nonce":nonce,@"pid":@(pid),@"birth":@(born),@"window":@(window),
        @"began":@(began),@"ended":@(CACurrentMediaTime()),@"originalReadTimedOut":@(returned),
        @"actualFrontmostAtReturn":@(actual),@"originalStillKey":@(self.keyWindow==documents[0])};
    NSData *data=[NSJSONSerialization dataWithJSONObject:observation options:NSJSONWritingSortedKeys error:NULL];
    [data writeToFile:[directory stringByAppendingPathComponent:@"canary-frontmost-delay.json"]
              options:NSDataWritingWithoutOverwriting error:NULL];
    return actual;
}
@end
