import AppKit
import ApplicationServices
import Darwin
import Security

/// macOS 26 can retain a display-sized Dock-level canvas while its only AX
/// child is the ordinary Dock list. This exact system plane is presentation
/// evidence only; it never admits an application window or a Space.
struct DockPresentationOwner: Equatable {
    static let executable = "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock"
    static let identifier = "com.apple.dock"

    struct Image: Equatable {
        let pid: Int32
        let birth: UInt64
        let executable: String
    }
    enum IdentifierRead: Equatable { case absent, value(String), unavailable }
    enum WindowsRead: Equatable { case unsupported, count(Int), unavailable }
    struct Child: Equatable {
        let pid: Int32?
        let role: String?
        let identifier: IdentifierRead
    }
    let image: Image

    init?(image: Image, liveAppleSignature: Bool, axOwner: Int32?, rootRole: String?,
          children: [Child]?, windows: WindowsRead) {
        guard image.pid > 1, image.birth > 0, image.executable == Self.executable,
              liveAppleSignature, axOwner == image.pid, rootRole == kAXApplicationRole,
              let children, children.count == 1, let child = children.first,
              child.pid == image.pid, child.role == kAXListRole, child.identifier == .absent,
              windows == .unsupported else { return nil }
        // The observed Dock explicitly does not publish AXWindows. Unsupported
        // is part of this exact AX shape, not a claim that an unreadable app has
        // zero windows. Extra groups (including mc/appexpose) never match.
        self.image = image
    }

    static func matching(_ before: Self?, _ after: Self?) -> Self? {
        guard let before, let after, before == after else { return nil }
        return before
    }

    @MainActor static func read(deadline: Double) -> Self? {
        guard ProcessInfo.processInfo.systemUptime < deadline, AXIsProcessTrusted() else { return nil }
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        guard matches.count == 1, let app = matches.first, !app.isTerminated,
              let image = readImage(app.processIdentifier), image.executable == executable,
              liveAppleDock(image.pid), ProcessInfo.processInfo.systemUptime < deadline else { return nil }
        let root = AXUIElementCreateApplication(image.pid)
        guard AXUIElementSetMessagingTimeout(root, 0.06) == .success else { return nil }
        func owner(_ element: AXUIElement) -> Int32? {
            var pid: pid_t = 0
            return AXUIElementGetPid(element, &pid) == .success ? pid : nil
        }
        func string(_ element: AXUIElement, _ key: String) -> String? {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            var raw: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &raw) == .success,
                  let raw, CFGetTypeID(raw) == CFStringGetTypeID() else { return nil }
            return raw as? String
        }
        guard owner(root) == image.pid, string(root, kAXRoleAttribute) == kAXApplicationRole,
              ProcessInfo.processInfo.systemUptime < deadline else { return nil }
        var windows = 0
        guard AXUIElementGetAttributeValueCount(root, kAXWindowsAttribute as CFString, &windows) == .attributeUnsupported,
              ProcessInfo.processInfo.systemUptime < deadline else { return nil }
        var count = 0, afterCount = 0
        var raw: CFArray?, after: CFArray?
        let key = kAXChildrenAttribute as CFString
        guard AXUIElementGetAttributeValueCount(root, key, &count) == .success, count == 1,
              AXUIElementCopyAttributeValues(root, key, 0, 1, &raw) == .success,
              let children = raw as? [AXUIElement], children.count == 1, let child = children.first,
              AXUIElementSetMessagingTimeout(child, 0.06) == .success,
              owner(child) == image.pid, string(child, kAXRoleAttribute) == kAXListRole,
              ProcessInfo.processInfo.systemUptime < deadline else { return nil }
        var childIdentifier: CFTypeRef?
        let identifierStatus = AXUIElementCopyAttributeValue(child, kAXIdentifierAttribute as CFString, &childIdentifier)
        guard identifierStatus == .noValue || identifierStatus == .attributeUnsupported,
              ProcessInfo.processInfo.systemUptime < deadline,
              AXUIElementGetAttributeValueCount(root, key, &afterCount) == .success, afterCount == count,
              AXUIElementCopyAttributeValues(root, key, 0, 1, &after) == .success,
              let raw, let after, CFEqual(raw, after), ProcessInfo.processInfo.systemUptime < deadline,
              readImage(image.pid) == image, !app.isTerminated else { return nil }
        return Self(image: image, liveAppleSignature: true, axOwner: image.pid, rootRole: kAXApplicationRole,
            children: [.init(pid: image.pid, role: kAXListRole, identifier: .absent)], windows: .unsupported)
    }

    private static func readImage(_ pid: Int32) -> Image? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(), info.pbi_start_tvsec > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0 else { return nil }
        return .init(pid: pid, birth: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec,
                     executable: String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
    }

    private static func liveAppleDock(_ pid: Int32) -> Bool {
        var code: SecCode?, requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &code) == errSecSuccess,
              let code, SecRequirementCreateWithString("anchor apple and identifier \"com.apple.dock\"" as CFString,
                  [], &requirement) == errSecSuccess, let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
