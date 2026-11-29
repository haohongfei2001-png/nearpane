import Foundation
import Testing

/// Runs the production Objective-C cache/read/command code with process and
/// framework providers confined to a child process. No player is contacted.
/// This exercises cache behavior, not only a duplicate identity predicate.
struct NativeBridgeCacheTests {
    #if os(macOS)
    @Test func verifiedConnectionSurvivesMissingAppKitLookupButNeverAChangedKernelIdentity() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let bridge = repository.appendingPathComponent("Products/LyricTile/Sources/CPlayerBridge")
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-bridge-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let source = temporary.appendingPathComponent("probe.m"), executable = temporary.appendingPathComponent("probe")
        try Self.probe.write(to: source, atomically: true, encoding: .utf8)
        let compilation = try Self.run("/usr/bin/xcrun", arguments: ["--sdk", "macosx", "clang", "-fobjc-arc",
            "-I", bridge.appendingPathComponent("include").path,
            "-DC_BRIDGE_SOURCE=\"\(bridge.appendingPathComponent("CPlayerBridge.m").path)\"",
            source.path, "-framework", "Foundation", "-framework", "AppKit", "-framework", "ApplicationServices",
            "-framework", "ScriptingBridge", "-o", executable.path])
        guard compilation.status == 0 else {
            Issue.record("The actual bridge regression probe must compile: \(compilation.output)")
            return
        }
        let result = try Self.run(executable.path, arguments: [])
        try #require(result.status == 0)
        let checks = try #require(JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Bool])
        let expected = ["unknownExpectedBirthRejected", "initialConnectionVerified", "transientLookupAbsencePreservesReadAndSingleCommand",
            "reusedPIDRejectsOldReadAndCommand", "newConnectionStillNeedsAppKitIdentity", "wrongBundleRejected",
            "identityChangeDuringCreationRejected", "unknownKernelBirthRetiresCache", "wrongPlayerCannotReuseCache",
            "explicitReleaseNeedsFreshIdentity"]
        #expect(Set(checks.keys) == Set(expected))
        for name in expected { #expect(checks[name] == true, "\(name)") }
    }

    private static func run(_ path: String, arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path); process.arguments = arguments
        process.standardOutput = pipe; process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private static let probe = #"""
    #import <Foundation/Foundation.h>
    #import <AppKit/AppKit.h>
    #import <ApplicationServices/ApplicationServices.h>
    #import <ScriptingBridge/ScriptingBridge.h>
    #import <libproc.h>
    #import <string.h>
    static uint64_t fakeBirth = 100000100;
    static BOOL missingApplication, wrongBundle, changeDuringCreation;
    static NSUInteger applicationLookups, connections, commands;
    static int testProcessInfo(int pid, int flavor, uint64_t arg, void *buffer, int size) {
        if (pid != 4242 || flavor != PROC_PIDTBSDINFO || size != sizeof(struct proc_bsdinfo) || !fakeBirth) return 0;
        struct proc_bsdinfo *info = buffer; memset(info, 0, size);
        info->pbi_start_tvsec = fakeBirth / 1000000; info->pbi_start_tvusec = fakeBirth % 1000000;
        return size;
    }
    @interface TestRunningApplication : NSObject
    @property BOOL terminated;
    @property int processIdentifier;
    @property(copy) NSString *bundleIdentifier;
    + (instancetype)runningApplicationWithProcessIdentifier:(int)pid;
    + (NSArray *)runningApplicationsWithBundleIdentifier:(NSString *)identifier;
    @end
    @implementation TestRunningApplication
    + (instancetype)runningApplicationWithProcessIdentifier:(int)pid {
        applicationLookups++;
        if (missingApplication || pid != 4242) return nil;
        TestRunningApplication *app = [self new]; app.processIdentifier = pid;
        app.bundleIdentifier = wrongBundle ? @"example.wrong-player" : @"com.apple.Music";
        return app;
    }
    + (NSArray *)runningApplicationsWithBundleIdentifier:(NSString *)identifier { return @[]; }
    @end
    @interface TestScriptableApplication : NSObject
    @property(weak) id<SBApplicationDelegate> delegate;
    @property NSInteger timeout;
    @property AESendMode sendMode;
    @property double playerPosition;
    + (instancetype)applicationWithProcessIdentifier:(int)pid;
    @end
    @implementation TestScriptableApplication
    + (instancetype)applicationWithProcessIdentifier:(int)pid {
        connections++; if (changeDuringCreation) fakeBirth++;
        return [self new];
    }
    - (unsigned int)playerState { return 0x6b505353; }
    - (SBObject *)currentTrack { return nil; }
    - (void)play { commands++; }
    - (void)playOnce:(BOOL)once { commands++; }
    - (void)pause { commands++; }
    - (void)nextTrack { commands++; }
    - (void)previousTrack { commands++; }
    @end
    // Compile the actual implementation. Only its external providers change;
    // no production testing flag or injectable control endpoint is introduced.
    #define NSRunningApplication TestRunningApplication
    #define SBApplication TestScriptableApplication
    #define proc_pidinfo testProcessInfo
    #include C_BRIDGE_SOURCE
    #undef NSRunningApplication
    #undef SBApplication
    #undef proc_pidinfo
    static NSDictionary *decode(NSData *data) { return [NSJSONSerialization JSONObjectWithData:data options:0 error:nil]; }
    static BOOL readOK(uint64_t birth, BOOL spotify) { return [decode(LTPReadPlayer(4242, birth, spotify, NO))[@"state"] isEqual:@"stopped"]; }
    static BOOL nextOK(uint64_t birth, BOOL spotify) { return [decode(LTPCommandPlayer(4242, birth, spotify, @"next", 0))[@"accepted"] boolValue]; }
    static void reset(void) {
        LTPReleasePlayers(); fakeBirth = 100000100; missingApplication = wrongBundle = changeDuringCreation = NO;
        applicationLookups = connections = commands = 0;
    }
    int main(void) { @autoreleasepool {
        NSMutableDictionary *checks = [NSMutableDictionary dictionary];
        reset();
        checks[@"unknownExpectedBirthRejected"] = @(!readOK(0, NO) && !nextOK(0, NO) && !applicationLookups && !commands && !entries.count);
        checks[@"initialConnectionVerified"] = @(readOK(fakeBirth, NO) && applicationLookups == 1 && connections == 1 && entries.count == 1);
        missingApplication = YES;
        checks[@"transientLookupAbsencePreservesReadAndSingleCommand"] = @(readOK(fakeBirth, NO) && nextOK(fakeBirth, NO) &&
            applicationLookups == 1 && connections == 1 && commands == 1 && entries.count == 1);
        uint64_t original = fakeBirth; fakeBirth++;
        checks[@"reusedPIDRejectsOldReadAndCommand"] = @(!readOK(original, NO) && !nextOK(original, NO) && !entries.count && commands == 1);
        checks[@"newConnectionStillNeedsAppKitIdentity"] = @(!readOK(fakeBirth, NO) && connections == 1 && !entries.count);
        reset(); wrongBundle = YES;
        checks[@"wrongBundleRejected"] = @(!readOK(fakeBirth, NO) && !connections && !commands && !entries.count);
        reset(); changeDuringCreation = YES;
        checks[@"identityChangeDuringCreationRejected"] = @(!readOK(fakeBirth, NO) && connections == 1 && !commands && !entries.count);
        reset(); BOOL seeded = readOK(fakeBirth, NO); original = fakeBirth; fakeBirth = 0;
        checks[@"unknownKernelBirthRetiresCache"] = @(seeded && !nextOK(original, NO) && !commands && !entries.count);
        reset(); seeded = readOK(fakeBirth, NO);
        checks[@"wrongPlayerCannotReuseCache"] = @(seeded && !nextOK(fakeBirth, YES) && !commands && !entries.count);
        reset(); seeded = readOK(fakeBirth, NO); LTPReleasePlayers(); missingApplication = YES;
        checks[@"explicitReleaseNeedsFreshIdentity"] = @(seeded && !readOK(fakeBirth, NO) && !commands && !entries.count);
        for (NSString *key in checks.allKeys) checks[key] = [checks[key] boolValue] ? @YES : @NO;
        NSData *result = [NSJSONSerialization dataWithJSONObject:checks options:0 error:nil];
        fwrite(result.bytes, 1, result.length, stdout); putchar('\n'); return 0;
    } }
    """#
    #endif
}
