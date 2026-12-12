// Native comparison with Apple's real TextEdit and disposable plain-text documents.
static id referenceText(id box,int depth){
 if(!box||depth>12)return nil;AXUIElementRef e=(__bridge AXUIElementRef)box;if([scalar(attr(e,@"AXRole"))isEqual:@"AXTextArea"])return box;
 for(id child in attr(e,@"AXChildren")){id editor=referenceText(child,depth+1);if(editor)return editor;}return nil;
}
static id textEditWindow(NSString *name){
 for(id box in attr(root,@"AXWindows"))if([scalar(attr((__bridge AXUIElementRef)box,@"AXTitle"))containsString:name])return box;
 return nil;
}
static void referenceFrame(id window,CGPoint p,CGSize s){
 if(!window)return;AXUIElementRef w=(__bridge AXUIElementRef)window;
 AXValueRef size=AXValueCreate(kAXValueCGSizeType,&s),pos=AXValueCreate(kAXValueCGPointType,&p);
 AXUIElementSetAttributeValue(w,kAXSizeAttribute,size);AXUIElementSetAttributeValue(w,kAXPositionAttribute,pos);CFRelease(size);CFRelease(pos);
}
static BOOL clickReference(id box,NSString *title){
 if(!box)return NO;AXUIElementRef ed=(__bridge AXUIElementRef)box;id p=attr(ed,@"AXPosition"),s=attr(ed,@"AXSize");CGPoint o;CGSize z;
 if(!p||!s||!AXValueGetValue((__bridge AXValueRef)p,kAXValueCGPointType,&o)||!AXValueGetValue((__bridge AXValueRef)s,kAXValueCGSizeType,&z)||z.width<20||z.height<10)return NO;
 CGPoint c=CGPointMake(o.x+MIN(60,z.width/2),o.y+MIN(24,z.height/2));
 AXUIElementRef sys=AXUIElementCreateSystemWide(),hit=NULL;AXError rc=AXUIElementCopyElementAtPosition(sys,c.x,c.y,&hit);CFRelease(sys);
 if(rc!=kAXErrorSuccess||!hit)return NO;id b=CFBridgingRelease(hit);pid_t pid=0;AXUIElementGetPid((__bridge AXUIElementRef)b,&pid);BOOL matched=NO;NSString *win=@"";
 for(int n=0;b&&n<10;n++){AXUIElementRef v=(__bridge AXUIElementRef)b;if(CFEqual(v,ed))matched=YES;
     if([scalar(attr(v,@"AXRole"))isEqual:@"AXWindow"]){win=scalar(attr(v,@"AXTitle"));break;}b=attr(v,@"AXParent");}
 if(!matched||pid!=app.processIdentifier||![win containsString:title]){logEvent(@"textEditHitUnavailable",@{@"expected":title,@"hitWindow":win,@"pid":@(pid),@"matchedEditor":@(matched)});return NO;}
 CGEventType types[]={kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp};for(int i=0;i<3;i++){
    CGEventRef ev=CGEventCreateMouseEvent(NULL,types[i],c,kCGMouseButtonLeft);if(i)CGEventSetIntegerValueField(ev,kCGMouseEventClickState,1);CGEventPost(kCGHIDEventTap,ev);CFRelease(ev);waitMS(45);}
 waitMS(330);logEvent(@"textEditClick",@{@"window":win,@"postPoint":@[@(c.x),@(c.y)],@"verifiedHitEditor":@(matched)});return YES;
}
static void referenceTextEdit(void){
 NSString *tmp=[NSProcessInfo.processInfo.environment[@"RUNNER_TEMP"] stringByAppendingPathComponent:[NSString stringWithFormat:@"a8-ime-reference-%d",getpid()]];
 if(!tmp.length)return;
 [NSFileManager.defaultManager createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil error:nil];
 NSArray *names=@[@"A8-Pinyin-A",@"A8-Pinyin-B"];for(NSString *name in names){
    NSString *p=[tmp stringByAppendingPathComponent:[name stringByAppendingString:@".txt"]];
    [@"A8。\n" writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:nil];run(@"/usr/bin/open",@[@"-a",@"TextEdit",p]);waitMS(550);}
 NSRunningApplication *subject=app,*te=[NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.TextEdit"].firstObject;
 if(!te){logEvent(@"referenceBlocked",@{@"reason":@"TextEdit did not open"});return;}
 AXUIElementRef nearRoot=root;app=te;root=AXUIElementCreateApplication(te.processIdentifier);AXUIElementSetMessagingTimeout(root,0.9);waitMS(450);
 id first=nil,second=nil;
 for (int attempt=0;attempt<18;attempt++){
    first=textEditWindow(names[0]);second=textEditWindow(names[1]);
    if(first&&second&&!CFEqual((__bridge CFTypeRef)first,(__bridge CFTypeRef)second))break;
    if(attempt==5||attempt==11){
       NSString *missing=!first?names[0]:names[1];
       NSString *path=[tmp stringByAppendingPathComponent:[missing stringByAppendingString:@".txt"]];
       logEvent(@"referenceWindowRetry",@{@"document":missing,@"attempt":@(attempt)});
       run(@"/usr/bin/open",@[@"-a",@"TextEdit",path]);
    }
    waitMS(300);
 }
 if(first&&second&&!CFEqual((__bridge CFTypeRef)first,(__bridge CFTypeRef)second)){
   referenceFrame(first,CGPointMake(14,50),CGSizeMake(460,265));referenceFrame(second,CGPointMake(14,385),CGSizeMake(460,265));waitMS(400);
   for(NSString *mode in @[@"space",@"switch",@"switch",@"same-window-search",@"same-window-search"]){@autoreleasepool{
      [te activateWithOptions:NSApplicationActivateIgnoringOtherApps];
      AXError raised=AXUIElementPerformAction((__bridge AXUIElementRef)first,kAXRaiseAction);
      waitMS(300);
      logEvent(@"textEditReferenceSetup",@{@"raise":@(raised),@"frontPID":@(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier),@"targetPID":@(te.processIdentifier)});
      id a=referenceText(first,0),b=referenceText(second,0);if(!a||!b||!clickReference(a,names[0])){logEvent(@"referenceBlocked",@{@"reason":@"TextEdit editor window was not a verified pointer target"});shot(@"textedit-reference-covered");break;}
      id findBox=nil;
      if([mode isEqual:@"same-window-search"]){
          if(!front())break;
          run(@"/usr/bin/osascript",@[@"-e",@"tell application \"System Events\" to keystroke \"f\" using command down"]);
          waitMS(450);
          findBox=attr(root,@"AXFocusedUIElement");
          NSString *role=findBox?scalar(attr((__bridge AXUIElementRef)findBox,@"AXRole")):@"";
          if(![role isEqual:@"AXTextField"] && ![role isEqual:@"AXComboBox"]){
              logEvent(@"referenceBlocked",@{@"reason":@"TextEdit Find field not focused",@"role":role});
              shot(@"textedit-find-unavailable");break;
          }
          if(!clickReference(findBox,names[0])||!clickReference(a,names[0]))break;
      }
      AXUIElementRef ae=(__bridge AXUIElementRef)a;NSString *before=attr(ae,@"AXValue");if(![before isKindOfClass:NSString.class])break;
      CFRange end=CFRangeMake(before.length,0);AXValueRef caret=AXValueCreate(kAXValueCFRangeType,&end);AXUIElementSetAttributeValue(ae,kAXSelectedTextRangeAttribute,caret);CFRelease(caret);
      if(![currentIME()isEqual:imeID(chosen)]){TISSelectInputSource(chosen);waitMS(400);}
      int codes[]={45,34,4,0,31};BOOL typed=YES;for(int i=0;i<5;i++)if(!keyDownUp(codes[i])){typed=NO;break;}
      if(!typed){logEvent(@"referenceBlocked",@{@"reason":@"TextEdit target lost front/source"});break;}
      waitMS(400);NSString *during=attr(ae,@"AXValue");NSString *tag=[NSString stringWithFormat:@"textedit-%@-%lu",mode,(unsigned long)before.length];
      shot([tag stringByAppendingString:@"-composition"]);
      BOOL performed=NO;
      if(findBox){
          BOOL clicked=clickReference(findBox,names[0]);
          id focused=attr(root,@"AXFocusedUIElement");
          BOOL inField=clicked && focused && CFEqual((__bridge CFTypeRef)focused,(__bridge CFTypeRef)findBox);
          NSString *blur=attr(ae,@"AXValue");
          logEvent(@"textEditSameWindowBlur",@{@"searchFocused":@(inField),@"duringBlurSuffix":suffixFrom(before,blur ?: @"")});
          shot([tag stringByAppendingString:@"-blur"]);
          performed=inField && clickReference(a,names[0]);
      }else if([mode isEqual:@"space"])performed=keyDownUp(49);
      else performed=clickReference(b,names[1]) && clickReference(a,names[0]);
      waitMS(350);
      NSString *after=attr(ae,@"AXValue");shot([tag stringByAppendingString:@"-result"]);
      logEvent(@"textEditReference",@{@"mode":mode,@"verifiedGesture":@(performed),@"source":currentIME(),@"beforeLength":@(before.length),@"during":suffixFrom(before,during ?: @""),@"after":suffixFrom(before,after ?: @"")});
   }}
 }else logEvent(@"referenceBlocked",@{@"reason":@"two distinct native TextEdit windows were unavailable",@"first":@(first!=nil),@"second":@(second!=nil)});
 CFRelease(root);root=nearRoot;app=subject;
}
