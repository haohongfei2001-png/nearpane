#import "Lab.h"

// Runtime-only declarations for the four classes used by AgentDesk. No framework is embedded.
@protocol Descriptor <NSObject>
- (void)setDispatchQueue:(dispatch_queue_t)q;
- (void)setName:(NSString *)name;
- (void)setVendorID:(unsigned int)n;
- (void)setProductID:(unsigned int)n;
- (void)setSerialNum:(unsigned int)n;
- (void)setSerialNumber:(unsigned int)n;
- (void)setSizeInMillimeters:(CGSize)s;
- (void)setMaxPixelsWide:(unsigned int)n;
- (void)setMaxPixelsHigh:(unsigned int)n;
- (void)setWhitePoint:(CGPoint)p;
- (void)setRedPrimary:(CGPoint)p;
- (void)setGreenPrimary:(CGPoint)p;
- (void)setBluePrimary:(CGPoint)p;
@end
@protocol Display
- (instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
- (CGDirectDisplayID)displayID;
@end
@protocol Mode
- (instancetype)initWithWidth:(unsigned int)w height:(unsigned int)h refreshRate:(double)hz;
@end
@protocol Settings
- (void)setModes:(NSArray *)modes;
@end
static NSArray *bounds(CGRect r) {return @[@(r.origin.x),@(r.origin.y),@(r.size.width),@(r.size.height)];}
static void observe(NSString *phase,pid_t pid) {
    uint32_t n=0;CGDirectDisplayID ids[16]={0};CGGetActiveDisplayList(16,ids,&n);
    NSMutableArray *screens=[NSMutableArray new],*windows=[NSMutableArray new];
    for(uint32_t i=0;i<n;i++)[screens addObject:@{@"id":@(ids[i]),@"main":@(CGDisplayIsMain(ids[i])),@"frame":bounds(CGDisplayBounds(ids[i]))}];
    NSArray *rows=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll,kCGNullWindowID));
    for(NSDictionary *r in rows)if([r[(__bridge id)kCGWindowOwnerPID] intValue]==pid){
        CGRect rect=CGRectZero;CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)r[(__bridge id)kCGWindowBounds],&rect);
        [windows addObject:@{@"id":r[(__bridge id)kCGWindowNumber],@"visible":r[(__bridge id)kCGWindowIsOnscreen]?:@NO,@"frame":bounds(rect),@"layer":r[(__bridge id)kCGWindowLayer],@"alpha":r[(__bridge id)kCGWindowAlpha]?:@0}];
    }
    emit(@{@"time":@(NSDate.date.timeIntervalSince1970),@"phase":phase,@"displayList":screens,@"hostWindows":windows,@"axGranted":@(AXIsProcessTrusted())});
}
static void tick(double seconds) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];}
static CGError arrange(CGDirectDisplayID first,CGDirectDisplayID second,int sx,int sy,int fx,int fy){
    CGDisplayConfigRef c=NULL;CGError err=CGBeginDisplayConfiguration(&c);if(err)return err;
    err=CGConfigureDisplayOrigin(c,first,fx,fy);
    if(!err)err=CGConfigureDisplayOrigin(c,second,sx,sy);
    if(err){CGCancelDisplayConfiguration(c);return err;}
    return CGCompleteDisplayConfiguration(c,kCGConfigureForAppOnly);
}
static void configure(CGDirectDisplayID main, CGDirectDisplayID side, int x,int y,int a,int b,NSString *phase,pid_t pid){
    CGError err=arrange(main,side,x,y,a,b);
    emit(@{@"phase":[phase stringByAppendingString:@"-request"],@"cgError":@(err)});tick(1.2);observe(phase,pid);
}
int main(int argc,char **argv){@autoreleasepool{
    if(!hosted()||argc!=4)return 64;
    pid_t pid=atoi(argv[1]);NSString *layout=@(argv[2]),*directory=@(argv[3]);
    NSRunningApplication *target=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if(![target.bundleURL.path isEqual:@"/Applications/Nearpane.app"]||![target.bundleIdentifier isEqual:@"com.holdsnow.nearpane.alpha"])return 65;
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    observe(@"single-before",pid);
    if([layout isEqual:@"inspect"])return 0;
    BOOL portrait=[layout isEqual:@"portrait"];unsigned w=portrait?864:1440,h=portrait?1440:864;
    CGDirectDisplayID main=CGMainDisplayID();CGRect primary=CGDisplayBounds(main);
    id<Descriptor> d=[NSClassFromString(@"CGVirtualDisplayDescriptor") new];
    if(!d||![d respondsToSelector:@selector(setSerialNumber:)])return 70;
    [d setDispatchQueue:dispatch_get_main_queue()];[d setName:@"Nearpane virtual QA"];[d setVendorID:0x4e50];[d setProductID:0x27];[d setSerialNumber:812127];[d setSerialNum:812127];
    [d setMaxPixelsWide:1600];[d setMaxPixelsHigh:1600];[d setSizeInMillimeters:CGSizeMake(260,260)];[d setWhitePoint:CGPointMake(.3127,.329)];[d setRedPrimary:CGPointMake(.64,.33)];[d setGreenPrimary:CGPointMake(.30,.60)];[d setBluePrimary:CGPointMake(.15,.06)];
    id<Display> __attribute__((objc_precise_lifetime)) v=[(id<Display>)[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
    id<Mode> m=[(id<Mode>)[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:w height:h refreshRate:60];
    id<Settings> settings=[NSClassFromString(@"CGVirtualDisplaySettings") new];if(m)[settings setModes:@[m]];
    if(!v||!m||![v applySettings:settings]){observe(@"allocation-blocked",pid);return 71;}
    tick(1.4);CGDirectDisplayID side=v.displayID;
    configure(main,side,primary.size.width,0,0,0,@"attached-right",pid);
    NSString *ready=[directory stringByAppendingPathComponent:@"ready"],*go=[directory stringByAppendingPathComponent:@"continue"];
    [@"1" writeToFile:ready atomically:YES encoding:NSUTF8StringEncoding error:nil];
    for(int i=0;i<120 && ![NSFileManager.defaultManager fileExistsAtPath:go];i++)tick(.2);
    observe(@"after-picker",pid);
    configure(main,side,0,primary.size.height,0,0,@"placed-below",pid);
    configure(main,side,0,0,w,0,@"virtual-as-primary",pid);
    configure(main,side,primary.size.width,0,0,0,@"primary-restored",pid);
    v=nil;tick(1.8);observe(@"released",pid);return 0;
}}
