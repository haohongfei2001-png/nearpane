import AppKit
import ApplicationServices
import Darwin
import Security

/// The system Screenshot agent can retain a display-sized, CG-alpha-one surface
/// after its interactive UI has disappeared. This describes only that exact live
/// agent in its noninteractive state, never an ordinary desktop or a Space.
struct ScreenshotPresentationOwner: Equatable {
    static let executable = "/System/Library/CoreServices/screencaptureui.app/Contents/MacOS/screencaptureui"
    static let identifier = "com.apple.screencaptureui"

    struct Image: Equatable {
        let pid: Int32
        let birth: UInt64
        let executable: String
    }
    let image: Image

    init?(image: Image, liveAppleSignature: Bool, axOwner: Int32?, frontmost: Bool?,
          windows: Int?, children: Int?) {
        guard image.pid > 1, image.birth > 0, image.executable == Self.executable,
              liveAppleSignature, axOwner == image.pid, frontmost == false,
              windows == 0, children == 0 else { return nil }
        self.image = image
    }

    /// Both observations bracket the original two CG inventories. A missing or
    /// replaced process, signature failure, or newly interactive UI grants nothing.
    static func matching(_ before: Self?, _ after: Self?) -> Self? {
        guard let before, let after, before == after else { return nil }
        return before
    }

    @MainActor static func read(deadline: Double) -> Self? {
        guard ProcessInfo.processInfo.systemUptime < deadline, AXIsProcessTrusted() else { return nil }
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        guard matches.count == 1, let app = matches.first, !app.isTerminated,
              let before = readImage(app.processIdentifier), before.executable == executable,
              isLiveAppleScreenshot(before.pid), ProcessInfo.processInfo.systemUptime < deadline else { return nil }
        let root = AXUIElementCreateApplication(before.pid)
        var owner: pid_t = 0
        guard AXUIElementSetMessagingTimeout(root, 0.06) == .success,
              AXUIElementGetPid(root, &owner) == .success, owner == before.pid else { return nil }
        func value(_ name: CFString) -> CFTypeRef? {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            var raw: CFTypeRef?
            guard AXUIElementCopyAttributeValue(root, name, &raw) == .success else { return nil }
            return raw
        }
        func count(_ name: CFString) -> Int? {
            guard let raw = value(name), CFGetTypeID(raw) == CFArrayGetTypeID() else { return nil }
            return CFArrayGetCount(raw as! CFArray)
        }
        guard let rawFrontmost = value(kAXFrontmostAttribute as CFString),
              CFGetTypeID(rawFrontmost) == CFBooleanGetTypeID(), let frontmost = rawFrontmost as? Bool,
              let windows = count(kAXWindowsAttribute as CFString),
              let children = count(kAXChildrenAttribute as CFString),
              ProcessInfo.processInfo.systemUptime < deadline,
              readImage(before.pid) == before, !app.isTerminated else { return nil }
        return Self(image: before, liveAppleSignature: true, axOwner: owner,
                    frontmost: frontmost, windows: windows, children: children)
    }

    private static func readImage(_ pid: pid_t) -> Image? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(), info.pbi_start_tvsec > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0 else { return nil }
        return .init(pid: pid, birth: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec,
                     executable: String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
    }

    private static func isLiveAppleScreenshot(_ pid: pid_t) -> Bool {
        var code: SecCode?, requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &code) == errSecSuccess,
              let code, SecRequirementCreateWithString(("anchor apple and identifier \"" + identifier + "\"") as CFString,
                  [], &requirement) == errSecSuccess, let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
