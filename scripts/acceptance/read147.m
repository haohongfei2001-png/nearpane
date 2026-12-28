#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
id get(AXUIElementRef o,NSString*k){CFTypeRef v=NULL;if(!o||AXUIElementCopyAttributeValue(o,(__bridge CFStringRef)k,&v))return nil;return CFBridgingRelease(v);}
int main(int argc,char **argv){@autoreleasepool{
 if(argc!=3)return 2;
 int pid=atoi(argv[1]);NSRunningApplication*a=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
 if(![a.bundleIdentifier isEqual:@"local.qa.witness147"])return 3;
 AXUIElementRef root=AXUIElementCreateApplication(pid);
 for(id c in get(root,@"AXWindows")){
  AXUIElementRef w=(__bridge AXUIElementRef)c;
  NSString*name=get(w,@"AXTitle");id state=get(w,@"AXMinimized");
  if([name isEqual:@"147 Control"]||[name isEqual:@"147 Document"])printf("%s minimized=%d\n",name.UTF8String,state?[state boolValue]:-1);
 }return 0;
}}
