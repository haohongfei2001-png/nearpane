#!/bin/bash
# Companion to occlusion-corroborate.sh: check two non-task destinations without invoking a system permission dialog.
set -eu
: "${APP:?}" "${OUT:?}"
[[ ${GITHUB_ACTIONS:-} == true && $(uname -s) == Darwin ]]
dir=$(cd "$(dirname "$0")" && pwd -P); mkdir -p "$OUT"
APP=$(cd "$APP" && pwd -P); OUT=$(cd "$OUT" && pwd -P); export APP OUT
temp=$(mktemp -d); trap 'rm -rf "$temp"' EXIT
python3 - "$dir/ui.sh" "$temp/core.m" <<'PY'
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text().split("<<'OBJC'\n",1)[1].split("\nOBJC\n",1)[0];Path(sys.argv[2]).write_text(s)
PY
cat > "$temp/others.m" <<'OBJC'
#define main first_pass_main
#include "core.m"
#undef main
static BOOL existsID(NSString *ident){inventory();return elements[ident]!=nil;}
static void visit(NSString *ident){if(existsID(ident)){press(ident);waitMS(220);}}
static BOOL examine(NSString *identifier,NSString *tag){
    inventory();AXUIElementRef intended=(__bridge AXUIElementRef)elements[identifier];
    if(!intended){logEvent(@"missing",@{@"target":identifier});return NO;}
    id p=attr(intended,@"AXPosition"),s=attr(intended,@"AXSize");CGPoint origin;CGSize size;
    if(!p||!s||CFGetTypeID((__bridge CFTypeRef)p)!=AXValueGetTypeID()||CFGetTypeID((__bridge CFTypeRef)s)!=AXValueGetTypeID()||
       !AXValueGetValue((__bridge AXValueRef)p,kAXValueCGPointType,&origin)||!AXValueGetValue((__bridge AXValueRef)s,kAXValueCGSizeType,&size))return NO;
    CGPoint point=CGPointMake(origin.x+size.width/2,origin.y+size.height/2);
    AXUIElementRef system=AXUIElementCreateSystemWide(),hit=NULL;
    AXError rc=AXUIElementCopyElementAtPosition(system,point.x,point.y,&hit);CFRelease(system);
    NSMutableArray *chain=[NSMutableArray new];BOOL matched=NO;pid_t owner=0;
    if(rc==kAXErrorSuccess&&hit){id cur=CFBridgingRelease(hit);AXUIElementGetPid((__bridge AXUIElementRef)cur,&owner);
      for(int i=0;i<12&&cur;i++){AXUIElementRef e=(__bridge AXUIElementRef)cur;
        NSString *ident=scalar(attr(e,@"AXIdentifier"));if(CFEqual(e,intended)||[ident isEqual:identifier])matched=YES;
        [chain addObject:@{@"id":ident,@"role":scalar(attr(e,@"AXRole")),@"label":scalar(attr(e,@"AXDescription")),@"title":scalar(attr(e,@"AXTitle"))}];cur=attr(e,@"AXParent");}}
    NSMutableArray *stack=[NSMutableArray new];for(NSDictionary *r in winList()){
      CGRect rect;if(CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)r[@"bounds"],&rect)&&CGRectContainsPoint(rect,point))[stack addObject:r];}
    logEvent(@"targetHit",@{@"tag":tag,@"target":identifier,@"targetBounds":@[@(origin.x),@(origin.y),@(size.width),@(size.height)],
      @"point":@[@(point.x),@(point.y)],@"axStatus":@(rc),@"hitOwnerPID":@(owner),@"matched":@(matched),@"hitChain":chain,@"frontToBackCandidateWindows":stack});
    snap(tag,YES);return YES;
}
static void checkPages(NSString *tag){
    visit(@"main-nav-settings");visit(@"settings-nav-permissions");
    examine(@"settings-permission-accessibility-action",[@"permission-" stringByAppendingString:tag]);
    visit(@"main-nav-library");visit(@"settings-nav-fileArchive");
    examine(@"archive-file-settings",[@"file-settings-" stringByAppendingString:tag]);
}
int main(void){@autoreleasepool{
    out=NSProcessInfo.processInfo.environment[@"OUT"];NSString *path=NSProcessInfo.processInfo.environment[@"APP"];
    NSString *lp=[out stringByAppendingPathComponent:@"controls-hit.jsonl"];[NSFileManager.defaultManager createFileAtPath:lp contents:nil attributes:nil];logFile=[NSFileHandle fileHandleForWritingAtPath:lp];
    for(NSRunningApplication *p in NSWorkspace.sharedWorkspace.runningApplications)if([[p.bundleURL.path stringByResolvingSymlinksInPath] isEqual:path]){app=p;break;}
    if(!app||!AXIsProcessTrusted()){logEvent(@"blocked",@{@"pid":@(app.processIdentifier),@"ax":@(AXIsProcessTrusted())});return 77;}
    root=AXUIElementCreateApplication(app.processIdentifier);AXUIElementSetMessagingTimeout(root,1);
    run(@"/usr/bin/open",@[path]);waitMS(900);visit(@"product-permission-guidance-close");
    visit(@"main-nav-modules");NSString *fid=@"module-enabled-com.holdsnow.nearpane.files";inventory();AXUIElementRef f=(__bridge AXUIElementRef)elements[fid];if(f&&[scalar(attr(f,@"AXValue")) isEqual:@"0"]){visit(fid);waitMS(400);}
    NSString *memo=@"nearpane-domain-com.holdsnow.nearpane.memo", *workspace=@"nearpane-domain-workspace-com.holdsnow.nearpane.memo";
    if(!existsID(workspace)){if(!existsID(memo))visit(@"nearpane-domain-more");visit(memo);}
    checkPages(@"expanded");
    if(existsID(workspace))visit(memo);checkPages(@"buttons-only");
    CFRelease(root);return 0;
}}
OBJC
/usr/bin/xcrun clang -O1 -fobjc-arc -framework AppKit -framework ApplicationServices "$temp/others.m" -o "$temp/others"
"$temp/others"
