// One-shot process metadata, normal activation or normal termination. No launch,
// force termination, retry, TCC request or preference write. The CI-only install
// commands additionally verify an exact runtime copy and can accept ONE standard
// Apple first-open confirmation; they never accept Open Anyway or permissions.
// Build: swiftc -parse-as-library public-000-session.swift -o public-000-session
// Usage: public-000-session inspect|inspect-release PID
//        public-000-session activate|terminate PID BIRTH_SECONDS BIRTH_MICROS BUNDLE_ID BUNDLE_PATH LIVE_CDHASH
//        public-000-session inspect-installation-copy|confirm-first-open <same identity fields> INSTALLED_APP SOURCE_SHA HOST_SHA BUILD VERSION
// Copy action arguments from an inspect receipt. Paths must match its canonical paths.
import AppKit
import ApplicationServices
import Darwin
import Security
import CryptoKit

private struct Refusal: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

@main @MainActor struct PublicReleaseSession {
    struct Identity {
        let pid: pid_t
        let birthSeconds, birthMicros: UInt64
        let bundleID, bundlePath, executablePath, liveCDHash: String
        let securedMetadata: [String: String]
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

    static func liveSignature(_ pid: pid_t) throws -> (hash: String, metadata: [String: String]) {
        var live: SecCode?, code: SecStaticCode?, signing: CFDictionary?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary,
                                            [], &live) == errSecSuccess, let live,
              SecCodeCheckValidity(live, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(live, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
              let fields = signing as? [String: Any], let hash = fields[kSecCodeInfoUnique as String] as? Data,
              !hash.isEmpty else { throw Refusal("liveSignatureUnavailableOrInvalid") }
        let info = fields[kSecCodeInfoPList as String] as? [String: Any]
        var metadata = [String: String]()
        metadata["identifier"] = fields[kSecCodeInfoIdentifier as String] as? String
        metadata["team"] = fields[kSecCodeInfoTeamIdentifier as String] as? String
        metadata["version"] = info?["CFBundleShortVersionString"] as? String
        metadata["build"] = info?["CFBundleVersion"] as? String
        metadata["source"] = info?["NearpaneSourceRevision"] as? String
        return (hash.map { String(format: "%02x", $0) }.joined(), metadata)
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
        let signature = try liveSignature(pid)
        let last = try birth(pid)
        guard first == last, !app.isTerminated else { throw Refusal("processChangedDuringInspection") }
        return .init(pid: pid, birthSeconds: first.seconds, birthMicros: first.micros,
                     bundleID: bundleID, bundlePath: bundle.path, executablePath: executable.path,
                     liveCDHash: signature.hash, securedMetadata: signature.metadata, app: app)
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

    static func canonical(_ path: String) throws -> String {
        guard let resolved = realpath(path, nil) else { throw Refusal("pathUnavailable") }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func staticHash(_ path: String, requirement text: String) throws -> String {
        var code: SecStaticCode?, requirement: SecRequirement?, signing: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures)
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
              let fields = signing as? [String: Any], let hash = fields[kSecCodeInfoUnique as String] as? Data else {
            throw Refusal("fullStaticSignatureOrRequirementInvalid")
        }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    static func allowedRuntimePath(_ runtime: String, original: String, temporary: String) -> Bool {
        if runtime == original { return true }
        let prefix = temporary + "/AppTranslocation/"
        guard runtime.hasPrefix(prefix) else { return false }
        let parts = runtime.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 3 && UUID(uuidString: String(parts[0])) != nil &&
            parts[1] == "d" && parts[2] == "Nearpane.app"
    }

    static func installationCopy(_ args: [String], identity observed: Identity) throws -> [String: Any] {
        let environment = ProcessInfo.processInfo.environment
        let r4 = args.count == 13 && args.last == "r4-installation-smoke"
        guard args.count == 12 || r4, environment["GITHUB_ACTIONS"] == "true",
              environment["GITHUB_REPOSITORY"] == "haohongfei2001-png/nearpane",
              environment["RUNNER_OS"] == "macOS", let runner = environment["RUNNER_TEMP"],
              environment["CFFIXED_USER_HOME"] == nil, !environment.keys.contains(where: { $0.hasPrefix("NEARPANE_") }),
              args[8].count == 40, args[9].count == 64,
              (args[8] + args[9]).allSatisfy({ "0123456789abcdef".contains($0) }),
              let build = UInt(args[10]), build > 0,
              args[11].range(of: "^[0-9]+\\.[0-9]+\\.[0-9]+$", options: .regularExpression) != nil,
              observed.bundleID == "com.holdsnow.nearpane.alpha" else { throw Refusal("freshCIInstallationArgumentsRequired") }
        let original = try canonical(args[7]), runtime = try canonical(observed.bundlePath)
        if r4 {
            guard environment["RUNNER_ENVIRONMENT"] == "github-hosted", environment["GITHUB_EVENT_NAME"] == "workflow_dispatch",
                  args[7] == "/Applications/Nearpane.app",
                  original == args[7], runtime == original else { throw Refusal("canonicalInstalledR4Required") }
        } else {
            let prefix = try canonical(runner) + "/nearpane-install-"
            guard original.hasPrefix(prefix) else { throw Refusal("installedPathNotTaskOwned") }
            let components = original.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
            guard components.count == 3, components[0].count == 32,
                  components[0].allSatisfy({ "0123456789abcdef".contains($0) }),
                  components[1] == "Applications", components[2] == "Nearpane.app",
                  allowedRuntimePath(runtime, original: original,
                                     temporary: try canonical(FileManager.default.temporaryDirectory.path)) else {
                throw Refusal("runtimePathOutsideExactInstallationOrTranslocation")
            }
        }
        let rule = "anchor apple generic and identifier \"com.holdsnow.nearpane.alpha\" and certificate leaf[subject.OU] = \"ZB9D4T66QB\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        for path in Set([original, runtime]) {
            let root = URL(fileURLWithPath: path)
            guard let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: root.appendingPathComponent("Contents/Info.plist")), format: nil) as? [String: Any],
                  info["CFBundleIdentifier"] as? String == observed.bundleID,
                  info["CFBundleExecutable"] as? String == "NearpaneHost",
                  info["CFBundleShortVersionString"] as? String == args[11],
                  info["CFBundleVersion"] as? String == args[10],
                  info["NearpaneSourceRevision"] as? String == args[8],
                  info["NearpaneSourceState"] as? String == "clean",
                  info["NearpaneReleasePreset"] as? String == args[11] else { throw Refusal("sealedSourceIdentityMismatch") }
            if r4 {
                guard info["NearpaneStageEngineABI"] as? Int == 1,
                      let worker = info["NearpaneSpacesEngineSHA256"] as? String,
                      worker.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
                else { throw Refusal("sealedR4WorkerIdentityMissing") }
            }
            let host = root.appendingPathComponent("Contents/MacOS/NearpaneHost")
            let sha = SHA256.hash(data: try Data(contentsOf: host, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
            guard sha == args[9], try staticHash(path, requirement: rule) == observed.liveCDHash else {
                throw Refusal("runtimeBytesOrSigningHashDifferFromInstalledCandidate")
            }
        }
        let expected = try Expected(Array(args.prefix(7)))
        guard expected.matches(try identity(observed.pid)) else { throw Refusal("candidateChangedDuringCopyValidation") }
        return ["installedPath": original, "runtimePath": runtime, "translocated": runtime != original,
                "sourceRevision": args[8], "hostSHA256": args[9], "cdHash": observed.liveCDHash,
                "version": args[11], "build": args[10],
                "teamID": "ZB9D4T66QB", "fullResourceSealValidated": true]
    }

    static func ax(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    static func standardOpenText(_ texts: [String], buttons: [String]) -> Bool {
        let text = texts.joined(separator: " ").replacingOccurrences(of: "“", with: "\"")
            .replacingOccurrences(of: "”", with: "\"").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return text.contains("\"Nearpane\" is an app downloaded from the Internet. Are you sure you want to open it?") &&
            text.contains("NearpaneCI downloaded this file") &&
            text.contains("Apple checked it for malicious software and none was detected.") &&
            buttons.filter { $0 == "Open" }.count == 1 && buttons.filter { $0 == "Cancel" }.count == 1 &&
            buttons.count <= 3 && buttons.allSatisfy({ ["Open", "Cancel", "Help", "help", "?", ""].contains($0) }) &&
            !buttons.contains(where: { $0.lowercased().contains("anyway") })
            && !text.lowercased().contains("open anyway")
    }

    struct Dialog {
        let window, button: AXUIElement
        let texts, buttonTitles: [String]
        let frame: CGRect
    }

    static func standardDialog(_ agent: Identity, evidence: inout [[String: Any]]) throws -> Dialog {
        guard AXIsProcessTrusted() else { throw Refusal("existingAccessibilityPermissionRequired") }
        let app = AXUIElementCreateApplication(agent.pid)
        _ = AXUIElementSetMessagingTimeout(app, 3)
        guard let windows = ax(app, kAXWindowsAttribute) as? [AXUIElement] else {
            throw Refusal("systemDialogWindowsUnavailable")
        }
        evidence.append(["windowCount": windows.count])
        guard windows.count == 1 else { throw Refusal("singleSystemDialogWindowRequired") }
        var candidates: [Dialog] = []
        for window in windows {
            var remaining = 128, texts: [String] = [], buttons: [(String, AXUIElement)] = []
            func walk(_ node: AXUIElement, depth: Int) throws {
                remaining -= 1
                guard remaining >= 0, depth <= 12 else { throw Refusal("systemDialogTreeExceededBound") }
                let role = ax(node, kAXRoleAttribute) as? String ?? ""
                if role == kAXStaticTextRole {
                    if let value = (ax(node, kAXValueAttribute) as? String) ?? (ax(node, kAXTitleAttribute) as? String),
                       value.count <= 2048 { texts.append(value) }
                } else if role == kAXButtonRole {
                    let title = (ax(node, kAXTitleAttribute) as? String) ?? (ax(node, kAXDescriptionAttribute) as? String) ?? ""
                    guard title.count <= 256 else { throw Refusal("systemButtonTitleExceededBound") }
                    buttons.append((title, node))
                }
                for child in ax(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { try walk(child, depth: depth + 1) }
            }
            try walk(window, depth: 0)
            evidence.append(["staticTexts": texts, "buttonTitles": buttons.map(\.0)])
            guard standardOpenText(texts, buttons: buttons.map(\.0)),
                  let button = buttons.first(where: { $0.0 == "Open" })?.1,
                  ax(button, kAXEnabledAttribute) as? Bool == true,
                  let rawPosition = ax(window, kAXPositionAttribute), let rawSize = ax(window, kAXSizeAttribute),
                  CFGetTypeID(rawPosition) == AXValueGetTypeID(), CFGetTypeID(rawSize) == AXValueGetTypeID() else { continue }
            var position = CGPoint.zero, size = CGSize.zero
            guard AXValueGetValue(unsafeBitCast(rawPosition, to: AXValue.self), .cgPoint, &position),
                  AXValueGetValue(unsafeBitCast(rawSize, to: AXValue.self), .cgSize, &size),
                  size.width > 100, size.height > 100 else { continue }
            let frame = CGRect(origin: position, size: size)
            let visible = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            guard visible.contains(where: { item in
                guard (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == agent.pid,
                      let raw = item[kCGWindowBounds as String] as? [String: Any],
                      let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary) else { return false }
                return abs(bounds.minX - frame.minX) <= 3 && abs(bounds.minY - frame.minY) <= 3 &&
                    abs(bounds.width - frame.width) <= 3 && abs(bounds.height - frame.height) <= 3
            }) else { continue }
            candidates.append(Dialog(window: window, button: button, texts: texts, buttonTitles: buttons.map(\.0), frame: frame))
        }
        guard candidates.count == 1 else { throw Refusal("uniqueVisibleStandardAppleOpenDialogRequired") }
        return candidates[0]
    }

    static func confirmFirstOpen(_ args: [String], observed: Identity, receipt: inout [String: Any]) throws -> Bool {
        guard console()["unlockedConsole"] as? Bool == true, AXIsProcessTrusted() else { throw Refusal("existingUnlockedAXSessionRequired") }
        let products = NSRunningApplication.runningApplications(withBundleIdentifier: "com.holdsnow.nearpane.alpha").filter { !$0.isTerminated }
        guard products.count == 1, products[0].processIdentifier == observed.pid, !products[0].isFinishedLaunching else {
            throw Refusal("singlePendingCandidateRequired")
        }
        let agents = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.coreservices.uiagent").filter { !$0.isTerminated }
        guard agents.count == 1 else { throw Refusal("uniqueAppleUIAgentRequired") }
        let agent = try identity(agents[0].processIdentifier)
        guard try canonical(agent.bundlePath) == "/System/Library/CoreServices/CoreServicesUIAgent.app",
              try staticHash(agent.bundlePath, requirement: "anchor apple and identifier \"com.apple.coreservices.uiagent\"") == agent.liveCDHash else {
            throw Refusal("AppleSystemDialogIdentityInvalid")
        }
        var observations: [[String: Any]] = []
        defer { receipt["observedSystemWindows"] = observations }
        let dialog = try standardDialog(agent, evidence: &observations)
        receipt["systemDialog"] = ["agent": agent.receipt, "texts": dialog.texts, "buttons": dialog.buttonTitles,
                                   "x": dialog.frame.minX, "y": dialog.frame.minY, "width": dialog.frame.width, "height": dialog.frame.height]
        let expected = try Expected(Array(args.prefix(7)))
        let currentAgent = try identity(agent.pid)
        guard expected.matches(try identity(observed.pid)), currentAgent.birthSeconds == agent.birthSeconds,
              currentAgent.birthMicros == agent.birthMicros, currentAgent.bundlePath == agent.bundlePath,
              currentAgent.liveCDHash == agent.liveCDHash else {
            throw Refusal("candidateOrSystemAgentChangedBeforeConfirmation")
        }
        let current = try standardDialog(agent, evidence: &observations)
        guard CFEqual(current.window, dialog.window), CFEqual(current.button, dialog.button),
              console()["unlockedConsole"] as? Bool == true else { throw Refusal("systemDialogChangedBeforeConfirmation") }
        receipt["issued"] = true
        receipt["actionAt"] = timestamp()
        let result = AXUIElementPerformAction(current.button, kAXPressAction as CFString)
        receipt["axError"] = result.rawValue
        receipt["accepted"] = result == .success
        receipt["outcome"] = "singleStandardFirstOpenRequestObserveLaunchSeparately"
        return result == .success
    }

    static func main() {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let args = Array(CommandLine.arguments.dropFirst())
        var receipt: [String: Any] = ["schema": 1, "command": args.first ?? "", "issued": false,
                                      "startedAt": timestamp(), "startedUptime": ProcessInfo.processInfo.systemUptime]
        var status: Int32 = 2
        do {
            guard let command = args.first, ["inspect", "inspect-release", "activate", "terminate", "inspect-installation-copy", "confirm-first-open"].contains(command),
                  args.count >= 2, let pid = pid_t(args[1]), pid > 1 else { throw Refusal("arguments") }
            receipt["console"] = console()
            let before = foreground()
            receipt["frontmostBefore"] = before
            receipt["currentAppPID"] = before["pid"] ?? NSNull()
            let observed = try identity(pid)
            receipt["target"] = observed.receipt
            if command == "inspect" || command == "inspect-release" {
                guard args.count == 2 else { throw Refusal("arguments") }
                if command == "inspect-release" { receipt["securedMetadata"] = observed.securedMetadata }
                receipt["ok"] = true
                status = 0
            } else if command == "inspect-installation-copy" || command == "confirm-first-open" {
                let expected = try Expected(Array(args.prefix(7)))
                guard expected.matches(observed) else { throw Refusal("observedIdentityMismatch") }
                receipt["installationCopy"] = try installationCopy(args, identity: observed)
                let ok = command == "inspect-installation-copy" ? true : try confirmFirstOpen(args, observed: observed, receipt: &receipt)
                receipt["ok"] = ok
                status = ok ? 0 : 3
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
