// Read-only installation smoke metadata. No launch, input, permissions request,
// preference writes or termination. public-000-session owns the sole quit request.
import AppKit
import ApplicationServices
import Darwin

@main @MainActor struct InstallObservation {
    static let names = ["nearpane", "lyrictile", "riftlet"]
    static var unreadableDirectories: [String] = []
    static func isProduct(_ value: String) -> Bool {
        let lower = value.lowercased()
        return names.contains { lower.contains($0) }
    }

    // Display names can describe the owning client of a system XPC service,
    // not the process itself. Use stable process identity whenever available.
    // The broad discovery predicate is retained for historical product names
    // in identifiers, executables and bundle names, including legacy helpers.
    static func isProductProcess(bundleID: String, executableName: String,
                                 bundleName: String, localizedName: String) -> Bool {
        let stableIdentity = [bundleID, executableName, bundleName].filter { !$0.isEmpty }
        if !stableIdentity.isEmpty {
            return stableIdentity.contains { isProduct($0) }
        }
        return isProduct(localizedName)
    }

    static func testProcessIdentity() {
        let cases: [(String, String, String, String, Bool)] = [
            ("com.holdsnow.nearpane.alpha", "NearpaneHost", "Nearpane.app", "Nearpane", true),
            ("com.holdsnow.nearpane.automation", "NearpaneAutomation", "", "", true),
            ("com.holdsnow.riftlet", "Riftlet", "Riftlet.app", "", true),
            ("com.holdsnow.lyrictile", "LyricTile", "LyricTile.app", "", true),
            ("com.example.custom", "NearpaneHost", "Other.app", "Other", true),
            ("", "", "Nearpane.app", "", true),
            ("", "", "", "Nearpane", true),
            ("com.apple.SafariPlatformSupport.Helper", "SafariPlatformSupport.Helper",
             "com.apple.SafariPlatformSupport.Helper.xpc", "Nearpane", false),
            ("com.apple.WebKit.WebContent", "WebContent", "WebContent.xpc", "Nearpane", false),
            ("com.example.other", "Other", "Other.app", "Nearpane document", false),
            ("", "", "", "Other", false)
        ]
        for (id, executable, bundle, name, expected) in cases {
            guard isProductProcess(bundleID: id, executableName: executable,
                                   bundleName: bundle, localizedName: name) == expected else {
                FileHandle.standardError.write(Data("Product process classification failed: \(id) / \(executable)\n".utf8))
                exit(1)
            }
        }
        print("PASS: \(cases.count) process-identity classification cases")
    }

    static func entries(in directory: URL) -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        do { return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) }
        catch { unreadableDirectories.append(directory.path); return [] }
    }

    static func existingData(in home: URL) -> [String] {
        let library = home.appendingPathComponent("Library")
        var found: [String] = []
        for name in ["Application Support", "Caches", "Preferences", "Preferences/ByHost",
                     "Containers", "Group Containers", "Application Scripts", "Saved Application State", "Logs"] {
            for entry in entries(in: library.appendingPathComponent(name)) where isProduct(entry.lastPathComponent) {
                found.append("Library/" + name + "/" + entry.lastPathComponent)
            }
        }
        for parent in ["Application Support/HOLDSNOW", "Caches/HOLDSNOW"] {
            for entry in entries(in: library.appendingPathComponent(parent)) where isProduct(entry.lastPathComponent) {
                found.append("Library/" + parent + "/" + entry.lastPathComponent)
            }
        }
        return found.sorted()
    }

    static func console() -> [String: Any] {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let sameUser = (session?[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid()
        let onConsole = session?[kCGSessionOnConsoleKey as String] as? Bool == true
        let loggedIn = session?[kCGSessionLoginDoneKey as String] as? Bool == true
        let locked = session?["CGSSessionScreenIsLocked"] as? Bool == true
        return ["available": session != nil, "sameUser": sameUser, "onConsole": onConsole,
                "loggedIn": loggedIn, "screenLocked": locked,
                "unlockedConsole": session != nil && sameUser && onConsole && loggedIn && !locked]
    }

    static func rect(_ value: CGRect) -> [String: Double] {
        ["x": value.minX, "y": value.minY, "width": value.width, "height": value.height]
    }

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--self-test"] {
            testProcessIdentity()
            return
        }
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        guard args.count == 1 || args.count == 2, ["preflight", "state"].contains(args[0]),
              args[0] == "preflight" || args.count == 2 else { exit(2) }
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let apps = NSWorkspace.shared.runningApplications.filter {
            isProductProcess(bundleID: $0.bundleIdentifier ?? "",
                             executableName: $0.executableURL?.lastPathComponent ?? "",
                             bundleName: $0.bundleURL?.lastPathComponent ?? "",
                             localizedName: $0.localizedName ?? "")
        }
        let processes: [[String: Any]] = apps.map {
            ["pid": $0.processIdentifier, "bundleID": $0.bundleIdentifier ?? "",
             "bundlePath": $0.bundleURL?.resolvingSymlinksInPath().path ?? "",
             "finishedLaunching": $0.isFinishedLaunching, "terminated": $0.isTerminated]
        }
        var result: [String: Any] = ["format": 1, "command": args[0], "uid": getuid(),
            "checkedAt": ISO8601DateFormatter().string(from: Date()), "home": home.path,
            "applicationSupport": support.path, "systemVersion": ProcessInfo.processInfo.operatingSystemVersionString,
            "osMajor": ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            "console": console(), "accessibilityGranted": AXIsProcessTrusted(),
            "productProcesses": processes, "visibleFrames": NSScreen.screens.map { rect($0.visibleFrame) }]
        if args[0] == "preflight" {
            let data = existingData(in: home)
            let installed = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
                .flatMap { entries(in: $0) }.filter {
                    isProduct($0.lastPathComponent) || isProduct(Bundle(url: $0)?.bundleIdentifier ?? "")
                }.map(\.path).sorted()
            result["existingProductData"] = data
            result["existingApplications"] = installed
            result["unreadableDirectories"] = unreadableDirectories
            result["cleanProductState"] = data.isEmpty && installed.isEmpty && processes.isEmpty && unreadableDirectories.isEmpty
        } else {
            let expected = URL(fileURLWithPath: args[1]).resolvingSymlinksInPath().path
            let matching = apps.filter { $0.bundleURL?.resolvingSymlinksInPath().path == expected }
            let pids = Set(matching.map(\.processIdentifier))
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
            result["windowServerReadable"] = windows != nil
            result["matchingPIDs"] = matching.map(\.processIdentifier)
            result["windows"] = (windows ?? []).compactMap { item -> [String: Any]? in
                guard let owner = item[kCGWindowOwnerPID as String] as? NSNumber, pids.contains(owner.int32Value),
                      let bounds = item[kCGWindowBounds as String] as? [String: Any],
                      let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
                return ["id": item[kCGWindowNumber as String] ?? NSNull(), "pid": owner,
                        "layer": item[kCGWindowLayer as String] ?? NSNull(), "bounds": rect(frame),
                        "onScreen": item[kCGWindowIsOnscreen as String] ?? NSNull()]
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]) else { exit(2) }
        FileHandle.standardOutput.write(data + Data([10]))
    }
}
