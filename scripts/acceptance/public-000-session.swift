// One-shot process metadata, normal activation or normal termination. No launch,
// force termination, retry, AX/content reading, TCC request or preference write.
// Build: swiftc -parse-as-library public-000-session.swift -o public-000-session
// Usage: public-000-session inspect PID
//        public-000-session activate|terminate PID BIRTH_SECONDS BIRTH_MICROS BUNDLE_ID BUNDLE_PATH LIVE_CDHASH
// Copy action arguments from an inspect receipt. Paths must match its canonical paths.
import AppKit
import ApplicationServices
import Darwin
import Security

private struct Refusal: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

@main @MainActor struct PublicReleaseSession {
    struct Identity {
        let pid: pid_t
        let birthSeconds, birthMicros: UInt64
        let bundleID, bundlePath, executablePath, liveCDHash: String
        let app: NSRunningApplication

        var receipt: [String: Any] {
            ["pid": pid, "uid": getuid(), "birthSeconds": birthSeconds, "birthMicros": birthMicros,
             "bundleID": bundleID, "bundlePath": bundlePath, "executablePath": executablePath,
             "liveCDHash": liveCDHash, "liveSignatureValid": true]
        }
    }

    struct Expected {
        let pid: pid_t
        let birthSeconds, birthMicros: UInt64
        let bundleID, bundlePath, liveCDHash: String

        init(_ args: [String]) throws {
            guard args.count == 7, let pid = pid_t(args[1]), pid > 1, pid != getpid(),
                  let seconds = UInt64(args[2]), seconds > 0,
                  let micros = UInt64(args[3]), micros < 1_000_000,
                  !args[4].isEmpty, args[5].hasPrefix("/"), args[5].hasSuffix(".app"),
                  [40, 64].contains(args[6].count),
                  args[6].allSatisfy({ "0123456789abcdef".contains($0) }) else { throw Refusal("arguments") }
            self.pid = pid; birthSeconds = seconds; birthMicros = micros
            bundleID = args[4]; bundlePath = args[5]; liveCDHash = args[6]
        }

        func matches(_ identity: Identity) -> Bool {
            identity.pid == pid && identity.birthSeconds == birthSeconds && identity.birthMicros == birthMicros &&
                identity.bundleID == bundleID && identity.bundlePath == bundlePath && identity.liveCDHash == liveCDHash
        }
    }

    static func birth(_ pid: pid_t) throws -> (seconds: UInt64, micros: UInt64) {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(),
              info.pbi_start_tvsec > 0, info.pbi_start_tvusec < 1_000_000 else { throw Refusal("processOwnerOrBirth") }
        return (info.pbi_start_tvsec, info.pbi_start_tvusec)
    }

    static func liveHash(_ pid: pid_t) throws -> String {
        var live: SecCode?, code: SecStaticCode?, signing: CFDictionary?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary,
                                            [], &live) == errSecSuccess, let live,
              SecCodeCheckValidity(live, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(live, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
              let fields = signing as? [String: Any], let hash = fields[kSecCodeInfoUnique as String] as? Data,
              !hash.isEmpty else { throw Refusal("liveSignatureUnavailableOrInvalid") }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    static func identity(_ pid: pid_t) throws -> Identity {
        let first = try birth(pid)
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              let bundle = app.bundleURL?.resolvingSymlinksInPath(), bundle.path.hasSuffix(".app"),
              let bundleID = app.bundleIdentifier, !bundleID.isEmpty,
              let executable = app.executableURL?.resolvingSymlinksInPath(),
              let disk = Bundle(url: bundle), disk.bundleIdentifier == bundleID,
              disk.executableURL?.resolvingSymlinksInPath().path == executable.path else { throw Refusal("applicationIdentityUnavailable") }
        var bytes = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0,
              URL(fileURLWithPath: String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
                .resolvingSymlinksInPath().path == executable.path else { throw Refusal("kernelExecutableMismatch") }
        let hash = try liveHash(pid)
        let last = try birth(pid)
        guard first == last, !app.isTerminated else { throw Refusal("processChangedDuringInspection") }
        return .init(pid: pid, birthSeconds: first.seconds, birthMicros: first.micros,
                     bundleID: bundleID, bundlePath: bundle.path, executablePath: executable.path,
                     liveCDHash: hash, app: app)
    }

    static func console() -> [String: Any] {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let sameUser = (session?[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid()
        let onConsole = session?[kCGSessionOnConsoleKey as String] as? Bool == true
        let loggedIn = session?[kCGSessionLoginDoneKey as String] as? Bool == true
        let locked = session?["CGSSessionScreenIsLocked"] as? Bool == true
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: UInt32.max)!)
        return ["available": session != nil, "sameUser": sameUser, "onConsole": onConsole,
                "loggedIn": loggedIn, "screenLocked": locked,
                "unlockedConsole": session != nil && sameUser && onConsole && loggedIn && !locked,
                "idleSeconds": idle.isFinite && idle >= 0 ? idle as Any : NSNull()]
    }

    static func foreground() -> [String: Any] {
        guard let app = NSWorkspace.shared.frontmostApplication else { return ["available": false] }
        do {
            var result = try identity(app.processIdentifier).receipt
            result["available"] = true
            result["stillFrontmost"] = NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
            return result
        } catch {
            return ["available": true, "pid": app.processIdentifier, "identityValidated": false,
                    "reason": (error as? Refusal)?.reason ?? "nativeError"]
        }
    }

    static func timestamp() -> String { ISO8601DateFormatter().string(from: Date()) }

    static func main() {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let args = Array(CommandLine.arguments.dropFirst())
        var receipt: [String: Any] = ["schema": 1, "command": args.first ?? "", "issued": false,
                                      "startedAt": timestamp(), "startedUptime": ProcessInfo.processInfo.systemUptime]
        var status: Int32 = 2
        do {
            guard let command = args.first, ["inspect", "activate", "terminate"].contains(command),
                  args.count >= 2, let pid = pid_t(args[1]), pid > 1 else { throw Refusal("arguments") }
            receipt["console"] = console()
            let before = foreground()
            receipt["frontmostBefore"] = before
            receipt["currentAppPID"] = before["pid"] ?? NSNull()
            let observed = try identity(pid)
            receipt["target"] = observed.receipt
            if command == "inspect" {
                guard args.count == 2 else { throw Refusal("arguments") }
                receipt["ok"] = true
                status = 0
            } else {
                let expected = try Expected(args)
                guard expected.matches(observed) else { throw Refusal("observedIdentityMismatch") }
                // Re-read the live signature and kernel generation immediately
                // before the sole request. Never launch a replacement process.
                let current = try identity(pid)
                guard expected.matches(current) else { throw Refusal("identityChangedBeforeAction") }
                let session = console()
                receipt["consoleBeforeAction"] = session
                guard session["unlockedConsole"] as? Bool == true else { throw Refusal("unlockedConsoleRequired") }
                guard try birth(pid) == (expected.birthSeconds, expected.birthMicros), !current.app.isTerminated else {
                    throw Refusal("processChangedBeforeAction")
                }
                receipt["actionAt"] = timestamp()
                receipt["actionUptime"] = ProcessInfo.processInfo.systemUptime
                receipt["issued"] = true
                let accepted = command == "activate" ? current.app.activate(options: []) : current.app.terminate()
                receipt["accepted"] = accepted
                receipt["ok"] = accepted
                receipt["outcome"] = accepted ? "requestAcceptedObserveResultSeparately" : "requestDeclinedNoRetry"
                receipt["currentAppPIDImmediatelyAfter"] = NSWorkspace.shared.frontmostApplication?.processIdentifier as Any? ?? NSNull()
                status = accepted ? 0 : 3
            }
        } catch {
            receipt["ok"] = false
            receipt["reason"] = (error as? Refusal)?.reason ?? "nativeError"
        }
        receipt["finishedAt"] = timestamp()
        receipt["finishedUptime"] = ProcessInfo.processInfo.systemUptime
        if let data = try? JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys]) {
            FileHandle.standardOutput.write(data + Data([10]))
        }
        exit(status)
    }
}
