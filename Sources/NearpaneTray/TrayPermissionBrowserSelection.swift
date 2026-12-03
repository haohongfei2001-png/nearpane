import AppKit
import Darwin
import RiftletAdapters
import RiftletCore

/// Settings authorization addresses a browser process, never a page or draft.
/// Headless Chrome/Edge instances can register as regular applications too.
enum TrayPermissionBrowserSelection {
    struct Candidate {
        let identity: PermissionBrowserIdentity
        let headless: Bool?
    }

    static func select(_ candidates: [Candidate], foregroundPID: pid_t?) -> PermissionBrowserIdentity? {
        // Unknown launch arguments retain the existing ambiguity protection.
        // Never reinterpret failed inspection as proof of an interactive process.
        PermissionBrowserIdentity.select(candidates.filter { $0.headless != true }.map(\.identity),
                                         foregroundPID: foregroundPID, expectedSession: nil)
    }

    @MainActor static func selectBrowser(_ browser: AttachmentBrowser)
        -> (AutomationPermissionState?, PermissionBrowserIdentity?) {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.rawValue) != nil else {
            return (.browserNotInstalled, nil)
        }
        let candidates = NSRunningApplication.runningApplications(withBundleIdentifier: browser.rawValue).compactMap { app -> Candidate? in
            guard let process = ChromeProcessIdentity.read(pid: app.processIdentifier, applicationID: browser.rawValue) else { return nil }
            let headless = headlessLaunch(process)
            guard process.isCurrent() else { return nil }
            return Candidate(identity: PermissionBrowserIdentity(process: process), headless: headless)
        }
        guard candidates.contains(where: { $0.headless != true }) else { return (.browserNotRunning, nil) }
        let chosen = select(candidates, foregroundPID: NSWorkspace.shared.frontmostApplication?.processIdentifier)
        return (chosen == nil ? .unavailable : nil, chosen)
    }

    static func hasHeadlessSwitch(_ arguments: [String]) -> Bool {
        for argument in arguments.dropFirst() {
            if argument == "--" { break }
            if argument == "--headless" || argument.hasPrefix("--headless=") { return true }
        }
        return false
    }

    private static func headlessLaunch(_ process: ChromeProcessIdentity) -> Bool? {
        guard process.isCurrent() else { return nil }
        var owner = proc_bsdinfo()
        let ownerSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(process.pid, PROC_PIDTBSDINFO, 0, &owner, ownerSize) == ownerSize,
              owner.pbi_pid == UInt32(process.pid), owner.pbi_uid == getuid() else { return nil }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, process.pid]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0,
              size > MemoryLayout<Int32>.size, size <= 1_048_576 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, UInt32(mib.count), &bytes, &size, nil, 0) == 0,
              size <= bytes.count, process.isCurrent() else { return nil }
        return launchArguments(Array(bytes.prefix(size))).map(hasHeadlessSwitch)
    }

    // KERN_PROCARGS2 contains argc, executable path, NUL padding, argv, then
    // environment strings. Decode exactly argc arguments; never read/log env.
    static func launchArguments(_ bytes: [UInt8]) -> [String]? {
        let integerSize = MemoryLayout<Int32>.size
        guard bytes.count > integerSize else { return nil }
        let argc = bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard (1...4096).contains(argc) else { return nil }
        var cursor = integerSize
        guard let executableEnd = bytes[cursor...].firstIndex(of: 0) else { return nil }
        cursor = executableEnd + 1
        while cursor < bytes.count, bytes[cursor] == 0 { cursor += 1 }
        var arguments: [String] = []
        for _ in 0..<argc {
            guard cursor < bytes.count, let end = bytes[cursor...].firstIndex(of: 0),
                  let value = String(bytes: bytes[cursor..<end], encoding: .utf8) else { return nil }
            arguments.append(value)
            cursor = end + 1
        }
        return arguments
    }
}
