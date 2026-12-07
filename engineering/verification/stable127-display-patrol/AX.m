#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
static id att(AXUIElementRef e,CFStringRef k){CFTypeRef v=NULL;return AXUIElementCopyAttributeValue(e,k,&v)==0?CFBridgingRelease(v):nil;}
static NSArray *kids(AXUIElementRef e, CFStringRef key){id v=att(e,key);return [v isKindOfClass:NSArray.class]?v:@[];}
static void emit(id v){NSData *d=[NSJSONSerialization dataWithJSONObject:v options:0 error:nil];fwrite(d.bytes,1,d.length,stdout);puts("");}
static NSMutableArray *rows; static NSString *wanted; static AXUIElementRef found; static NSUInteger maxNodes=1800;
static void walk(AXUIElementRef e, int level){if(level>22||rows.count>=maxNodes)return;
 NSString *role=att(e,kAXRoleAttribute)?:@"", *ident=att(e,kAXIdentifierAttribute)?:@"", *title=att(e,kAXTitleAttribute)?:@"",*desc=att(e,kAXDescriptionAttribute)?:@"";
 id val=att(e,kAXValueAttribute), en=att(e,kAXEnabledAttribute); CFArrayRef act=NULL; AXUIElementCopyActionNames(e,&act);
 NSMutableDictionary *r=[@{@"role":role,@"id":ident,@"title":title,@"desc":desc,@"depth":@(level),@"actions":CFBridgingRelease(act)?:@[]} mutableCopy];
 if(en)r[@"enabled"]=en;if([val isKindOfClass:NSString.class])r[@"value"]=[val substringToIndex:MIN(600,[val length])];if([val isKindOfClass:NSNumber.class])r[@"value"]=val;
 if([role isEqual:@"AXTextArea"]||[role isEqual:@"AXTextField"]){
        id range=att(e,kAXSelectedTextRangeAttribute);CFRange selected;
        if(range&&CFGetTypeID((__bridge CFTypeRef)range)==AXValueGetTypeID()&&AXValueGetValue((__bridge AXValueRef)range,kAXValueCFRangeType,&selected))r[@"selection"]=@[@(selected.location),@(selected.length)];
        if([val isKindOfClass:NSString.class])r[@"utf16Length"]=@([val length]);
        id t=att(e,kAXSelectedTextAttribute);if([t isKindOfClass:NSString.class])r[@"selectedText"]=[t substringToIndex:MIN(100,[t length])];
    }
    if([role isEqual:@"AXWindow"]){id mini=att(e,kAXMinimizedAttribute);if(mini)r[@"minimized"]=mini;}
    id sub=att(e,kAXSubroleAttribute);if(sub)r[@"subrole"]=sub;
    [rows addObject:r]; if(!found && wanted.length && ([ident isEqual:wanted]||[title isEqual:wanted]||[desc isEqual:wanted]||[sub isEqual:wanted]))found=(AXUIElementRef)CFRetain(e);
 for(id c in kids(e,kAXChildrenAttribute))walk((__bridge AXUIElementRef)c,level+1);
}
int main(int argc,const char **argv){@autoreleasepool{
 NSArray *args=NSProcessInfo.processInfo.arguments;NSString *cmd=argc>1?args[1]:@"probe";
 if([cmd isEqual:@"probe"]){NSMutableDictionary *ae=[NSMutableDictionary new];
 for(NSString *bid in @[@"com.apple.finder",@"com.apple.systemevents",@"com.apple.Safari",@"com.google.Chrome",@"com.apple.Music"]){NSAppleEventDescriptor *t=[NSAppleEventDescriptor descriptorWithBundleIdentifier:bid];ae[bid]=@(AEDeterminePermissionToAutomateTarget(t.aeDesc,typeWildCard,typeWildCard,false));}
 emit(@{@"ax":@(AXIsProcessTrusted()),@"screen":@(CGPreflightScreenCaptureAccess()),@"appleEvents":ae,@"locked":((__bridge_transfer NSDictionary*)CGSessionCopyCurrentDictionary())[@"CGSSessionScreenIsLocked"]?:@NO});return 0;}
 NSArray *apps=[NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.holdsnow.nearpane.alpha"];if(apps.count!=1)return 3;
 NSRunningApplication *a=apps[0]; if(![a.bundleURL.path isEqual:@"/Applications/Nearpane.app"])return 4;
 AXUIElementRef app=AXUIElementCreateApplication(a.processIdentifier); AXUIElementSetMessagingTimeout(app,2);rows=[NSMutableArray new];if(argc>2)wanted=args[2];
 NSArray *ws=kids(app,kAXWindowsAttribute);
 if(wanted.length && ([cmd isEqual:@"focus"] || [wanted hasPrefix:@"task-board-toggle-"])){
     for(id w in ws)if([att((__bridge AXUIElementRef)w,kAXIdentifierAttribute) isEqual:@"nearpane-main-window"])walk((__bridge AXUIElementRef)w,0);
 }
 for(id w in ws)walk((__bridge AXUIElementRef)w,0);
 if([cmd isEqual:@"focused"]){id e=att(app,kAXFocusedUIElementAttribute);if(!e)return 8;
 emit(@{@"id":att((__bridge AXUIElementRef)e,kAXIdentifierAttribute)?:@"",@"role":att((__bridge AXUIElementRef)e,kAXRoleAttribute)?:@""});return 0;}
 for(id key in @[@"AXMenuBar",@"AXExtrasMenuBar"]){id m=att(app,(__bridge CFStringRef)key); if(m)walk((__bridge AXUIElementRef)m,0);}
 if([cmd isEqual:@"tree"]){emit(rows);return rows.count?0:5;} if(!found)return 7;
 if([cmd isEqual:@"menu"]){return AXUIElementPerformAction(found,kAXShowMenuAction)!=0;}
 if([cmd isEqual:@"focus"]){[a activateWithOptions:0];return AXUIElementSetAttributeValue(found,kAXFocusedAttribute,kCFBooleanTrue)!=0;}
 if([cmd isEqual:@"point"]||[cmd isEqual:@"click"]){
    CGPoint pt;CGSize size;id pos=att(found,kAXPositionAttribute),dim=att(found,kAXSizeAttribute);
    if(!pos||!dim||!AXValueGetValue((__bridge AXValueRef)pos,kAXValueCGPointType,&pt)||!AXValueGetValue((__bridge AXValueRef)dim,kAXValueCGSizeType,&size))return 5;
    if([cmd isEqual:@"click"]){
        CGPoint point=CGPointMake(pt.x+([wanted isEqual:@"np.feedback.open"] ? size.width*0.30 : size.width*0.5),pt.y+size.height*0.5);
        AXUIElementRef hit=NULL;if(AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),point.x,point.y,&hit)!=0)return 10;
        BOOL matches=NO;id node=CFBridgingRelease(hit);
        for(int i=0;node&&i<8;i++){
            if(CFEqual((__bridge CFTypeRef)node,found)){matches=YES;break;}
            node=att((__bridge AXUIElementRef)node,kAXParentAttribute);
        }
        if(!matches)return 11;
        for(int i=0;i<2;i++){CGEventRef ev=CGEventCreateMouseEvent(NULL,i?kCGEventLeftMouseUp:kCGEventLeftMouseDown,point,kCGMouseButtonLeft);CGEventPost(kCGHIDEventTap,ev);CFRelease(ev);usleep(40000);}
    }
    emit(@{@"x":@(pt.x),@"y":@(pt.y),@"w":@(size.width),@"h":@(size.height)});return 0;}
 if([cmd isEqual:@"confirm"]){return AXUIElementPerformAction(found,kAXConfirmAction)!=0;}
 if([cmd isEqual:@"press"]){AXError err=AXUIElementPerformAction(found,kAXPressAction);emit(@{@"axerr":@(err)});return err!=0;}
 if([cmd isEqual:@"value"]&&argc==4){return AXUIElementSetAttributeValue(found,kAXValueAttribute,(__bridge CFStringRef)args[3])!=0;}return 9;
}}
