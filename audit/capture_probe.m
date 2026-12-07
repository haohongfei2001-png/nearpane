#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
static void json(id v){NSData*d=[NSJSONSerialization dataWithJSONObject:v options:0 error:NULL];fwrite(d.bytes,1,d.length,stdout);puts("");}
int main(int argc,char **argv){@autoreleasepool{
    if(argc<2)return 2;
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
