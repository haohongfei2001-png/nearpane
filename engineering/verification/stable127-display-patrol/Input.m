#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <ApplicationServices/ApplicationServices.h>
static void event(pid_t pid,CGKeyCode key,CGEventFlags flags,NSString *s){for(int i=0;i<2;i++){CGEventRef e=CGEventCreateKeyboardEvent(NULL,key,!i); CGEventSetFlags(e,flags);if(s){UniChar buf[128];NSUInteger n=MIN(s.length,128);[s getCharacters:buf range:NSMakeRange(0,n)];CGEventKeyboardSetUnicodeString(e,n,buf);}CGEventPostToPid(pid,e);CFRelease(e);usleep(18000);}}
int main(int argc,char **argv){@autoreleasepool{NSArray *args=NSProcessInfo.processInfo.arguments; if(argc<2)return 2;
 if([args[1] isEqual:@"sources"]||[args[1] isEqual:@"source"]){ TISInputSourceRef current=TISCopyCurrentKeyboardInputSource(); NSLog(@"current %@",TISGetInputSourceProperty(current,kTISPropertyInputSourceID)); CFArrayRef sources=TISCreateInputSourceList(NULL,false); for(id item in (__bridge NSArray*)sources){TISInputSourceRef src=(__bridge TISInputSourceRef)item; NSString *k=(__bridge NSString*)TISGetInputSourceProperty(src,kTISPropertyInputSourceID);if([args[1] isEqual:@"sources"]){puts(k.UTF8String);}else if(argc==3&&[args[2] isEqual:k])return TISSelectInputSource(src);}return argc==2?0:3;}
 if(argc<4)return 1;pid_t pid=[args[1] intValue];NSRunningApplication *a=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];if(![a.bundleURL.path isEqual:@"/Applications/Nearpane.app"])return 3;
 if([args[2] isEqual:@"key"]){event(pid,[args[3] intValue],argc>4?[args[4] longLongValue]:0,nil);}
 if([args[2] isEqual:@"text"]){NSString *s=args[3];for(NSUInteger i=0;i<s.length;i+=64)event(pid,0,0,[s substringWithRange:NSMakeRange(i,MIN(64,s.length-i))]);}
 return 0;}}
