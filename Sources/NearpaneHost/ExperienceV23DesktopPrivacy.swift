#if DEBUG && canImport(RiftletCore)
import AppKit
import CoreGraphics
import Darwin
import Foundation
import Security

/// A bounded native-fixture presentation, never a preference or TCC mutation.
/// Window identity tests run with the Dock visible before entering this scope.
@MainActor enum ExperienceV23DesktopPrivacy {
    private static let errorDomain = "Nearpane.ExperienceV23.DesktopPrivacy"

    @MainActor final class Scope {
        private let original: NSApplication.PresentationOptions
        private var restored = false
        fileprivate(set) var receipt: [String: Any] = [:]
        init(original: NSApplication.PresentationOptions) { self.original = original }
        func restore() {
            guard !restored else { return }
            restored = true
            NSApp.presentationOptions = original
        }
    }

    static func begin() async throws -> Scope {
        let original = NSApp.presentationOptions
        let scope = Scope(original: original)
        var admitted = false
        defer { if !admitted { scope.restore() } }
        var requested = original
        requested.remove(.autoHideDock)
        requested.insert(.hideDock)
        NSApp.presentationOptions = requested
        NSApp.activate(ignoringOtherApps: true)
        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
        var dock: [[String: Any]] = []
        while ContinuousClock.now < deadline {
            guard let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]], !rows.isEmpty else {
                throw failure("WindowServer unavailable while verifying the fixture presentation", detail: [:])
            }
            dock = rows.filter { ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == Int(CGWindowLevelForKey(.dockWindow)) }
            if NSApp.isActive, NSApp.currentSystemPresentationOptions.contains(.hideDock), dock.isEmpty {
                scope.receipt = ["scope": "Owned region/full-screen and visual fixture only; window-selection regression ran with Dock visible",
                    "preferencesChanged": false, "originalPresentationOptions": original.rawValue,
                    "currentSystemPresentationOptions": NSApp.currentSystemPresentationOptions.rawValue,
                    "applicationActive": true, "onscreenDockLayerWindows": 0,
                    "restore": "Caller restores the original application presentation options on every exit"]
                admitted = true
                return scope
            }
            try await Task.sleep(for: .milliseconds(80))
        }
        throw failure("Temporary Dock hiding did not take effect; no protected screenshot was requested",
            detail: ["applicationActive": NSApp.isActive,
                "currentSystemPresentationOptions": NSApp.currentSystemPresentationOptions.rawValue,
                "onscreenDockLayerWindows": dock.map { windowMetadata($0) }])
    }

    /// A system surface is not exempt merely because of its owner name or layer.
    /// It must fit completely inside a real menu strip and belong to this process
    /// or an exact Apple platform executable with a valid live Apple signature.
    static func allowsSystemMenuWindow(_ row: [String: Any]) -> Bool {
        guard NSApp.isActive, NSApp.currentSystemPresentationOptions.contains(.hideDock),
              let layer = (row[kCGWindowLayer as String] as? NSNumber)?.intValue,
              [NSWindow.Level.mainMenu.rawValue, NSWindow.Level.statusBar.rawValue].contains(layer),
              let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid > 0,
              let frame = bounds(row), frame.width > 0, frame.height > 0,
              let primary = NSScreen.screens.first else { return false }
        let appKit = CGRect(x: frame.minX, y: primary.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
        let measuredMenuHeight = max(NSApp.mainMenu?.menuBarHeight ?? 0, NSStatusBar.system.thickness)
        guard measuredMenuHeight.isFinite, measuredMenuHeight > 0,
              NSScreen.screens.contains(where: { screen in
                  let height = max(screen.frame.maxY - screen.visibleFrame.maxY, measuredMenuHeight)
                  guard height > 0, height < screen.frame.height else { return false }
                  let strip = CGRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: screen.frame.width, height: height)
                  return strip.contains(appKit)
              }) else { return false }
        if pid == getpid() { return true }
        return verifiedAppleMenuOwner(pid)
    }

    private static func verifiedAppleMenuOwner(_ pid: pid_t) -> Bool {
        func executable() -> String? {
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
            let path = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            return URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        }
        let allowed = [
            "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/Resources/WindowServer": "com.apple.WindowServer",
            "/System/Library/CoreServices/SystemUIServer.app/Contents/MacOS/SystemUIServer": "com.apple.systemuiserver",
            "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter": "com.apple.controlcenter"
        ]
        guard let before = executable(), let identifier = allowed[before] else { return false }
        var code: SecCode?, requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &code) == errSecSuccess,
              let code, SecRequirementCreateWithString(("anchor apple and identifier \"" + identifier + "\"") as CFString,
                  [], &requirement) == errSecSuccess, let requirement,
              SecCodeCheckValidity(code, [], requirement) == errSecSuccess,
              executable() == before else { return false }
        return true
    }

    static func obstruction(_ row: [String: Any]) -> NSError {
        failure("Unapproved visible surface overlaps the protected capture; no screenshot was requested", detail: windowMetadata(row))
    }

    static func failureMetadata(_ error: Error) -> [String: Any]? {
        let failure = error as NSError
        return failure.domain == errorDomain ? failure.userInfo["windowServerEvidence"] as? [String: Any] : nil
    }

    private static func failure(_ reason: String, detail: [String: Any]) -> NSError {
        NSError(domain: errorDomain, code: 1, userInfo: [NSLocalizedDescriptionKey: reason, "windowServerEvidence": detail])
    }

    private static func bounds(_ row: [String: Any]) -> CGRect? {
        guard let values = row[kCGWindowBounds as String] as? [String: Any] else { return nil }
        var frame = CGRect.zero
        guard CGRectMakeWithDictionaryRepresentation(values as CFDictionary, &frame),
              frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.height.isFinite else { return nil }
        return frame
    }

    private static func windowMetadata(_ row: [String: Any]) -> [String: Any] {
        let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0
        return ["windowID": (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0,
            "ownerPID": (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0,
            "layer": (row[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1,
            "alpha": alpha.isFinite ? alpha : 0,
            "quartzBounds": bounds(row).map(NSStringFromRect) ?? "unavailable",
            "titlesRetained": false]
    }
}
#endif
