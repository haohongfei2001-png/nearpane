#if canImport(SaytileKit)
import AppKit
import NearpaneCore
import NearpaneUI
import Security
import SwiftUI

private final class PassiveManagementPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Explicit, marked acceptance runs drive the same service and Settings content as Finder launches.
@MainActor final class NativeManagementAcceptance {
    private let panel: NSPanel
    private var timer: Timer?
    private var sequence = 0
    private struct Request: Decodable { let run: String, sequence: Int, action: String }

    init(session: NativeAcceptanceSession, display: String, host: HostSession, manager: CandidateWorkRect) throws {
        let single = CommandLine.arguments.dropFirst().first == "--native-acceptance-single-ordinary"
        let expectedCount = single ? 1 : 2
        guard let epoch = ProcessInfo.processInfo.environment["NEARPANE_ACCEPTANCE_RUN"],
              UUID(uuidString: epoch) != nil, NSScreen.screens.count == expectedCount, let screen = NSScreen.screens.last,
              SystemScreens.geometry().last?.id == display,
              single || screen.frame.intersection(NSScreen.screens[0].frame).isEmpty else { throw CocoaError(.featureUnsupported) }
        let sizing = ProcessInfo.processInfo.environment["NEARPANE_SIZE_ACCEPTANCE"] == session.directory.lastPathComponent
        let moduleSizing = sizing && ProcessInfo.processInfo.environment["NEARPANE_MODULE_SIZE_ACCEPTANCE"] == session.directory.lastPathComponent
        let admission = ProcessInfo.processInfo.environment["NEARPANE_ADMISSION_ACCEPTANCE"] == session.directory.lastPathComponent
        let env = ProcessInfo.processInfo.environment
        let trial = env["NEARPANE_ORDINARY_ACCEPTANCE"] == session.directory.lastPathComponent
        guard !single || trial && admission && !sizing else { throw CocoaError(.featureUnsupported) }
        var owners = [AdmissionFixtureOwner]()
        if trial {
            guard admission, !sizing, let first = env["NEARPANE_ORDINARY_PID"] else { throw CocoaError(.featureUnsupported) }
            var targets: [(String, AdmissionFixtureOwner.Kind)] = [(first, .documents)]
            if let peer = env["NEARPANE_PALETTE_PID"] {
                targets.append((peer, .palette))
            }
            for (raw, kind) in targets {
                guard let pid = Int32(raw), pid > 1, !owners.contains(where: { $0.pid == pid }),
                      let owner = Self.ownedStandardFixture(pid: pid, kind: kind) else { throw CocoaError(.featureUnsupported) }
                owners.append(owner)
            }
            manager.restrictOrdinaryAcceptance(to: display)
            if env["NEARPANE_DESKTOP_TILING_TRIAL"] == session.directory.lastPathComponent {
                guard manager.enrollDesktopTrial(owners, display: display) else { throw CocoaError(.featureUnsupported) }
            }
        }
        let originalSizes = host.configuration.displays[display] ?? .init()
        guard !(sizing && admission) else { throw CocoaError(.featureUnsupported) }
        // On this rotated display the OS can move a newly ordered panel inward (the live
        // witness was x=-681 for a 690 pt window). Leave space at both edges and
        // keep the continuous, independent containment check after ordering.
        let safeAdmissionWidth = min(580, screen.visibleFrame.width - 2 * 100)
        guard !admission || safeAdmissionWidth >= 480 else { throw CocoaError(.featureUnsupported) }
        let width = admission ? safeAdmissionWidth : sizing ? min(610, screen.visibleFrame.width) : 540
        let height = admission ? min(1080, screen.visibleFrame.height - (single ? 100 : 0)) : sizing ? min(900, screen.visibleFrame.height) : 400
        let rect = CGRect(x: screen.visibleFrame.midX - width / 2, y: screen.visibleFrame.midY - height / 2,
                          width: width, height: height).integral
        guard screen.visibleFrame.contains(rect) else { throw CocoaError(.featureUnsupported) }
        panel = PassiveManagementPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .titled], backing: .buffered, defer: true)
        panel.title = sizing ? "Nearpane 设置 · 外观与尺寸" : "Nearpane 设置 · 窗口管理"
        panel.hidesOnDeactivate = false; panel.ignoresMouseEvents = true; panel.isReleasedWhenClosed = false
        if sizing, let target = SystemScreens.geometry().first(where: { $0.id == display }) {
            panel.contentView = NSHostingView(rootView: WorkspaceDisplaySettings(host: host, screens: [target],
                request: { _ in }, dismiss: { _ in }, initialMetric: moduleSizing ? .modulePadding : .reservedWidth,
                stillCurrent: { SystemScreens.geometry().last == $0 }))
        } else {
            let content = NSHostingView(rootView: CandidateWorkRectView(session: manager, host: host, admissionFixtureOnly: admission, showsTestTools: true, owners: owners))
            if admission { content.sizingOptions = [] }
            panel.contentView = content
        }
        panel.setFrame(rect, display: false)
        guard screen.visibleFrame.contains(panel.frame) else { throw CocoaError(.featureUnsupported) }
        if single {
            panel.collectionBehavior = [.canJoinAllApplications]
            panel.orderBack(nil)
        } else {
            panel.orderFrontRegardless()
        }
        let directory = session.directory
        let id = panel.windowNumber
        try JSONEncoder().encode(id).write(to: directory.appendingPathComponent("management-panel-" + epoch + ".json"), options: .withoutOverwriting)
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard NSScreen.screens.count == expectedCount, SystemScreens.geometry().last?.id == display,
                      NSScreen.screens.last?.visibleFrame.contains(self.panel.frame) == true, !self.panel.isKeyWindow, !self.panel.isMainWindow
                else {
                    if admission {
                        struct Refusal: Encodable { let count: Int, expectedDisplay: Bool, contained: Bool, key: Bool, main: Bool, frame: CGRect }
                        let proof = Refusal(count: NSScreen.screens.count, expectedDisplay: SystemScreens.geometry().last?.id == display,
                            contained: NSScreen.screens.last?.visibleFrame.contains(self.panel.frame) == true,
                            key: self.panel.isKeyWindow, main: self.panel.isMainWindow, frame: self.panel.frame)
                        try? JSONEncoder().encode(proof).write(to: directory.appendingPathComponent("settings-refusal-" + epoch + ".json"), options: .withoutOverwriting)
                    }
                    self.stop(); NSApp.terminate(nil); return
                }
                guard let data = try? Data(contentsOf: directory.appendingPathComponent("management-request.json")),
                      let req = try? JSONDecoder().decode(Request.self, from: data), req.run == epoch, req.sequence == self.sequence + 1 else { return }
                self.sequence = req.sequence
                if moduleSizing && !["quit", "hide", "show"].contains(req.action) {
                    self.stop(); NSApp.terminate(nil); return
                }
                // Rehearsal can create/close only the separately registered synthetic fixtures.
                // Never grant, enable, retry or invoke the AX frame writer in this mode.
                let idleReview = trial && env["NEARPANE_ORDINARY_IDLE_ACCEPTANCE"] == session.directory.lastPathComponent
                if trial && !["hide","show","quit","docked","floating","icon","normal-size"].contains(req.action)
                    && !(idleReview && req.action == "exclude-sample-app") {
                    self.stop(); NSApp.terminate(nil); return
                }
                if admission && !trial && !["open", "close", "exclude-last", "include-last", "hide", "show", "quit"].contains(req.action) {
                    self.stop(); NSApp.terminate(nil); return
                }
                switch req.action {
                case "exclude-sample-app" where idleReview:
                    var rules = host.workspacePreferencesDraft
                    rules.excludedApps.insert("net.example.standard-documents")
                    guard await host.setWorkspacePreferences(rules) else { self.stop(); NSApp.terminate(nil); return }
                case "enable","disable","pause","resume","retry","open","close","adopt","pair 62 original":
                    manager.send(req.action)
                case "hide","show": await host.setSurfaceHidden(req.action == "hide")
                case "docked", "floating":
                    guard let main = SystemScreens.geometry().first?.id, single || main != display else { return }
                    if !single { await host.setPlacement(edge: host.configuration.edge, displayID: main) }
                    var settings = host.configuration.displays[display] ?? .init()
                    settings.placement = req.action == "floating" ? .floating : .docked
                    await host.setDisplaySettings(settings, id: display)
                case "icon" where trial, "normal-size" where trial:
                    var settings = host.configuration.displays[display] ?? .init()
                    for key: DisplayMetric in [.panelWidth, .panelHeight] {
                        settings.measures[key] = req.action == "icon" ? Measure(20) : originalSizes.measures[key]
                    }
                    // Changing the tool's visual size alone must not release the committed WorkRect.
                    if settings.measures[.reservedWidth] == nil {
                        settings.measures[.reservedWidth] = originalSizes.measures[.reservedWidth] ?? originalSizes.measures[.panelWidth] ?? DisplayMetric.panelWidth.factory
                    }
                    await host.setDisplaySettings(settings, id: display)
                case "tight-reserve", "reset-reserve":
                    var settings = host.configuration.displays[display] ?? .init()
                    settings.measures[.reservedWidth] = req.action == "tight-reserve" ? Measure(95, .percent) : nil
                    await host.setDisplaySettings(settings, id: display)
                case "exclude-last", "include-last":
                    if let id = manager.windows.last {
                        var prefs = host.configuration.workspaces
                        prefs.windows[id] = req.action == "exclude-last" ? .exclude : nil
                        await host.setWorkspacePreferences(prefs)
                    }
                case "quit": NSApp.terminate(nil)
                default: break
                }
                try? JSONEncoder().encode(req.sequence).write(to: directory.appendingPathComponent("management-ack-" + epoch + ".json"), options: .atomic)
            }
        }
        self.timer = timer; RunLoop.main.add(timer, forMode: .common)
    }
    private static func birth(_ pid: Int32) -> UInt64? {
        var b = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: b))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, size) == size,
              b.pbi_pid == UInt32(pid), b.pbi_uid == getuid() else { return nil }
        return b.pbi_start_tvsec * 1_000_000 + b.pbi_start_tvusec
    }
    static func ownedStandardFixture(pid: Int32, kind: AdmissionFixtureOwner.Kind) -> AdmissionFixtureOwner? {
        guard let launch = birth(pid), let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular,
              !app.isTerminated, let executable = app.executableURL?.resolvingSymlinksInPath(),
              let owner = AdmissionFixtureOwner(kind: kind, pid: pid, launch: launch, bundle: app.bundleIdentifier,
                                                resolvedExecutable: executable) else { return nil }
        var guest: SecCode?, disk: SecStaticCode?, live: SecStaticCode?
        let flags = SecCSFlags()
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, flags, &guest) == errSecSuccess,
              let guest, SecCodeCheckValidity(guest, flags, nil) == errSecSuccess,
              SecCodeCopyStaticCode(guest, flags, &live) == errSecSuccess,
              SecStaticCodeCreateWithPath(executable as CFURL, flags, &disk) == errSecSuccess else { return nil }
        func digest(_ code: SecStaticCode?) -> Data? {
            guard let code else { return nil }
            var info: CFDictionary?
            guard SecCodeCopySigningInformation(code, .init(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
                  let row = info as? [String:Any], row[kSecCodeInfoIdentifier as String] as? String == app.bundleIdentifier else { return nil }
            return row[kSecCodeInfoUnique as String] as? Data
        }
        guard let identity = digest(live), !identity.isEmpty, identity == digest(disk), birth(pid) == launch else { return nil }
        return owner
    }
    func stop() { timer?.invalidate(); panel.orderOut(nil); panel.close() }
}
#endif
