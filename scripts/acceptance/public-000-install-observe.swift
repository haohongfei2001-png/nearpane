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

    static func isProductIdentity(bundleID: String, bundleName: String, executableName: String) -> Bool {
        // Shared system services can inherit the client's localized display name.
        // Identify our applications from their bundle/executable identity instead.
        isProduct(bundleID) || isProduct(bundleName) || isProduct(executableName)
    }

    static func processMetadata(_ app: NSRunningApplication) -> [String: Any] {
        let bundle = app.bundleURL?.resolvingSymlinksInPath()
        let executable = app.executableURL?.resolvingSymlinksInPath()
        let bundleID = app.bundleIdentifier ?? ""
        return ["pid": app.processIdentifier, "bundleID": bundleID,
                "bundlePath": bundle?.path ?? "", "executablePath": executable?.path ?? "",
                "localizedName": app.localizedName ?? "",
                "productIdentity": isProductIdentity(bundleID: bundleID, bundleName: bundle?.lastPathComponent ?? "",
                                                     executableName: executable?.lastPathComponent ?? ""),
                "finishedLaunching": app.isFinishedLaunching, "terminated": app.isTerminated]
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
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 1 || args.count == 2, ["preflight", "state"].contains(args[0]),
              args[0] == "preflight" || args.count == 2 else { exit(2) }
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let observations = NSWorkspace.shared.runningApplications.map { ($0, processMetadata($0)) }
        let products = observations.filter { $0.1["productIdentity"] as? Bool == true }
        let apps = products.map { $0.0 }
        let processes = products.map { $0.1 }
        var result: [String: Any] = ["format": 1, "command": args[0], "uid": getuid(),
            "checkedAt": ISO8601DateFormatter().string(from: Date()), "home": home.path,
            "applicationSupport": support.path, "systemVersion": ProcessInfo.processInfo.operatingSystemVersionString,
            "osMajor": ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            "console": console(), "accessibilityGranted": AXIsProcessTrusted(),
            "applicationSnapshot": observations.map { $0.1 },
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
