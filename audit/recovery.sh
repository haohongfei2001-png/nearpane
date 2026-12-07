#!/bin/bash
# Run on a disposable macOS GitHub runner after the previous host process has exited.
# APP=/absolute/path/Nearpane.app OUT=/absolute/evidence bash recovery.sh
set -euo pipefail
: "${APP:?}" "${OUT:?}" "${RUNNER_TEMP:?}"
[[ "$(uname -s)" == Darwin && "${GITHUB_ACTIONS:-}" == true ]]
APP=$(cd "$APP" && pwd -P)
mkdir -p "$OUT/recovery"
OUT=$(cd "$OUT/recovery" && pwd -P)
export APP OUT
work=$(mktemp -d "$RUNNER_TEMP/nearpane-recovery.XXXXXX")
private_dir="$work/profile"
mkdir -p "$private_dir/Library/Application Support"
private_dir=$(cd "$private_dir" && pwd -P)
support_dir="$private_dir/Library/Application Support"
probe="$work/ax"
cat > "$work/ax.m" <<'OBJC'
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <unistd.h>

static AXUIElementRef app;
static NSString *out;
static NSMutableArray *rows;
static NSMutableArray *refs;
static NSMutableSet *seen;
static id get(AXUIElementRef e, NSString *name) {
    CFTypeRef x = NULL;
    if (AXUIElementCopyAttributeValue(e, (__bridge CFStringRef)name, &x) != kAXErrorSuccess || !x) return nil;
    return CFBridgingRelease(x);
}
static NSString *str(id v) { return [v isKindOfClass:NSString.class] ? v : @""; }
static void visit(id ref, NSUInteger depth, int win) {
    if (!ref || depth>32 || seen.count>1000 || [seen containsObject:ref]) return;
    [seen addObject:ref];
    AXUIElementRef e=(__bridge AXUIElementRef)ref;
    NSString *name=str(get(e,@"AXTitle")), *desc=str(get(e,@"AXDescription")), *val=str(get(e,@"AXValue"));
    NSDictionary *row=@{@"role":str(get(e,@"AXRole")),@"id":str(get(e,@"AXIdentifier")),@"title":name,@"description":desc,@"value":val,@"window":@(win)};
    [rows addObject:row]; [refs addObject:ref];
    id kids=get(e,@"AXChildren");
    if([kids isKindOfClass:NSArray.class]) for(id child in kids) visit(child,depth+1,win);
}
static void inventory(void) {
    rows=[NSMutableArray new]; refs=[NSMutableArray new]; seen=[NSMutableSet new];
    int idx=0; for (id w in get(app,@"AXWindows")) visit(w,0,idx++);
}
static NSInteger match(NSString *key, int window, BOOL button) {
    for(NSUInteger i=0;i<rows.count;i++) {
        NSDictionary *r=rows[i];
        if(window>=0 && [r[@"window"] intValue]!=window) continue;
        if(button && ![r[@"role"] isEqual:@"AXButton"]) continue;
        for(NSString *k in @[@"id",@"title",@"description",@"value"])
            if([r[k] isEqual:key]) return i;
    }return -1;
}
static BOOL press(NSString *key,int window,BOOL button) {
    inventory(); NSInteger i=match(key,window,button);
    if(i<0)return NO;
    AXError rc=AXUIElementPerformAction((__bridge AXUIElementRef)refs[i],kAXPressAction);
    fprintf(stdout,"press %s, result %d\n",key.UTF8String,rc);
    [NSThread sleepForTimeInterval:0.65];
    return YES; // Callers independently read the postcondition.
}
static void save(NSString *file, id object) {
    NSData *d=[NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingPrettyPrinted error:nil];
    [d writeToFile:[out stringByAppendingPathComponent:file] atomically:YES];
}
static void snap(NSString *stage) {
    inventory(); save([stage stringByAppendingString:@"-ax.json"],rows);
    if(CGPreflightScreenCaptureAccess()) {
        NSTask *t=[NSTask new];t.executableURL=[NSURL fileURLWithPath:@"/usr/sbin/screencapture"];
        t.arguments=@[@"-x",[out stringByAppendingPathComponent:[stage stringByAppendingString:@".png"]]];
        [t launchAndReturnError:nil];if(t.running)[t waitUntilExit];
    }
}
static void reopen(NSString *path) {
    NSTask *t=[NSTask new];t.executableURL=[NSURL fileURLWithPath:@"/usr/bin/open"];t.arguments=@[path];
    if([t launchAndReturnError:nil]) [t waitUntilExit];[NSThread sleepForTimeInterval:1.2];
}
int main(int argc,char **argv){ @autoreleasepool {
    if(argc!=3)return 2;
    NSString *mode=@(argv[1]), *path=[NSProcessInfo.processInfo.environment[@"APP"] stringByResolvingSymlinksInPath];
    out=NSProcessInfo.processInfo.environment[@"OUT"];
    if([mode isEqual:@"support"]){
        NSString *s=[[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject.path stringByResolvingSymlinksInPath];
        printf("%s\n",s.UTF8String);return 0;
    }
    NSBundle *bundle=[NSBundle bundleWithPath:path];
    NSArray *running=[NSRunningApplication runningApplicationsWithBundleIdentifier:bundle.bundleIdentifier];
    if([mode isEqual:@"preflight"]){
        NSDictionary *info=@{@"ax":@(AXIsProcessTrusted()),@"screen":@(CGPreflightScreenCaptureAccess()),@"existingInstances":@(running.count),
            @"bundle":bundle.bundleIdentifier,@"version":[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"",
            @"build":[bundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"", @"os":NSProcessInfo.processInfo.operatingSystemVersionString};
        save(@"preflight.json",info); return running.count ? 5 : (AXIsProcessTrusted() ? 0 : 6);
    }
    pid_t pid=atoi(argv[2]);NSRunningApplication *host=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if(!host || ![host.bundleURL.path.stringByResolvingSymlinksInPath isEqual:path])return 4;
    if([mode isEqual:@"quit"]){return [host terminate]?0:5;}
    app=AXUIElementCreateApplication(pid);AXUIElementSetMessagingTimeout(app,1);
    reopen(path);
    for(int n=0;n<15;n++){inventory();if(match(@"main-nav-library",-1,NO)>=0)break;usleep(300000);}
    if(!press(@"main-nav-library",-1,NO)){snap([mode stringByAppendingString:@"-blocked-navigation"]);return 7;}
    if([mode isEqual:@"setup"]){
        if(match(@"settings-nav-tasksArchive",-1,NO)<0){
            if(!press(@"main-nav-modules",-1,NO))return 7;
            NSString *key=@"module-enabled-com.holdsnow.nearpane.tasks";
            inventory();NSInteger i=match(key,-1,NO);
            if(i>=0 && ![get((__bridge AXUIElementRef)refs[i],@"AXValue") boolValue])press(key,-1,NO);
            press(@"main-nav-library",-1,NO);
        }
        snap(@"setup");return 0;
    }
    NSMutableDictionary *result=[NSMutableDictionary new];
    NSString *errorTitle=@"暂时无法打开记事本", *restore=@"恢复最近保存的副本";
    for(NSString *page in @[@"memoArchive",@"tasksArchive"]){
        NSString *nav=[@"settings-nav-" stringByAppendingString:page];
        BOOL dispatched=press(nav,-1,NO);
        snap([NSString stringWithFormat:@"%@-%@",mode,page]);
        NSInteger anchor=match(nav,-1,NO);int w=anchor<0?-1:[rows[anchor][@"window"] intValue];
        BOOL witnessed=w>=0 && dispatched;
        result[page]=@{@"navigationDispatched":@(dispatched),@"windowFound":@(w>=0),
            @"showsUnreadable":@(witnessed && match(errorTitle,w,NO)>=0),
            @"recoveryButton":@(witnessed && match(restore,w,YES)>=0),
            @"showsMemoMarker":@(witnessed && match(@"巡检恢复正文 R8",w,NO)>=0),
            @"showsTaskMarker":@(witnessed && match(@"巡检恢复待办 R8",w,NO)>=0)};
    }
    if([mode isEqual:@"corrupt"]){
        NSString *key=@"nearpane-domain-com.holdsnow.nearpane.memo";
        inventory(); if(match(key,-1,NO)<0){press(@"np.sidebar.open.restore",-1,NO);inventory();}
        if(match(key,-1,NO)<0){press(@"nearpane-domain-more",-1,NO);inventory();}
        NSInteger i=match(key,-1,NO);int w=i<0?-1:[rows[i][@"window"] intValue];
        if(i>=0 && match(restore,w,YES)<0)press(key,w,NO);
        snap(@"corrupt-board-before");i=match(key,-1,NO);w=i<0?-1:[rows[i][@"window"] intValue];
        BOOL has=w>=0 && match(restore,w,YES)>=0;
        result[@"boardRecoveryButton"]=@(has);
        if(has){press(restore,w,YES);snap(@"board-after-recovery");}
    }
    save([mode stringByAppendingString:@"-observations.json"],result);
    CFRelease(app);return 0;
}}
OBJC
/usr/bin/xcrun clang -fobjc-arc -O1 -framework AppKit -framework ApplicationServices "$work/ax.m" -o "$probe"
if [[ "$(CFFIXED_USER_HOME="$private_dir" "$probe" support 0)" != "$support_dir" ]]; then
  echo 'Foundation support root is outside the isolated profile' > "$OUT/blocked.txt"; exit 0
fi
if ! "$probe" preflight 0; then
  echo 'External AX unavailable or another instance remains. See preflight.json.' > "$OUT/blocked.txt"; exit 0
fi
exe_name=$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$APP/Contents/Info.plist")
pid=""
stop_host() {
  if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
    "$probe" quit "$pid" || true
    for ((n=0;n<50;n++));do if ! kill -0 "$pid" 2>/dev/null;then break;fi;sleep .2;done
    if kill -0 "$pid" 2>/dev/null;then kill -TERM "$pid";fi
    wait "$pid" || true
  fi
  pid=""
}
trap stop_host EXIT
launch() {
  CFFIXED_USER_HOME="$private_dir" "$APP/Contents/MacOS/$exe_name" >>"$OUT/host.log" 2>&1 &
  pid=$!;sleep 3
}
run_stage() { if ! "$probe" "$1" "$pid"; then echo "Unverified stage: $1" >> "$OUT/blocked.txt";return 1; fi; }
launch
run_stage setup || exit 0
stop_host
python3 - "$support_dir" "$work" <<'PY'
from pathlib import Path
import json,sys,uuid
support,work=map(Path,sys.argv[1:])
index=list(support.rglob('profile-index.json'))
if len(index)==1:
    p=index[0]
    active=str(uuid.UUID(json.loads(p.read_text())['active']))
    d=p.parent/'generations'/active/'Nearpane'
elif not index and (support/'Nearpane').is_dir():
    d=support/'Nearpane'
else: raise SystemExit('Isolated active profile was not identified')
d=d.resolve()
if not d.is_relative_to(support.resolve()) or not d.is_dir(): raise SystemExit('Invalid isolated path')
note={'id':str(uuid.uuid4()),'kind':'note','body':'巡检恢复正文 R8','createdAt':800000000,'dateOrigin':'unknownLegacyDate'}
task={'id':str(uuid.uuid4()),'kind':'task','body':'巡检恢复待办 R8','createdAt':800000000,'isCompleted':True,'completedAt':800000030}
data=json.dumps({'schemaVersion':6,'notebookID':str(uuid.uuid4()),'calculation':'','words':[],'days':[],'undatedBlocks':[note],'taskRecords':[task]},ensure_ascii=False).encode()
for name in ['sidebar-notebook.json','sidebar-notebook.recovery.json']:(d/name).write_bytes(data)
(work/'fixture-dir').write_text(str(d))
PY
launch
run_stage healthy || exit 0
stop_host
fixture_dir=$(cat "$work/fixture-dir")
printf '%s' '{ recovery patrol invalid synthetic primary' > "$fixture_dir/sidebar-notebook.json"
launch
run_stage corrupt || exit 0
stop_host
python3 - "$fixture_dir" "$OUT" <<'PY'
from pathlib import Path
import hashlib,json,sys
d,out=map(Path,sys.argv[1:])
files={p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(d.glob('sidebar-notebook*')) if p.is_file()}
def record(path):
    try:return json.loads(path.read_text())
    except (OSError,ValueError):return {}
r=record(d/'sidebar-notebook.json')
def check(obj,marker):return any(v.get('body')==marker for v in obj)
healthy=record(out/'healthy-observations.json'); corrupt=record(out/'corrupt-observations.json')
healthy_ok=healthy.get('memoArchive',{}).get('showsMemoMarker') and healthy.get('tasksArchive',{}).get('showsTaskMarker')
failed_warehouse=all(corrupt.get(p,{}).get('showsUnreadable') and not corrupt[p]['recoveryButton'] for p in ['memoArchive','tasksArchive'])
restored=check(r.get('undatedBlocks',[]),'巡检恢复正文 R8') and check(r.get('taskRecords',[]),'巡检恢复待办 R8')
preserved=hashlib.sha256(b'{ recovery patrol invalid synthetic primary').hexdigest() in [v for k,v in files.items() if k.startswith('sidebar-notebook.unreadable-')]
summary={'healthyPageControl':bool(healthy_ok),'bothWarehouseErrorsAndNoRecoveryAXButton':failed_warehouse,'sidebarRecoveryButton':corrupt.get('boardRecoveryButton',False),'bothRecordsRestoredOnDisk':restored,'damagedOriginalPreserved':preserved,'files':files,'confirmedInThisRun':bool(healthy_ok and failed_warehouse and corrupt.get('boardRecoveryButton') and restored and preserved)}
(out/'result.json').write_text(json.dumps(summary,indent=2))
print(json.dumps(summary))
PY
