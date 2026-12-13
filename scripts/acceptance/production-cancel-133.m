// Observe the short-lived Cancel Check or Cancel Download button in the
// verified predecessor's own window. Never treat Later or Install on Quit
// as cancellation. No preferences, prompts or platform settings are touched.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

static id value(AXUIElementRef item, CFStringRef attr) {
    CFTypeRef v = NULL;
    if (AXUIElementCopyAttributeValue(item, attr, &v) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(v);
}

static NSString *titleOf(AXUIElementRef item) {
    NSString *title = value(item, kAXTitleAttribute);
    return title.length ? title : value(item, kAXDescriptionAttribute);
}

static NSDictionary *buttons(AXUIElementRef root) {
    NSMutableArray *pending = [NSMutableArray arrayWithArray:value(root, kAXWindowsAttribute) ?: @[]];
    NSMutableDictionary *found = [NSMutableDictionary dictionary];
    NSMutableSet *visited = [NSMutableSet set];
    while (pending.count && visited.count < 1600) {
        id object = pending.lastObject;
        [pending removeLastObject];
        if ([visited containsObject:object]) continue;
        [visited addObject:object];
        AXUIElementRef item = (__bridge AXUIElementRef)object;
        NSString *identifier = value(item, kAXIdentifierAttribute);
        if ([identifier hasPrefix:@"np.update."] && [value(item, kAXRoleAttribute) isEqual:@"AXButton"] &&
            [value(item, kAXEnabledAttribute) boolValue]) {
            if (found[identifier]) return @{};
            found[identifier] = object;
        }
        NSArray *children = value(item, kAXChildrenAttribute);
        if ([children isKindOfClass:NSArray.class]) [pending addObjectsFromArray:children];
    }
    return found;
}

static BOOL press(id object, NSString *identifier, NSArray *titles, NSMutableArray *events) {
    if (!object) return NO;
    AXUIElementRef node = (__bridge AXUIElementRef)object;
    NSString *label = titleOf(node);
    if (![value(node, kAXIdentifierAttribute) isEqual:identifier] || ![titles containsObject:label] ||
        ![value(node,kAXEnabledAttribute) boolValue]) return NO;
    AXError result = AXUIElementPerformAction(node, kAXPressAction);
    [events addObject:@{@"id":identifier, @"label":label, @"axResult":@(result),
                        @"at":@([[NSDate date] timeIntervalSince1970])}];
    return result == kAXErrorSuccess;
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc != 3 || !AXIsProcessTrusted()) return 2;
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    if (![env[@"GITHUB_REPOSITORY"] isEqual:@"haohongfei2001-png/nearpane"] ||
        ![env[@"RUNNER_ENVIRONMENT"] isEqual:@"github-hosted"]) return 2;
    pid_t pid = atoi(argv[1]);
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSString *path = [@(argv[2]) stringByResolvingSymlinksInPath];
    if (![app.bundleURL.path.stringByResolvingSymlinksInPath isEqual:path] ||
        ![app.bundleIdentifier isEqual:@"com.holdsnow.nearpane.alpha"]) return 3;
    AXUIElementRef root = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(root, 0.8);
    NSMutableArray *events = [NSMutableArray array];
    BOOL checked = NO, downloaded = NO, cancelled = NO;
    NSTimeInterval start = NSProcessInfo.processInfo.systemUptime;
    while (!app.terminated && NSProcessInfo.processInfo.systemUptime - start < 35) {
        @autoreleasepool {
            NSDictionary *controls = buttons(root);
            if (controls[@"np.update.install-now"]) break;
            NSUInteger count = events.count;
            if (checked && press(controls[@"np.update.secondary"], @"np.update.secondary",
                                  @[@"取消检查", @"取消下载"], events)) {
                cancelled = YES;
                break;
            }
            if (events.count != count) break;
            if (!checked && controls[@"np.update.check"]) {
                checked = press(controls[@"np.update.check"], @"np.update.check",
                                @[@"检查更新…", @"查看更新…"], events);
                if (!checked) break;
                continue;
            }
            if (checked && !downloaded && controls[@"np.update.primary"]) {
                downloaded = press(controls[@"np.update.primary"], @"np.update.primary",
                                  @[@"下载更新"], events);
                if (!downloaded) break;
                continue;
            }
            [NSThread sleepForTimeInterval:0.025];
        }
    }
    CFRelease(root);
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"pid":@(pid),@"events":events,
                        @"dispatched":@(cancelled)} options:0 error:NULL];
    if (data) fwrite(data.bytes,1,data.length,stdout);
    return cancelled ? 0 : 4;
}}
