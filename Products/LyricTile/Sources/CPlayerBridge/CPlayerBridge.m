#import "CPlayerBridge.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <ScriptingBridge/ScriptingBridge.h>
#import <math.h>
#import <float.h>
#import <libproc.h>
#import <sys/sysctl.h>
#import <errno.h>
#import <os/log.h>
#import <os/lock.h>

// Deliberately opt-in and bounded. These records distinguish a failed identity
// read, a missing bridge entry and an actual Apple Event error without exposing
// a track, lyric, file path, raw error description or Apple Event payload.
static void transportDiagnostic(NSString *phase, int32_t pid, uint64_t expectedStart,
                                uint64_t observedStart, int32_t status,
                                uint32_t eventClass, uint32_t eventID) {
    static dispatch_once_t once;
    static BOOL enabled;
    static os_log_t log;
    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    static NSUInteger count;
    dispatch_once(&once, ^{
        enabled = [[[NSProcessInfo processInfo] environment][@"NEARPANE_TRANSPORT_DIAGNOSTICS"] isEqualToString:@"1"];
        if (enabled) log = os_log_create("com.holdsnow.lyrictile.playback", "Transport");
    });
    if (!enabled) return;
    os_unfair_lock_lock(&lock);
    BOOL permitted = count < 128;
    if (permitted) count++;
    os_unfair_lock_unlock(&lock);
    if (!permitted) return;
    os_log_with_type(log, OS_LOG_TYPE_ERROR,
        "phase=%{public}@ pid=%{public}d expected_start=%{public}llu observed_start=%{public}llu status=%{public}d event_class=%{public}u event_id=%{public}u",
        phase, pid, (unsigned long long)expectedStart, (unsigned long long)observedStart,
        status, eventClass, eventID);
}

void LTPRecordTransportDiagnostic(NSString *phase, int32_t pid, uint64_t expectedStart,
                                  uint64_t observedStart, int32_t status) {
    transportDiagnostic(phase, pid, expectedStart, observedStart, status, 0, 0);
}

int32_t LTPAuthorizePlayer(BOOL spotify) {
    @autoreleasepool {
        NSString *bundle = spotify ? @"com.spotify.client" : @"com.apple.Music";
        NSRunningApplication *player = [NSRunningApplication runningApplicationsWithBundleIdentifier:bundle].firstObject;
        if (!player || player.terminated) return procNotFound;
        NSAppleEventDescriptor *target = [NSAppleEventDescriptor descriptorWithProcessIdentifier:player.processIdentifier];
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true);
    }
}

// Only selectors present in the Music/Spotify scripting dictionaries are declared.
// There are no generated third-party bridge headers or private entitlements here.
@protocol LTPApplication
@property (readonly) unsigned int playerState;
@property double playerPosition;
@property (readonly) SBObject *currentTrack;
- (void)play;
- (void)playOnce:(BOOL)once;
- (void)pause;
- (void)nextTrack;
- (void)previousTrack;
@end

@interface LTPErrorDelegate : NSObject <SBApplicationDelegate>
@property (nonatomic, strong, nullable) NSError *lastError;
@property (nonatomic) int32_t pid;
@end
@implementation LTPErrorDelegate
- (id)eventDidFail:(const AppleEvent *)event withError:(NSError *)error {
    self.lastError = error;
    AEEventClass eventClass = 0; AEEventID eventID = 0;
    if (event) {
        AEGetAttributePtr(event, keyEventClassAttr, typeType, NULL, &eventClass, sizeof(eventClass), NULL);
        AEGetAttributePtr(event, keyEventIDAttr, typeType, NULL, &eventID, sizeof(eventID), NULL);
    }
    transportDiagnostic(@"apple_event_failed", self.pid, 0, 0, (int32_t)error.code, eventClass, eventID);
    // Abort this bounded probe on the first failed event, instead of making N
    // further 1.5-second calls. The outer @catch converts it to a value for Swift.
    @throw [NSException exceptionWithName:@"LTPAppleEventError" reason:error.localizedDescription userInfo:nil];
}
@end

@interface LTPEntry : NSObject
@property (nonatomic, strong) SBApplication *application;
@property (nonatomic, strong) LTPErrorDelegate *errorDelegate;
@property (nonatomic) uint64_t processStart;
@property (nonatomic) BOOL spotify;
@property (nonatomic, copy, nullable) NSString *metadataIdentity;
@property (nonatomic, copy, nullable) NSDictionary *metadata;
@property (nonatomic, strong, nullable) NSDate *metadataReadAt;
@end
@implementation LTPEntry
@end

static NSMutableDictionary<NSNumber *, LTPEntry *> *entries;

static NSData *json(NSDictionary *dictionary) {
    NSData *value = [NSJSONSerialization dataWithJSONObject:dictionary options:0 error:nil];
    return value ?: [@"{\"errorCode\":-1,\"error\":\"Invalid bridge response\"}" dataUsingEncoding:NSUTF8StringEncoding];
}

static NSData *failure(NSInteger code, NSString *message) {
    return json(@{@"errorCode": @(code), @"error": message ?: @"Apple Events unavailable"});
}

static LTPEntry *entryForPID(int32_t pid, uint64_t expectedStart, BOOL spotify) {
    uint64_t observedStart = LTPProcessStartMicros(pid);
    if (!expectedStart || !observedStart || observedStart != expectedStart) {
        [entries removeObjectForKey:@(pid)];
        LTPRecordTransportDiagnostic(@"entry_kernel_identity_unavailable_or_changed", pid, expectedStart, observedStart, -600);
        return nil;
    }
    // Launch Services may transiently omit a running application. A connection
    // already verified against its bundle and kernel birth must not be discarded
    // because a later NSRunningApplication lookup returns nil. Every use still
    // checks the caller's exact kernel identity on this serialized bridge path.
    for (NSNumber *key in entries.allKeys) {
        LTPEntry *cached = entries[key];
        uint64_t liveStart = LTPProcessStartMicros(key.intValue);
        if (!liveStart || liveStart != cached.processStart) [entries removeObjectForKey:key];
    }
    LTPEntry *entry = entries[@(pid)];
    if (entry && entry.processStart == expectedStart && entry.spotify == spotify) {
        entry.errorDelegate.lastError = nil;
        return entry;
    }
    [entries removeObjectForKey:@(pid)];
    // Only creating a new connection needs AppKit's bundle lookup. Missing or
    // mismatched identity is still a rejection; it never launches a replacement.
    NSRunningApplication *running = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSString *expected = spotify ? @"com.spotify.client" : @"com.apple.Music";
    if (!running) { LTPRecordTransportDiagnostic(@"entry_missing_application", pid, 0, 0, -600); return nil; }
    if (running.terminated) { LTPRecordTransportDiagnostic(@"entry_terminated_application", pid, 0, 0, -600); return nil; }
    if (![running.bundleIdentifier isEqualToString:expected]) {
        LTPRecordTransportDiagnostic(@"entry_bundle_mismatch", pid, 0, 0, -600); return nil;
    }
    if (!entries) entries = [NSMutableDictionary dictionary];
    SBApplication *application = [SBApplication applicationWithProcessIdentifier:pid];
    if (!application) { LTPRecordTransportDiagnostic(@"entry_missing_scripting_bridge", pid, 0, 0, -600); return nil; }
    observedStart = LTPProcessStartMicros(pid);
    if (!observedStart || observedStart != expectedStart) {
        LTPRecordTransportDiagnostic(@"entry_identity_changed_during_creation", pid, expectedStart, observedStart, -600);
        return nil;
    }
    entry = [LTPEntry new];
    entry.application = application;
    entry.processStart = expectedStart;
    entry.spotify = spotify;
    entry.errorDelegate = [LTPErrorDelegate new];
    entry.errorDelegate.pid = pid;
    application.delegate = entry.errorDelegate;
    application.timeout = 90; // Apple Event ticks, 60 ticks/second.
    application.sendMode = kAEWaitReply | kAENeverInteract;
    entries[@(pid)] = entry;
    entry.errorDelegate.lastError = nil;
    return entry;
}

static NSString *stringValue(id value) {
    return [value isKindOfClass:NSString.class] && [value length] <= 4096 ? value : nil;
}
static NSNumber *numberValue(id value) {
    return [value isKindOfClass:NSNumber.class] && isfinite([value doubleValue]) ? value : nil;
}
static NSString *stateString(unsigned int value) {
    switch (value) {
        case 0x6b505350: return @"playing"; // kPSP
        case 0x6b505370: return @"paused";  // kPSp
        case 0x6b505353: return @"stopped"; // kPSS
        default: return @"unknown";
    }
}

NSData *LTPReadPlayer(int32_t pid, uint64_t expectedStart, BOOL spotify, BOOL includeArtwork) {
    @synchronized (LTPEntry.class) {
        @autoreleasepool {
            LTPEntry *entry = nil;
            @try {
                entry = entryForPID(pid, expectedStart, spotify);
                if (!entry) return failure(-600, @"Player is not running");
                id<LTPApplication> app = (id<LTPApplication>)entry.application;
                unsigned int state = app.playerState;
                NSMutableDictionary *result = [@{@"pid": @(pid), @"state": stateString(state)} mutableCopy];
                if (state == 0x6b505353) { entry.metadata = nil; return json(result); }
                SBObject *track = app.currentTrack;
                NSString *identityKey = spotify ? @"id" : @"persistentID";
                NSString *beforeID = stringValue([track valueForKey:identityKey]);
                if (!spotify && beforeID.length && [beforeID stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"0"]].length == 0) beforeID = nil;
                NSString *identity = beforeID.length ? beforeID : stringValue([track valueForKey:@"name"]);
                BOOL sameCachedTrack = identity.length && [entry.metadataIdentity isEqualToString:identity];
                NSTimeInterval age = entry.metadataReadAt ? -entry.metadataReadAt.timeIntervalSinceNow : DBL_MAX;
                BOOL missingTitle = [entry.metadata[@"title"] length] == 0;
                BOOL missingCoverURL = spotify && [entry.metadata[@"artworkURL"] length] == 0;
                if (!sameCachedTrack || !entry.metadata || age > 15 || ((missingTitle || missingCoverURL) && age > 2)) {
                    NSMutableDictionary *metadata = [NSMutableDictionary dictionary];
                    // Read only the metadata actually needed by LyricTile. A bulk
                    // `properties` query would also request lyrics and purchaser
                    // identity from Music and repeat large metadata every second.
                    NSDictionary *mapping = @{@"name": @"title", @"artist": @"artist", @"album": @"album"};
                    for (NSString *key in mapping) {
                        NSString *value = stringValue([track valueForKey:key]);
                        if (value) metadata[mapping[key]] = value;
                    }
                    if (beforeID.length) metadata[spotify ? @"trackID" : @"persistentID"] = beforeID;
                    NSNumber *duration = numberValue([track valueForKey:@"duration"]);
                    if (duration && duration.doubleValue >= 0) metadata[@"duration"] = duration;
                    if (spotify) {
                        NSString *url = stringValue([track valueForKey:@"artworkUrl"]);
                        if (url) metadata[@"artworkURL"] = url;
                    }
                    entry.metadata = metadata; entry.metadataIdentity = identity; entry.metadataReadAt = NSDate.date;
                }
                [result addEntriesFromDictionary:entry.metadata ?: @{}];
                double position = app.playerPosition;
                // Swift projects this sample with the same system-uptime clock.
                // Calendar-clock changes must not move or invalidate a lyric cue.
                result[@"sampleUptimeMicros"] = @((uint64_t)(NSProcessInfo.processInfo.systemUptime * 1000000));
                if (isfinite(position) && position >= 0) result[@"positionSeconds"] = @(position);
                // Do not combine the old track's metadata with the next track's
                // position if a transition occurs during the Apple Events round trip.
                NSString *afterID = stringValue([app.currentTrack valueForKey:identityKey]);
                if (beforeID.length && ![beforeID isEqualToString:afterID]) {
                    entry.metadata = nil;
                    return failure(-10001, @"Track changed during probe");
                }
                if (!beforeID.length && identity.length && ![identity isEqualToString:stringValue([app.currentTrack valueForKey:@"name"])]) {
                    entry.metadata = nil;
                    return failure(-10001, @"Track changed during probe");
                }
                result[@"state"] = stateString(app.playerState);
                // Bulk properties omit raw artwork in both players. Fetch only on
                // an explicit track-generation request; the caller never asks per frame.
                if (includeArtwork && !spotify) {
                    @try {
                        SBElementArray *artworks = [track valueForKey:@"artworks"];
                        if (artworks.count > 0) {
                            id art = [artworks objectAtIndex:0];
                            id raw = [art valueForKey:@"rawData"];
                            if ([raw isKindOfClass:SBObject.class]) raw = [raw get];
                            if ([raw isKindOfClass:NSAppleEventDescriptor.class]) raw = [(NSAppleEventDescriptor *)raw data];
                            if ([raw isKindOfClass:NSData.class] && [raw length] <= 8 * 1024 * 1024) {
                                result[@"artworkBase64"] = [raw base64EncodedStringWithOptions:0];
                            }
                        }
                        NSString *artIdentity = stringValue([app.currentTrack valueForKey:identityKey]);
                        if (!beforeID.length) artIdentity = stringValue([app.currentTrack valueForKey:@"name"]);
                        if (!identity.length || ![identity isEqualToString:artIdentity]) [result removeObjectForKey:@"artworkBase64"];
                    } @catch (NSException *artError) {
                        // Artwork is optional. Preserve valid metadata, not a fake image.
                        entry.errorDelegate.lastError = nil;
                    }
                }
                return json(result);
            } @catch (NSException *exception) {
                NSError *error = entry.errorDelegate.lastError;
                return failure(error ? error.code : -1, error.localizedDescription ?: exception.reason);
            }
        }
    }
}

NSData *LTPCommandPlayer(int32_t pid, uint64_t expectedStart, BOOL spotify, NSString *command, double positionSeconds) {
    @synchronized (LTPEntry.class) {
        @autoreleasepool {
            LTPEntry *entry = nil;
            @try {
                entry = entryForPID(pid, expectedStart, spotify);
                if (!entry) return failure(-600, @"Player is not running");
                id<LTPApplication> app = (id<LTPApplication>)entry.application;
                LTPRecordTransportDiagnostic(@"bridge_command_dispatch", pid, 0, 0, 0);
                if ([command isEqualToString:@"play"]) {
                    if (spotify) [app play]; else [app playOnce:NO];
                } else if ([command isEqualToString:@"pause"]) [app pause];
                else if ([command isEqualToString:@"next"]) [app nextTrack];
                else if ([command isEqualToString:@"previous"]) [app previousTrack];
                else if ([command isEqualToString:@"seek"] && isfinite(positionSeconds) && positionSeconds >= 0) {
                    app.playerPosition = positionSeconds;
                } else return failure(-1708, @"Unsupported transport command");
                LTPRecordTransportDiagnostic(@"bridge_command_delivered", pid, 0, 0, 0);
                return json(@{@"accepted": @YES});
            } @catch (NSException *exception) {
                NSError *error = entry.errorDelegate.lastError;
                LTPRecordTransportDiagnostic(@"bridge_command_failed", pid, 0, 0, (int32_t)(error ? error.code : -1));
                return failure(error ? error.code : -1, error.localizedDescription ?: exception.reason);
            }
        }
    }
}

NSData *LTPPausePlayerIfCurrentTrack(int32_t pid, uint64_t expectedStart, BOOL spotify, NSString *expectedTrackID,
                                    BOOL (^claimDispatch)(void)) {
    @synchronized (LTPEntry.class) {
        @autoreleasepool {
            LTPEntry *entry = nil;
            @try {
                if (!expectedTrackID.length) return failure(-10001, @"Track identity is unavailable");
                entry = entryForPID(pid, expectedStart, spotify);
                if (!entry) return failure(-600, @"Player is not running");
                id<LTPApplication> app = (id<LTPApplication>)entry.application;
                // A queued recovery must not pause a track selected after Swift's
                // readback. This is a PID-directed event, not the global media key.
                NSString *trackID = stringValue([app.currentTrack valueForKey:spotify ? @"id" : @"persistentID"]);
                if (![expectedTrackID isEqualToString:trackID]) return failure(-10001, @"Track changed before pause recovery");
                if (LTPProcessStartMicros(pid) != expectedStart) return failure(-600, @"Player identity changed before pause recovery");
                // Source/lifecycle cancellation can happen while this operation
                // waits in the bridge queue or reads the track. Commit only now.
                if (!claimDispatch()) return failure(-10001, @"Pause recovery was withdrawn");
                LTPRecordTransportDiagnostic(@"paused_seek_pause_dispatch", pid, expectedStart, expectedStart, 0);
                [app pause];
                return json(@{@"accepted": @YES});
            } @catch (NSException *exception) {
                NSError *error = entry.errorDelegate.lastError;
                return failure(error ? error.code : -1, error.localizedDescription ?: exception.reason);
            }
        }
    }
}

void LTPReleasePlayers(void) {
    @synchronized (LTPEntry.class) { entries = nil; }
}

uint64_t LTPProcessStartMicros(int32_t pid) {
    struct proc_bsdinfo info = {0};
    errno = 0;
    int size = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info));
    if (size != sizeof(info)) {
        int readError = errno;
        LTPRecordTransportDiagnostic(size <= 0 ? @"process_identity_read_failed" : @"process_identity_short_read",
                                     pid, 0, 0, readError);
        return 0;
    }
    return (uint64_t)info.pbi_start_tvsec * 1000000 + info.pbi_start_tvusec;
}

NSString *LTPSystemBuild(void) {
    char build[256] = {0}; size_t size = sizeof(build);
    if (sysctlbyname("kern.osversion", build, &size, NULL, 0) != 0) return @"unknown";
    build[sizeof(build) - 1] = 0;
    return [NSString stringWithUTF8String:build] ?: @"unknown";
}
