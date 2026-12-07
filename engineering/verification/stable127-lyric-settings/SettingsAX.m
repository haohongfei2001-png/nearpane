#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

static id attribute(AXUIElementRef e,CFStringRef key){
    CFTypeRef v=NULL;
    return AXUIElementCopyAttributeValue(e,key,&v)==kAXErrorSuccess?CFBridgingRelease(v):nil;
}
static void emit(id data){
    NSData *d=[NSJSONSerialization dataWithJSONObject:data options:0 error:nil];
    fwrite(d.bytes,1,d.length,stdout);putchar('\n');
}
int main(int argc,char **argv){@autoreleasepool{
    if(argc<2||geteuid()==0)return 2;
    NSString *verb=@(argv[1]);
    if([verb isEqual:@"probe"]){
        NSDictionary *session=CFBridgingRelease(CGSessionCopyCurrentDictionary());
        emit(@{@"ax":@(AXIsProcessTrusted()),@"locked":session[@"CGSSessionScreenIsLocked"]?:@NO});return 0;
    }
    NSString *wanted=argc>2?@(argv[2]):nil;
    int pid=[NSProcessInfo.processInfo.environment[@"NP127_EXPECTED_HOST"] intValue];
    NSRunningApplication *host=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if(pid<=0||![host.executableURL.path isEqual:@"/Applications/Nearpane.app/Contents/MacOS/NearpaneHost"]||!AXIsProcessTrusted())return 3;
    AXUIElementRef app=AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app,0.5);
    NSMutableArray *roots=[NSMutableArray array],*rows=[NSMutableArray array];
    id focus=attribute(app,kAXFocusedUIElementAttribute);
    if(focus){
        id node=focus;
        for(int i=0;node&&i<7;i++){
            AXUIElementRef ref=(__bridge AXUIElementRef)node;
            if([attribute(ref,kAXRoleAttribute)isEqual:@"AXMenu"]){[roots addObject:node];break;}
            node=attribute(ref,kAXParentAttribute);
        }
    }
    id windows=attribute(app,kAXWindowsAttribute);
    if([windows isKindOfClass:NSArray.class])[roots addObjectsFromArray:windows];
    if([wanted isEqual:@"openMainWindow"]){id menu=attribute(app,CFSTR("AXExtrasMenuBar"));if(menu)[roots addObject:menu];}
    NSMutableSet *seen=[NSMutableSet set];NSUInteger index=0;
    BOOL isMenu=[verb isEqual:@"choose"];
    while(index<roots.count && index<550){
        id node=roots[index++];if([seen containsObject:node])continue;[seen addObject:node];
        AXUIElementRef e=(__bridge AXUIElementRef)node;
        NSString *identifier=attribute(e,kAXIdentifierAttribute)?:@"";
        NSString *role=attribute(e,kAXRoleAttribute)?:@"";
        NSString *title=attribute(e,kAXTitleAttribute)?:@"";
        NSString *desc=attribute(e,kAXDescriptionAttribute)?:@"";
        if(wanted&&(!isMenu||[role isEqual:@"AXMenuItem"])&&([wanted isEqual:identifier]||[wanted isEqual:title]||[wanted isEqual:desc])){
            AXError result=AXUIElementPerformAction(e,kAXPressAction);emit(@{@"axerr":@(result),@"role":role,@"id":identifier});CFRelease(app);return result?6:0;
        }
        if([verb isEqual:@"tree"]){
            NSMutableDictionary *row=[@{@"role":role,@"id":identifier,@"desc":desc,@"title":title} mutableCopy];
            if([role isEqual:@"AXMenuItem"]||[role isEqual:@"AXRadioButton"]||[role isEqual:@"AXCheckBox"]||[role isEqual:@"AXPopUpButton"]||[identifier hasPrefix:@"nearpane-lyrics"]||[identifier hasPrefix:@"module-enabled-"]){
                id value=attribute(e,kAXValueAttribute);if([value isKindOfClass:NSString.class]||[value isKindOfClass:NSNumber.class])row[@"value"]=value;
            }
            [rows addObject:row];
        }
        id children=attribute(e,kAXChildrenAttribute);
        if([children isKindOfClass:NSArray.class]&&roots.count<750)[roots addObjectsFromArray:children];
    }
    CFRelease(app);if([verb isEqual:@"tree"]){emit(rows);return 0;}return 7;
}}
