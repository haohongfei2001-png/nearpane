#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
static void json(id v){NSData*d=[NSJSONSerialization dataWithJSONObject:v options:0 error:NULL];fwrite(d.bytes,1,d.length,stdout);puts("");}
static id readAX(AXUIElementRef x,NSString *name){CFTypeRef result=NULL;
    if(AXUIElementCopyAttributeValue(x,(__bridge CFStringRef)name,&result)!=kAXErrorSuccess||!result)return nil;
    return CFBridgingRelease(result);
}
static NSArray *menuMatches(NSArray *seeds,NSString *role,NSArray *labels){
    NSMutableArray *queue=[seeds mutableCopy],*matches=[NSMutableArray new];NSMutableSet *seen=[NSMutableSet new];
    for(NSUInteger i=0;i<queue.count&&seen.count<300;i++){id v=queue[i];if([seen containsObject:v])continue;
        [seen addObject:v];AXUIElementRef n=(__bridge AXUIElementRef)v;
        if([readAX(n,@"AXRole") isEqual:role]){
            for(NSString *name in @[@"AXTitle",@"AXDescription",@"AXHelp"]){id label=readAX(n,name);
                if(label&&[labels containsObject:label]){[matches addObject:v];break;}}
        }
        id kids=readAX(n,@"AXChildren");if([kids isKindOfClass:NSArray.class])[queue addObjectsFromArray:kids];
    }
    return matches;
}
int main(int argc,char **argv){@autoreleasepool{
    if(argc<2)return 2;
    if(!strcmp(argv[1],"quitOwned")&&argc==4){
        NSRunningApplication *p=[NSRunningApplication runningApplicationWithProcessIdentifier:atoi(argv[2])];
        NSString *target=[@(argv[3]) stringByResolvingSymlinksInPath];
        BOOL match=p&&[p.bundleURL.path.stringByResolvingSymlinksInPath isEqual:target];
        json(@{@"sameBundle":@(match),@"requested":@(match && [p terminate])});return 0;
    }
    if(!strcmp(argv[1],"openManager")&&argc==3){
        AXUIElementRef owner=AXUIElementCreateApplication(atoi(argv[2]));AXUIElementSetMessagingTimeout(owner,.6);
        id bar=readAX(owner,@"AXExtrasMenuBar");NSArray *buttons=menuMatches(bar?@[bar]:@[],@"AXMenuBarItem",@[@"Nearpane"]);
        if(!buttons.count)buttons=menuMatches(bar?@[bar]:@[],@"AXButton",@[@"Nearpane"]);
        NSMutableDictionary *r=[@{@"matchingStatusItems":@(buttons.count)} mutableCopy];
        if(buttons.count==1){
            AXUIElementRef button=(__bridge AXUIElementRef)buttons[0];
            r[@"statusDispatch"]=@(AXUIElementPerformAction(button,kAXPressAction));
            for(int i=0;i<8;i++){[NSThread sleepForTimeInterval:.15];
                NSArray *menu=menuMatches(@[buttons[0],bar],@"AXMenuItem",@[@"打开 Nearpane"]);
                if(menu.count==1){r[@"openDispatch"]=@(AXUIElementPerformAction((__bridge AXUIElementRef)menu[0],kAXPressAction));break;}
            }
        }
        json(r);CFRelease(owner);return 0;
    }
    if(!strcmp(argv[1],"supportPath")) {
        NSURL *u=[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
        json(@{@"support":u.URLByResolvingSymlinksInPath.path});return 0;
    }
    if(!strcmp(argv[1],"windows")){
        NSMutableArray *r=[NSMutableArray new];NSMutableArray *displays=[NSMutableArray new];
        NSArray *arr=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly,kCGNullWindowID));
        for(NSDictionary*x in arr){NSDictionary *b=x[(__bridge NSString*)kCGWindowBounds];
            if(!b)continue;[r addObject:@{@"pid":x[(__bridge NSString*)kCGWindowOwnerPID]?:@0,@"id":x[(__bridge NSString*)kCGWindowNumber]?:@0,
                @"bounds":b,@"layer":x[(__bridge NSString*)kCGWindowLayer]?:@0}];}
        CGDirectDisplayID list[32];uint32_t n=0;CGGetActiveDisplayList(32,list,&n);
        for(uint32_t i=0;i<n;i++){CGRect b=CGDisplayBounds(list[i]); [displays addObject:@{@"id":@(list[i]),@"bounds":@[@(b.origin.x),@(b.origin.y),@(b.size.width),@(b.size.height)],
            @"pixels":@[@(CGDisplayPixelsWide(list[i])),@(CGDisplayPixelsHigh(list[i]))]}];}
        json(@{@"windows":r,@"displays":displays});return 0;
    }
    if(!strcmp(argv[1],"image") && (argc==3 || argc==7)){
        NSURL *url=[NSURL fileURLWithPath:@(argv[2])];CGImageSourceRef src=CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
        if(!src)return 3;CGImageRef img=CGImageSourceCreateImageAtIndex(src,0,NULL);CFRelease(src);if(!img)return 3;
        size_t w=CGImageGetWidth(img),h=CGImageGetHeight(img);
        if(argc==7){ // Normalized crop supplied in CGImage's top-left pixel space.
            double x=atof(argv[3]),y=atof(argv[4]),dx=atof(argv[5]),dy=atof(argv[6]);
            CGImageRef crop=CGImageCreateWithImageInRect(img,CGRectMake(x*w,y*h,dx*w,dy*h));CGImageRelease(img);img=crop;if(!img)return 3;
        }
        unsigned char pix[96*96*4]={0};CGColorSpaceRef cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef ctx=CGBitmapContextCreate(pix,96,96,8,384,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);CGColorSpaceRelease(cs);if(!ctx)return 3;
        CGContextDrawImage(ctx,CGRectMake(0,0,96,96),img);CGContextRelease(ctx);CGImageRelease(img);
        int red=0,blue=0,green=0;for(int i=0;i<96*96;i++){unsigned char *p=pix+4*i;if(p[3]<180)continue;
            if(p[0]>120&&p[0]>p[2]*1.40&&p[0]>p[1]*1.45)red++;
            if(p[2]>95&&p[2]>p[0]*1.5&&p[2]>p[1]*1.05)blue++;
            if(p[1]>90&&p[1]>p[0]*1.5&&p[1]>p[2]*1.1)green++;}
        json(@{@"width":@(w),@"height":@(h),@"redFraction":@(red/(96.*96)),@"blueFraction":@(blue/(96.*96)),@"greenFraction":@(green/(96.*96))});return 0;
    }
    return 2;
}}
