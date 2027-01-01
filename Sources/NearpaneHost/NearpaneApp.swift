import AppKit
import OSLog
import Combine
import CryptoKit
import SwiftUI
import NearpaneCore
import NearpaneUI
#if canImport(SaytileKit) && canImport(RiftletAdapters)
import SaytileKit
import RiftletAdapters
import NearpaneTray
#endif

@main
struct NearpaneApp {
    @MainActor static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if IndependentStageAcceptanceHost.startIfRequested(args) { return }
        // A dedicated, separately signed QA bundle accepts only its sealed nonce
        // and the isolated R4 entry. Opening it from Finder never starts daily UI.
        if Bundle.main.object(forInfoDictionaryKey: "NearpaneNativeMergeFixtureProtocol") != nil {
            #if DEBUG
            guard args.count == 2, ["--native-acceptance-apple-merge","--native-acceptance-apple-merge-once","--native-acceptance-apple-focus-cycle"].contains(args[0]),
                  Bundle.main.object(forInfoDictionaryKey: "NearpaneNativeMergeNonce") as? String == args[1],
                  Bundle.main.object(forInfoDictionaryKey: "NearpaneReadOnlyGuardianProtocol") == nil
            else { exit(2) }
            #else
            exit(2)
            #endif
        }
        // A signed internal reader may be opened from Finder. Never enter the daily UI or profile.
        if Bundle.main.object(forInfoDictionaryKey: "NearpaneReadOnlyGuardianProtocol") != nil {
            guard Bundle.main.bundleIdentifier == "com.holdsnow.nearpane.host",
                  args.first == "--read-stage-engine-scope",
                  Array(args.dropFirst(2)) == ["--private-receipt", "--await-registered-window"]
            else { exit(2) }
        }
        if args.first == "--read-stage-engine-scope" {
            guard (2...5).contains(args.count), let challenge = UUID(uuidString: args[1]) else { exit(2) }
            let options = Set(args.dropFirst(2))
            let deferred = options.contains("--await-registered-window")
            let spacesCycle = options.contains("--enrolled-spaces-cycle")
            let ownCanary = options.contains("--installed-spaces-canary")
            let interactiveSpaces = options.contains("--interactive-spaces-cycle")
            let interactive = options.contains("--interactive-window-pair") || interactiveSpaces
            guard options.count == args.count-2,
                  options.isSubset(of: ["--registered-window","--private-receipt","--await-registered-window","--enrolled-spaces-cycle","--installed-spaces-canary","--interactive-window-pair","--interactive-spaces-cycle"]),
                  !deferred || (options.contains("--private-receipt") && !options.contains("--registered-window")),
                  !ownCanary || options == ["--private-receipt","--installed-spaces-canary"],
                  !interactive || options == ["--private-receipt", interactiveSpaces ? "--interactive-spaces-cycle" : "--interactive-window-pair"],
                  !spacesCycle || deferred,
                  !(spacesCycle || ownCanary || interactive) || (Bundle.main.bundleURL.resolvingSymlinksInPath().path == "/Applications/Nearpane.app" &&
                      Bundle.main.bundleIdentifier == "com.holdsnow.nearpane.alpha") else { exit(2) }
            let channel: StageScopeReply?
            let fixture: StageEngineHostScope.Fixture?
            do {
                channel = options.contains("--private-receipt") ? try StageScopeReply(challenge) : nil
                fixture = options.contains("--registered-window") ? try StageEnginePackageProbe.enrolledFixture(channel) : nil
            } catch { exit(2) }
            let application = NSApplication.shared
            if application.activationPolicy() != .prohibited { _ = application.setActivationPolicy(.prohibited) }
            guard application.activationPolicy() == .prohibited else { exit(3) }
            Task { exit(await StageEnginePackageProbe.readScope(challenge: challenge, fixture: fixture, channel: channel,
                                                                awaitRegistration: deferred, enrolledSpacesCycle: spacesCycle,
                                                                ownSpacesCanary: ownCanary, interactivePair: interactive, interactiveSpaces: interactiveSpaces)) }
            RunLoop.main.run()
            return
        }
        if args.first == "--verify-stage-window-engine" || args.first == "--probe-stage-window-engine" {
            let observe = args.first == "--probe-stage-window-engine"
            let challenge = args.count == 2 ? UUID(uuidString: args[1]) : nil
            guard args.count == 1 || (observe && challenge != nil) else { exit(2) }
            Task { exit(await StageEnginePackageProbe.run(observeSystem: observe, challenge: challenge)) }
            RunLoop.main.run()
            return
        }
        if args == ["--check-helper-runtime"] {
            do {
                let child = Process()
                child.executableURL = try BundledAutomation.executable()
                child.arguments = ["--self-check"]
                try child.run()
                child.waitUntilExit()
                exit(child.terminationStatus)
            } catch {
                print(error.localizedDescription)
                exit(3)
            }
        }
        #if canImport(SaytileKit)
        if args.first == "--upgrade-staged-voice" {
            guard CandidateProfile.selected, args.count == 2 else { exit(2) }
            let stage = URL(fileURLWithPath: args[1]).standardizedFileURL
            let work = stage.deletingLastPathComponent()
            let transactions = work.deletingLastPathComponent()
            let root = transactions.deletingLastPathComponent()
            guard stage.lastPathComponent == "generation", transactions.lastPathComponent == "transactions",
                  root.lastPathComponent == CandidateProfile.containerName,
                  UUID(uuidString: work.lastPathComponent)?.uuidString.lowercased() == work.lastPathComponent else { exit(2) }
            Task {
                do {
                    try ProfileLease.checkPath(stage)
                    let owned = try Data(contentsOf: work.appendingPathComponent("ownership.json"))
                    guard owned == (try Data(contentsOf: root.appendingPathComponent("transaction.json"))),
                          let tx = try JSONSerialization.jsonObject(with: owned) as? [String: Any],
                          tx["next"] as? String == work.lastPathComponent,
                          try CandidateProfile.inspectStores(in: stage)["voiceSchema"] == 5 else { exit(3) }
                    let store = try SaytileStore(directory: stage.appendingPathComponent("Nearpane/Voice"))
                    try await store.close()
                    guard try CandidateProfile.inspectStores(in: stage)["voiceSchema"] == 6 else { exit(3) }
                    exit(0)
                } catch { exit(3) }
            }
            dispatchMain()
        }
        if args.first == "--validate-import-configuration" {
            guard CandidateProfile.selected, args.count == 2 else { exit(2) }
            let file = URL(fileURLWithPath: args[1])
            let components = file.pathComponents
            guard components.count >= 7, Array(components.suffix(3)) == ["generation", "Nearpane", "host-configuration.json"],
                  components[components.count - 5] == "transactions",
                  components[components.count - 6] == CandidateProfile.containerName,
                  UUID(uuidString: components[components.count - 4])?.uuidString.lowercased() == components[components.count - 4] else { exit(2) }
            Task { @MainActor in
                do {
                    try ProfileLease.checkPath(file)
                    let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
                    guard attrs[.type] as? FileAttributeType == .typeRegular else { exit(3) }
                    let configuration = try await FileConfigurationStore(url: file).load()
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = .sortedKeys
                    try FileHandle.standardOutput.write(contentsOf: encoder.encode(configuration))
                    exit(0)
                } catch { exit(3) }
            }
            dispatchMain()
        }
        #endif
        if args.first == "--verify-bundled-resources" {
            guard Bundle.main.bundleURL.pathExtension == "app" else {
                FileHandle.standardError.write(Data("Resource check requires a packaged app.\n".utf8))
                exit(1)
            }
            if PublicReleasePreset.isActive {
                guard args.count == 1 else { exit(2) }
                do {
                    guard let catalogURL = Bundle.main.url(forResource: "OfficialModules", withExtension: "json"),
                          let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init),
                          let resourceURL = Bundle.main.resourceURL else { throw OfficialModuleError.catalog }
                    let catalog = try JSONDecoder().decode(OfficialModuleCatalog.self, from: Data(contentsOf: catalogURL)).validated(for: build)
                    for item in catalog.modules where item.preinstalled {
                        let archive = resourceURL.appendingPathComponent("BundledModules/" + item.archiveName)
                        let bytes = try Data(contentsOf: archive, options: .mappedIfSafe)
                        guard Int64(bytes.count) == item.byteCount,
                              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == item.sha256 else {
                            throw OfficialModuleError.integrity
                        }
                    }
                    print("Public catalog and bundled module archives verified. Installed module signatures are checked before every start.")
                    return
                } catch {
                    FileHandle.standardError.write(Data("Public bundled resources failed verification: \(error.localizedDescription)\n".utf8))
                    exit(1)
                }
            }
            #if canImport(SaytileKit) && canImport(RiftletAdapters)
            do {
                // Read and validate packaged files. No GUI, store, target, device or transport is created.
                _ = try CloudConnectionVerifier.bundledSample()
                // Apple Speech uses installed system resources; only optional engines ship catalog manifests.
                for id in LocalASRID.allCases where id != .apple { _ = try LocalModelManifest.load(id) }
                _ = try ChatGPTWebPageProgram.load()
                // Current Riftlet input no longer wraps historical observers.
                // Check the legacy resource separately without executing JS or
                // claiming that the two programs fit in one current input payload.
                _ = try LegacyWebObservationProgram.wrapping(WebPageProgram(
                    sourceID: "nearpane-resource-check-only",
                    functionSource: "function nearpaneResourceCheck(){return null;}"))
                print("Packaged Saytile and Riftlet resources verified.")
                if args.count > 1 {
                    if args.count == 4, args[1] == "--native-zh-assets", ["status", "prepare"].contains(args[3]) {
                        let session = try NativeAcceptanceSession(id: args[2], prepare: false)
                        Task { await session.reportChineseAssets(prepare: args[3] == "prepare") }
                        dispatchMain()
                    }
                    if args == ["--verify-bundled-resources", "--native-receipt-policy"] {
                        let data = FileHandle.standardInput.readData(ofLength: 1_048_577)
                        guard data.count <= 1_048_576, try TestReceiptPolicy.admits(data) else { exit(3) }
                        print("Domain receipt admitted.")
                        return
                    }
                    if #available(macOS 15.2, *), CandidateProfile.selected, args.count == 5, args[1] == "--selected-window-readback",
                       let pid = Int32(args[3]), let number = UInt32(args[4]) {
                        let session = try NativeAcceptanceSession(id: args[2], prepare: false)
                        _ = NSApplication.shared.setActivationPolicy(.prohibited)
                        guard let owner = NativeManagementAcceptance.ownedStandardFixture(pid: pid, kind: .documents) else {
                            throw CocoaError(.validationMissingMandatoryProperty)
                        }
                        Task { @MainActor in
                            do {
                                let receipt = try await SelectedPreviewReadback.run(owner: owner, number: number, support: session.support)
                                try receipt.write(to: session.directory.appendingPathComponent("selected-preview.json"), options: .withoutOverwriting)
                                exit(0)
                            } catch {
                                FileHandle.standardError.write(Data("Selected-window readback failed: \(error.localizedDescription)\n".utf8)); exit(3)
                            }
                        }
                        RunLoop.main.run()
                        return
                    }
                    if args.count == 4, args[1] == "--native-browser-identity", let pid = Int32(args[3]) {
                        _ = try NativeAcceptanceSession(id: args[2], prepare: false)
                        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").filter { !$0.isTerminated }
                        guard running.count == 1, running[0].processIdentifier == pid, let identity = ChromeProcessIdentity.read(pid: pid)
                        else { throw CocoaError(.validationMissingMandatoryProperty) }
                        print(identity.session)
                        return
                    }
                    guard args.count == 3 else { exit(2) }
                    if CandidateProfile.selected, args[1] == "--desktop-tiling-readiness" {
                        let session = try NativeAcceptanceSession(id: args[2], prepare: false)
                        _ = NSApplication.shared.setActivationPolicy(.prohibited)
                        Task { @MainActor in
                            do {
                                let proof = await CandidateWorkRect.desktopTilingReadiness()
                                try JSONEncoder().encode(proof).write(to: session.directory.appendingPathComponent("desktop-tiling-readiness.json"), options: .withoutOverwriting)
                                exit(0)
                            } catch { exit(3) }
                        }
                        RunLoop.main.run()
                        return
                    }
                    if CandidateProfile.selected, args[1] == "--selected-window-readiness" {
                        let session = try NativeAcceptanceSession(id: args[2], prepare: false)
                        _ = NSApplication.shared.setActivationPolicy(.prohibited)
                        let result = ["capture": CGPreflightScreenCaptureAccess(), "single": NSScreen.screens.count == 1]
                        try JSONEncoder().encode(result).write(to: session.directory.appendingPathComponent("preview-readiness.json"), options: .withoutOverwriting)
                        return
                    }
                    #if DEBUG && canImport(LyricPlayback) && canImport(LyricUI)
                    if CandidateProfile.selected, args[1] == "--native-player-probe" {
                        let session = try NativeAcceptanceSession(id: args[2], prepare: false)
                        Task { @MainActor in await NativeLyricsPlayerProbe.run(session); exit(0) }
                        RunLoop.main.run()
                        return
                    }
                    #endif
                    if CandidateProfile.selected, args[1] == "--native-settings-readback" {
                        let session = try NativeAcceptanceSession(id: args[2], prepare: false)
                        session.traceStartup("arguments-matched")
                        session.traceStartup("application-create-begin")
                        let application = NSApplication.shared
                        session.traceStartup("application-create-end")
                        // Exercise the same activation policy as the shipping menu-bar
                        // app. A regular app can be placed on a different Space.
                        let settingsExperience = ProcessInfo.processInfo.environment["NEARPANE_SETTINGS_EXPERIENCE"] == session.directory.lastPathComponent
                        application.setActivationPolicy(settingsExperience ? .accessory : .regular)
                        session.traceStartup("activation-policy-set")
                        Task { @MainActor in
                            session.traceStartup("task-entered")
                            do {
                                session.traceStartup("delegate-create-begin")
                                let delegate = HostAppDelegate()
                                session.traceStartup("delegate-create-end")
                                try await delegate.renderSettingsReadback(session)
                                session.traceStartup("readback-complete")
                                exit(0)
                            } catch {
                                session.traceStartup("readback-failed")
                                FileHandle.standardError.write(Data("Native product window readback failed: \(error)\n".utf8)); exit(3)
                            }
                        }
                        // Real window input needs AppKit's event dispatch, not
                        // only a run loop that services async polling tasks.
                        session.traceStartup("application-run-begin")
                        application.run()
                        session.traceStartup("application-run-returned")
                        return
                    }
                    if CandidateProfile.selected, args[1] == "--profile-acceptance-open" {
                        let session = try NativeAcceptanceSession(id: args[2], prepare: false)
                        Task {
                            var phase = "profile open"
                            do {
                                let (lease, generation) = try await CandidateProfile.open(in: session.directory)
                                phase = "profile readback"
                                let config = try await FileConfigurationStore(url: generation.appendingPathComponent("Nearpane/host-configuration.json"), activeProfile: true).load()
                                let counts = try CandidateProfile.inspectStores(in: generation, counts: true)
                                let result: [String: Any] = ["generation": generation.lastPathComponent, "path": generation.path, "counts": counts,
                                                             "configurationReadable": true, "hidden": config.surfaceHidden,
                                                             "clockTimeZoneID": config.clockTimeZoneID as Any? ?? NSNull()]
                                let data = try JSONSerialization.data(withJSONObject: result, options: .sortedKeys)
                                try withExtendedLifetime(lease) { try FileHandle.standardOutput.write(contentsOf: data + Data([10])) }
                                exit(0)
                            } catch { FileHandle.standardError.write(Data("Isolated \(phase) failed: \(error)\n".utf8)); exit(3) }
                        }
                        dispatchMain()
                    }
                    let blank = CandidateProfile.selected && args[1] == "--native-acceptance-prepare-draft"
                    guard blank || args[1] == "--native-acceptance-prepare" else { exit(2) }
                    let session = try NativeAcceptanceSession(id: args[2], prepare: true)
                    if CandidateProfile.selected {
                        Task {
                            do {
                                _ = try await CandidateProfile.prepareFixture(in: session.directory, examples: !blank)
                                print(session.directory.path)
                                exit(0)
                            } catch { FileHandle.standardError.write(Data("Candidate initialization: \(error)\n".utf8)); exit(3) }
                        }
                        dispatchMain()
                    }
                    print(session.directory.path)
                }
            } catch {
                FileHandle.standardError.write(Data("Unable to verify packaged resources or prepare the requested fixture.\n".utf8))
                exit(1)
            }
            #else
            print("Foundation-only resource check; no embedded domains.")
            #endif
            return
        }
        let delegate = HostAppDelegate()
        if let command = args.first, command.hasPrefix("--native-acceptance") {
            #if canImport(RiftletCore) && canImport(SaytileKit)
            guard args.count == 2 else { exit(2) }
            do {
                #if DEBUG
                if ["--native-acceptance-apple-merge","--native-acceptance-apple-merge-once","--native-acceptance-apple-focus-cycle"].contains(command) {
                    guard let nonce = UUID(uuidString: args[1]),
                          Bundle.main.object(forInfoDictionaryKey: "NearpaneNativeMergeFixtureProtocol") as? Int == 1
                    else { exit(2) }
                    let baseline = try StageCanaryOverview.inventoryIdentity(StageCanaryOverview.inventory())
                    guard let now = baseline["current"] as? NSDictionary, now["type"] as? UInt64 == 0,
                          let number = now["id"] as? UInt64, number > 0,
                          let raw = now["uuid"] as? String, let desktop = UUID(uuidString:raw),
                          let display = baseline["display"] as? String, UUID(uuidString:display) != nil else { exit(2) }
                    try AppleStageMergeFixture.start(nonce, automate: command == "--native-acceptance-apple-merge-once", cycleMode: command == "--native-acceptance-apple-focus-cycle",
                        display:display,desktop:desktop,record:String(number)) {
                        (try? StageCanaryOverview.inventoryIdentity(StageCanaryOverview.inventory())) == baseline
                    }
                    delegate.acceptanceSession = try NativeAcceptanceSession(id: args[1], prepare: true, mergeLab: true)
                } else {
                    delegate.acceptanceSession = try NativeAcceptanceSession(id: args[1], prepare: false)
                }
                #else
                delegate.acceptanceSession = try NativeAcceptanceSession(id: args[1], prepare: false)
                #endif
                switch command {
                #if DEBUG
                case "--native-acceptance-apple-merge","--native-acceptance-apple-merge-once","--native-acceptance-apple-focus-cycle":
                    guard AppleStageMergeFixture.isRunning else { exit(2) }
                #endif
                case "--native-acceptance-session": break
                case "--native-acceptance-single-ordinary":
                    let env = ProcessInfo.processInfo.environment
                    let screens = SystemScreens.geometry()
                    guard CandidateProfile.selected, screens.count == 1, let id = screens.first?.id,
                          UUID(uuidString: id) != nil,
                          ["NEARPANE_ORDINARY_ACCEPTANCE", "NEARPANE_ADMISSION_ACCEPTANCE", "NEARPANE_MANAGEMENT_ACCEPTANCE"].allSatisfy({ env[$0] == args[1] }),
                          let pid = env["NEARPANE_ORDINARY_PID"].flatMap(Int32.init), pid > 1 else { exit(2) }
                    delegate.passiveDisplayID = id
                case "--native-acceptance-secondary", "--native-acceptance-secondary-desktop", "--native-acceptance-secondary-fullscreen":
                    delegate.enrolledFullscreenTrial = command == "--native-acceptance-secondary-fullscreen"
                    delegate.requestsDesktopFixture = command == "--native-acceptance-secondary-desktop"
                    let secondary = SystemScreens.geometry().dropFirst()
                    guard secondary.count == 1, let id = secondary.first?.id, UUID(uuidString: id) != nil else { exit(2) }
                    delegate.passiveDisplayID = id
                default: exit(2)
                }
            } catch {
                FileHandle.standardError.write(Data("Invalid or inaccessible isolated acceptance session.\n".utf8))
                exit(1)
            }
            #else
            exit(2)
            #endif
        }
        let application = NSApplication.shared
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { application.run() }
    }
}

enum HostOpenIntent: String {
    case unmarked, service, login, background

    init(event: NSAppleEventDescriptor?, backgroundLaunch: Bool = false) {
        if event?.paramDescriptor(forKeyword: keyAELaunchedAsServiceItem) != nil { self = .service }
        else if event?.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem) != nil { self = .login }
        else if backgroundLaunch { self = .background }
        else { self = .unmarked }
    }
}

@MainActor
final class HostAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    #if canImport(RiftletCore) && canImport(SaytileKit)
    private var profileTrial: Bool {
        guard CandidateProfile.selected, passiveDisplayID != nil, !requestsDesktopFixture, let acceptanceSession else { return false }
        return ProcessInfo.processInfo.environment["NEARPANE_PROFILE_ACCEPTANCE"] == acceptanceSession.directory.lastPathComponent
    }
    private var profileLease: ProfileLease?
    private var profileOptions: ProfileImportOptions?
    private var profileSwitch: Task<ProfileReply, Error>?
    private var feedback: ProductFeedbackController?
    private var servicesTrial: Bool {
        guard CandidateProfile.selected, passiveDisplayID != nil, let acceptanceSession else { return false }
        return ProcessInfo.processInfo.environment["NEARPANE_SERVICES_ACCEPTANCE"] == acceptanceSession.directory.lastPathComponent
    }
    var acceptanceSession: NativeAcceptanceSession?
    var requestsDesktopFixture = false
    private var desktopFixture: DesktopAcceptanceFixture?
    private var managementProbe: NativeManagementAcceptance?
    private var fullscreenFixture: FullscreenAcceptanceFixture?
    var enrolledFullscreenTrial = false
    private var enrolledFullscreen: EnrolledFullscreenFixture?
    private var fullscreenStartupStage: StaticString = "launch"
    private var fullscreenTrial: Bool {
        guard requestsDesktopFixture, passiveDisplayID != nil, let acceptanceSession else { return false }
        return ProcessInfo.processInfo.environment["NEARPANE_FULLSCREEN_ACCEPTANCE"] == acceptanceSession.directory.lastPathComponent
    }
    private var managementTrial: Bool {
        guard let acceptanceSession, passiveDisplayID != nil else { return false }
        let id = acceptanceSession.directory.lastPathComponent
        let env = ProcessInfo.processInfo.environment
        // Admission and Settings-only sizing need no desktop fixture windows.
        return env["NEARPANE_MANAGEMENT_ACCEPTANCE"] == id &&
            (requestsDesktopFixture || env["NEARPANE_ADMISSION_ACCEPTANCE"] == id || env["NEARPANE_SIZE_ACCEPTANCE"] == id)
    }
    private var acceptanceProbe: NativeAcceptanceProbe?
    #endif
    /// The timed witness controller captures stderr in its isolated session. A deadline records
    /// the last reached stage even when startup never gets as far as opening the event log.
    private func traceFullscreenStartup(_ stage: StaticString? = nil, error: Error? = nil) {
        #if canImport(RiftletCore) && canImport(SaytileKit)
        guard enrolledFullscreenTrial else { return }
        if let stage { fullscreenStartupStage = stage }
        let outcome = error.map { "rejected code=\(($0 as NSError).code)" } ?? (stage == nil ? "deadline" : "reached")
        let record = "fullscreen-startup uptime=\(ProcessInfo.processInfo.systemUptime) stage=\(fullscreenStartupStage) \(outcome)\n"
        FileHandle.standardError.write(Data(record.utf8))
        #endif
    }

    private var host: HostSession?
    private var modules: EmbeddedModules?
    private var panels: DisplayPanels?
    private var desktopAvailability = DesktopSessionAvailability()
    private var wakeReadback: Task<Void, Never>?
    let presentationPause = DesktopPresentationPause()
    private var sessionUnavailable: Bool { desktopAvailability.unavailable || presentationPause.isActive }
    private var surface: EdgeWindowController?
    private let settingsScreens = SettingsScreenInventory()
    private let settingsNavigation = SettingsNavigation(defaults: .standard)
    private let settingsPreview = SettingsPreviewExposure()
    private var settingsWindowOpen = false
    private var settingsConstraintPending = false
    private var settingsFitAfterRelease = false
    private var settingsPlacement: MainWindowPlacement?
    private var settings: NSWindowController?
    private var statusItem: NSStatusItem?
    private(set) var pendingMainWindow = false

    // Finder can deliver the open or reopen event before the asynchronous profile lease is ready.
    // A background relaunch used for an update must stay out of the foreground.
    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        guard permitsSettingsOpen(reopen: false) else { return false }
        return requestMainWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if permitsSettingsOpen(reopen: true) { _ = requestMainWindow() }
        return false
    }

    private func permitsSettingsOpen(reopen: Bool) -> Bool {
        let intent = HostOpenIntent(event: NSAppleEventManager.shared().currentAppleEvent,
                                    backgroundLaunch: !reopen && CommandLine.arguments.contains("--background"))
        // Monotonic phase evidence for whether Services delivery actually passed through the Host open delegate.
        // No Apple event contents, source application, window, or document is logged.
        let phase = reopen ? "reopen" : "open"
        Logger(subsystem: "com.holdsnow.nearpane.alpha", category: "HostOpen")
            .notice("hostOpen phase=\(phase, privacy: .public) marker=\(intent.rawValue, privacy: .public) uptime=\(ProcessInfo.processInfo.systemUptime, privacy: .public)")
        return intent == .unmarked
    }

    @discardableResult private func requestMainWindow() -> Bool {
        if presentationPause.isPrivate { presentationPause.offerResume(); return true }
        guard passiveDisplayID == nil, terminationTask == nil else { return false }
        #if canImport(SaytileKit)
        guard acceptanceSession == nil else { return false }
        if profileSwitch != nil { showSettings(); return true }
        #endif
        guard panels != nil else { pendingMainWindow = true; return true }
        showSettings()
        return true
    }
    private var passiveShutdownTimer: Timer?
    private var startupTask: Task<Void, Never>?
    private var terminationTask: Task<Void, Never>?
    private var terminationPreparation: ApplicationTerminationPreparation?
    private var terminationFailurePanel: WindowRecoveryPanel?
    private var terminationCommitted = false
    private var failedBeforeHostInitialization = false
    private var updater: ApplicationUpdater?
    private var updateMenuObservation: AnyCancellable?
    // A passive material observation must not create a menu, move the pointer, or fall back to the main display.
    var passiveDisplayID: String?

    private func placementScreens() -> [ScreenGeometry] {
        let screens = SystemScreens.geometry()
        guard let passiveDisplayID else { return screens }
        return screens.dropFirst().filter { $0.id == passiveDisplayID }
    }

    private var previewScreens = [ScreenGeometry]()
    private func physicalPreviewScreens() -> [ScreenGeometry] {
        SystemScreens.geometry().map {
            ScreenGeometry(id: $0.id, frame: $0.frame, visibleFrame: $0.frame,
                           rotationDegrees: $0.rotationDegrees, backingScale: $0.backingScale)
        }.sorted { $0.id < $1.id }
    }

    private func observeDesktopSession() {
        previewScreens = physicalPreviewScreens()
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didDeactivateApplicationNotification,
                     NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(desktopChanged(_:)), name: name, object: nil)
        }
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(readPreviewMetrics(_:)),
            name: .init("com.holdsnow.nearpane.preview-metrics.request"), object: String(getpid()))
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            distributed.addObserver(self, selector: #selector(lockChanged(_:)), name: .init(name), object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        readDesktopAvailability(.sample)
    }

    private var lastPermissionDiagnostic: TimeInterval = -.infinity
    private var draftQualificationPending = false
    private var overviewObservationPending = false
    private var lastOverviewObservation: TimeInterval = -.infinity

    @objc private func readPreviewMetrics(_ notification: Notification) {
        guard let value = notification.userInfo?["nonce"] as? String, let nonce = UUID(uuidString: value) else { return }
        if notification.userInfo?["check"] as? String == "mission-control-read-v1" {
            let now = ProcessInfo.processInfo.systemUptime
            guard !overviewObservationPending, now - lastOverviewObservation >= 0.08, let panels else { return }
            overviewObservationPending = true
            lastOverviewObservation = now
            Task {
                defer { overviewObservationPending = false }
                guard let sample = await panels.observeMissionControl() else { return }
                DistributedNotificationCenter.default().postNotificationName(.init("com.holdsnow.nearpane.preview-metrics.reply"),
                    object: nonce.uuidString, userInfo: ["pid": getpid(), "checked": "mission-control-read-v1",
                        "missionControlPresented": sample.mode, "missionControlObservation": sample.evidence,
                        "missionControlReadStartUptime": sample.start, "missionControlReadEndUptime": sample.end],
                    deliverImmediately: true)
            }
            return
        }
        #if canImport(RiftletAdapters) && canImport(SaytileKit)
        if notification.userInfo?["check"] as? String == "draft-qualification-read-only-v1" {
            guard !draftQualificationPending, let privateHome = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
                  let pw = getpwuid(getuid()), let lease = profileLease else { return }
            let home = URL(fileURLWithPath:privateHome), base = home.deletingLastPathComponent()
            let caches = URL(fileURLWithPath:String(cString:pw.pointee.pw_dir)).appendingPathComponent("Library/Caches")
            guard home.path == home.resolvingSymlinksInPath().path, home.lastPathComponent == "home",
                  base.deletingLastPathComponent().path == caches.path, base.lastPathComponent.hasPrefix("nearpane-native-acceptance."),
                  lease.root.path == home.appendingPathComponent("Library/Application Support").appendingPathComponent(CandidateProfile.containerName).path,
                  ProcessInfo.processInfo.systemUptime - lastPermissionDiagnostic >= 1 else { return }
            lastPermissionDiagnostic = ProcessInfo.processInfo.systemUptime
            draftQualificationPending = true
            Task {
                defer { draftQualificationPending = false }
                let state = await TrayModule.existingChromeAutomation()
                Logger(subsystem:"com.holdsnow.nearpane.alpha",category:"PermissionCheck")
                    .notice("Draft qualification \(nonce.uuidString, privacy: .public) chrome=\(state, privacy: .public)")
                DistributedNotificationCenter.default().postNotificationName(.init("com.holdsnow.nearpane.preview-metrics.reply"),
                    object:nonce.uuidString, userInfo:["pid":NSNumber(value:getpid()),"checked":"draft-qualification-read-only-v1"],deliverImmediately:true)
            }
            return
        }
        #endif
        #if NEARPANE_P0_DIAGNOSTIC && canImport(RiftletCore) && canImport(SaytileKit)
        if notification.userInfo?["check"] as? String == "p0-space-probe-read-only-v1" {
            guard let profile = profileLease?.root, let panels else { return }
            Task {
                guard await P0HostProbe.run(nonce:nonce, profile:profile, stageOwnsDispatch:panels.systemManagesWindows) else { return }
                DistributedNotificationCenter.default().postNotificationName(.init("com.holdsnow.nearpane.preview-metrics.reply"),
                    object:nonce.uuidString, userInfo:["pid":NSNumber(value:getpid()),"checked":"p0-space-probe-read-only-v1"],deliverImmediately:true)
            }
            return
        }
        #endif
        if notification.userInfo?["check"] as? String == "permissions" {
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastPermissionDiagnostic >= 1 else { return }
            lastPermissionDiagnostic = now
            let screen = CGPreflightScreenCaptureAccess()
            let accessibility = AXIsProcessTrusted()
            let postEvent = CGPreflightPostEventAccess()
            let listenEvent = CGPreflightListenEventAccess()
            // Keep privacy status in the Host log. The distributed reply only acknowledges sampling.
            Logger(subsystem: "com.holdsnow.nearpane.alpha", category: "PermissionCheck")
                .notice("Permission check \(nonce.uuidString, privacy: .public) screen=\(screen, privacy: .public) accessibility=\(accessibility, privacy: .public) postEvent=\(postEvent, privacy: .public) listenEvent=\(listenEvent, privacy: .public)")
            DistributedNotificationCenter.default().postNotificationName(.init("com.holdsnow.nearpane.preview-metrics.reply"),
                object: nonce.uuidString, userInfo: ["pid": NSNumber(value: getpid()), "checked": "permissions"], deliverImmediately: true)
            return
        }
        guard var metrics = modules?.windowPreviewMetrics, let host else { return }
        metrics["stageManagerOwnsDispatch"] = NSNumber(value: panels?.systemManagesWindows == true)
        metrics["windowDispatchEligible"] = NSNumber(value: overviewAvailable)
        metrics["overviewShortcutRegistered"] = NSNumber(value: DesktopOverviewShortcut.shared.registered)
        let missionControl = panels?.missionControlDispatchState
        metrics["missionControlPresented"] = NSNumber(value: missionControl == "ordinary" ? 0 : missionControl == "exposed" ? 1 : -1)
        if let interval = panels?.missionControlReadInterval {
            metrics["missionControlReadStartUptime"] = NSNumber(value: interval.start)
            metrics["missionControlReadEndUptime"] = NSNumber(value: interval.end)
        }
        metrics["surfaceHidden"] = NSNumber(value: host.configuration.surfaceHidden)
        metrics["surfaceHasPlacement"] = NSNumber(value: surface?.hasPlacement == true)
        metrics["surfaceWindowVisible"] = NSNumber(value: surface?.window?.isVisible == true)
        metrics["surfaceWindowOcclusionVisible"] = NSNumber(value: surface?.window?.occlusionState.contains(.visible) == true)
        metrics["applicationHidden"] = NSNumber(value: NSApp.isHidden)
        metrics["visibilityRevision"] = NSNumber(value: host.surfaceVisibilityRevision)
        DistributedNotificationCenter.default().postNotificationName(.init("com.holdsnow.nearpane.preview-metrics.reply"),
            object: nonce.uuidString, userInfo: (metrics as [String: Any]).merging([
                "pid": NSNumber(value: getpid()),
                "missionControlObservation": panels?.missionControlDispatchEvidence ?? "unavailable"
            ]) { a, _ in a },
            deliverImmediately: true)
    }

    private func readDesktopAvailability(_ event: DesktopSessionAvailability.Event) {
        let console = CGSessionCopyCurrentDictionary() as? [String: Any]
        let active = console?[kCGSessionOnConsoleKey as String] as? Bool == true
            && console?[kCGSessionLoginDoneKey as String] as? Bool == true
        let awake = NSScreen.screens.contains { screen in
            guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsAsleep(id.uint32Value) == 0
        }
        desktopAvailability.observe(event, hasAwakeDisplay: awake, consoleActive: active,
                                    consoleLocked: console?["CGSSessionScreenIsLocked"] as? Bool == true)
    }

    // On wake / unlock WindowServer can publish the notification before both
    // the display and the console are ready. Re-read without synthesizing an unlock.
    private func desktopAvailabilityChanged(_ event: DesktopSessionAvailability.Event, settling: Bool = false) {
        wakeReadback?.cancel()
        readDesktopAvailability(event)
        applyDesktopSessionState()
        guard settling, desktopAvailability.awaitingSystemReadback else { return }
        wakeReadback = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                // Fast initial recovery, then a bounded idle cost. A fixed last
                // attempt can strand the entire sidebar if the console becomes
                // readable just after it and sends no further notification.
                let delays = [300, 1_500, 3_000, 5_000]
                let delay = delays[min(attempt, delays.count - 1)]
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, terminationTask == nil else { return }
                let before = desktopAvailability
                readDesktopAvailability(.sample)
                if before != desktopAvailability { applyDesktopSessionState() }
                if !desktopAvailability.awaitingSystemReadback { return }
                attempt = min(attempt + 1, delays.count - 1)
            }
        }
    }

    private var selectionService: SelectionTranslation?

    func applicationWillFinishLaunching(_ notification: Notification) {
        NativeEditingMenu.install(on: NSApplication.shared)
        #if canImport(RiftletCore) && canImport(SaytileKit)
        if CandidateProfile.selected, !PublicReleasePreset.isActive, !IndependentStagePolicy.workspaceRequested, acceptanceSession == nil,
           let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let service = SelectionTranslation(support: support)
            selectionService = service
            service.register()
        }
        #endif
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Report the permissions of the installed Host itself. No window identities or content.
        let canPreview = CGPreflightScreenCaptureAccess()
        let canSelect = AXIsProcessTrusted()
        Logger(subsystem: "com.holdsnow.nearpane.alpha", category: "WindowOverview")
            .notice("Window overview access: screen=\(canPreview, privacy: .public) accessibility=\(canSelect, privacy: .public)")
        observeDesktopSession()
        if passiveDisplayID != nil {
            // Passive runs have no menu or key window. Close through the ordinary shutdown barrier.
            var duration = 25.0
            #if canImport(SaytileKit)
            if managementTrial || profileTrial || servicesTrial { duration = 100 } else if fullscreenTrial || enrolledFullscreenTrial { duration = 65 }
            if managementTrial, let id = acceptanceSession?.directory.lastPathComponent,
               ProcessInfo.processInfo.environment["NEARPANE_ORDINARY_ACCEPTANCE"] == id,
               ProcessInfo.processInfo.environment["NEARPANE_ORDINARY_IDLE_ACCEPTANCE"] == id { duration = 225 }
            #endif
            let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.traceFullscreenStartup()
                    NSApp.terminate(nil)
                }
            }
            passiveShutdownTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        startupTask = Task { [weak self] in
            await self?.openHost()
        }
    }

    private func openHost() async {
        var support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let independent = IndependentStagePolicy.workspaceRequested
        if independent {
            support.appendPathComponent("Nearpane Independent Stage", isDirectory: true)
            do { try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true) }
            catch { NSApp.presentError(error); terminateAfterStartupFailure(); return }
        }
        var testSession: URL?
        #if canImport(RiftletCore) && canImport(SaytileKit)
        if let acceptanceSession { support = acceptanceSession.support; testSession = acceptanceSession.directory }
        if CandidateProfile.selected {
            do {
                if let acceptanceSession, !profileTrial {
                    traceFullscreenStartup("preparing-profile")
                    support = try await CandidateProfile.prepareFixture(in: acceptanceSession.directory)
                    traceFullscreenStartup("profile-ready")
                } else {
                    let lease: ProfileLease, active: URL
                    if PublicReleasePreset.isActive, acceptanceSession == nil, !independent, passiveDisplayID == nil {
                        guard let opened = await LaunchRecovery.openProfile(in: support, publicRelease: true,
                                retry: LaunchRecovery.retryFailedOpen) else {
                            terminateAfterStartupFailure()
                            return
                        }
                        (lease, active) = opened
                    } else {
                        (lease, active) = try await CandidateProfile.open(in: acceptanceSession?.directory ?? support)
                    }
                    profileLease = lease
                    support = active
                    if PublicReleasePreset.isActive, acceptanceSession == nil, !independent, passiveDisplayID == nil {
                        guard await LaunchRecovery.begin(lease: lease, active: active) else {
                            profileLease = nil
                            terminateAfterStartupFailure()
                            return
                        }
                    }
                    if !PublicReleasePreset.isActive {
                        profileOptions = ProfileImportOptions(root: lease.root) { [weak self] action, source, groups, token in
                            guard let self else { throw CancellationError() }
                            return try await switchProfile(action, source: source, groups: groups, token: token)
                        }
                    }
                }
            }
            catch {
                if acceptanceSession == nil { NSApp.presentError(error) }
                else { FileHandle.standardError.write(Data("Candidate profile initialization failed: \(error)\n".utf8)) }
                terminateAfterStartupFailure()
                return
            }
        }
        #endif
        guard !Task.isCancelled else { return }
        #if canImport(SaytileKit)
        let candidate = CandidateProfile.selected || independent
        let activeProfile = profileLease != nil
        #else
        let candidate = independent
        let activeProfile = false
        #endif
        let store = FileConfigurationStore(url: support.appendingPathComponent("Nearpane/host-configuration.json"),
                                           activeProfile: activeProfile)
        // A live acceptance session can attach only with its explicit browser-before binding.
        let boundDraft = passiveDisplayID == nil && testSession.map {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("target-binding.json").path)
        } == true
        traceFullscreenStartup("constructing-modules")
        let installation: OfficialModuleStore? = PublicReleasePreset.isActive
            ? OfficialModuleStore(root: support.appendingPathComponent("Nearpane/Modules", isDirectory: true)) : nil
        if let installation {
            // A signed copy is available offline to everyone. Only a new profile
            // opts into its first installation. Existing removals still win.
            let initial = try? await store.load()
            await installation.prepare(seedScreenshots: initial?.modules.isEmpty == true && !store.activeConfigurationMissing)
        }
        let modules = EmbeddedModules(support: support.appendingPathComponent("Nearpane"), testSession: testSession,
                                      candidate: candidate, boundDraft: boundDraft, installation: installation)
        self.modules = modules
        if presentationPause.isActive {
            modules.setPresentationPause(active: true, privacy: presentationPause.isPrivate)
        }
        connectManagementNavigation(modules)
        if independent { modules.connectIndependentStageObservation() }
        modules.workRect?.setOrdinaryHold("session", active: sessionUnavailable)
        #if canImport(SaytileKit)
        if !independent && !profileTrial && !enrolledFullscreenTrial { modules.workRect?.start() }
        #else
        if !independent { modules.workRect?.start() }
        #endif
        let provider: any DesktopObservationProvider
        // The signed read-only helper also supplies native-fullscreen presentation.
        // Public HostSession never admits experimental Space inventory or scheduling.
        if PublicReleasePreset.isActive { provider = NativeDesktopProvider.packaged(toolsPresentationOnly: true) }
        else if testSession == nil { provider = NativeDesktopProvider.packaged() }
        else {
            #if canImport(RiftletCore) && canImport(SaytileKit)
            if AppleStageMergeFixture.isRunning {
                provider = AppleStageMergeFixture.observationProvider()
            } else if requestsDesktopFixture, let acceptanceSession, let passiveDisplayID {
                do { desktopFixture = try DesktopAcceptanceFixture(session: acceptanceSession, displayID: passiveDisplayID) }
                catch { terminateAfterStartupFailure(); return }
                if candidate {
                    modules.tray.reviewCaptureWindow = { [weak self] in
                        guard let fixture = self?.desktopFixture else { throw CocoaError(.featureUnsupported) }
                        return try fixture.captureWindow()
                    }
                }
                provider = NativeDesktopProvider.packaged(fixtureWindows: { [weak self] in self?.desktopFixture?.windows ?? [] })
            } else { provider = UnavailableDesktopProvider() }
            #else
            provider = UnavailableDesktopProvider()
            #endif
        }
        let session = modules.makeHost(store: store, provider: provider)
        if let selectionService, testSession == nil, candidate, let id = UUID(uuidString: support.lastPathComponent) {
            modules.bindSelectionService(selectionService, generation: id, host: session)
        }
        host = session
        NearpaneDataPanel.shared.configure(root: support.appendingPathComponent("Nearpane", isDirectory: true),
            host: session, acceptsWrites: { [weak self] in
                guard let self else { return false }
                return self.terminationTask == nil && !self.terminationCommitted
            }) { [weak modules] in
            await modules?.finishNotebookSaving() ?? false
        }
        NearpaneDataPanel.shared.writingModules = modules
        if PublicReleasePreset.isActive, !PublicReleasePreset.localPreview, testSession == nil,
           !independent, activeProfile, passiveDisplayID == nil {
            RetiredUsage.discardLocalBatch()
        }
        session.setDesktopPause(.screensAsleep, paused: desktopAvailability.desktopAsleep)
        session.setDesktopPause(.inactiveSession, paused: desktopAvailability.sessionRestricted || presentationPause.isActive)
        traceFullscreenStartup("starting-host")
        LaunchRecovery.reached(.host)
        await session.start()
        if testSession == nil { modules.boundary?.start(host: session) }
        traceFullscreenStartup("host-started")
        guard !Task.isCancelled else { return }
        if candidate, testSession == nil { modules.workRect?.restoreCleanDesktopPermission() }
        let updater = ApplicationUpdater(allowNetwork: !PublicReleasePreset.localPreview && testSession == nil && candidate && !independent, activityBlock: { [weak modules] in
            guard let modules else { return "暂时无法核对运行状态，请稍后安装。" }
            return await modules.updateRelaunchBlock()
        }) { [weak self] in
            guard let self, self.host?.isRunning == true else { return "Nearpane 正在启动或停止，请稍后更新。" }
            if NearpaneDataPanel.shared.isTransferring {
                return NearpaneDataPanel.shared.transferWait ?? "正在复制资料，请完成或取消后再更新。"
            }
            #if canImport(SaytileKit)
            if self.profileSwitch != nil { return "资料切换正在进行，请完成后重新打开 Nearpane 再更新。" }
            if self.feedback?.busy == true { return "反馈操作正在完成，请稍后更新。" }
            #endif
            return nil
        }
        connectUpdater(updater, modules: modules)
        updater.start()
        #if canImport(RiftletCore) && canImport(SaytileKit)
        let feedbackRoot = (profileLease?.root ?? testSession ?? support).appendingPathComponent("Feedback", isDirectory: true)
        feedback = ProductFeedbackController(directory: feedbackRoot,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版",
            networkAllowed: testSession == nil && candidate)
        if servicesTrial, let acceptanceSession, let display = passiveDisplayID, let feedback {
            // Only a binary-bound synthetic session seeds this text. The same public
            // editor and preview controls are shown with transport disabled.
            await feedback.start()
            feedback.expanded = true
            feedback.edit { $0.text = "Nearpane 合成反馈预览，仅用于本机界面验收。" }
            do {
                settings = try ProfileAcceptancePanel.present(contents: AnyView(VStack(spacing: 0) {
                    applicationServices
                    Button("结束隔离验收") { NSApp.terminate(nil) }
                        .accessibilityIdentifier("np.services.quit").padding(8)
                }),
                    session: acceptanceSession, displayID: display, recordPrefix: "application-services-")
            } catch { terminateAfterStartupFailure() }
            return
        }
        #endif
        #if canImport(RiftletCore) && canImport(SaytileKit)
        if (passiveDisplayID != nil && acceptanceSession != nil) || (candidate && acceptanceSession == nil && session.configuration.candidateTrayConnected) {
            // Show the explicitly scoped fixture's gallery without opening Settings on the user's desktop.
            traceFullscreenStartup("connecting-tray")
            await modules.tray.connect()
            traceFullscreenStartup("tray-connect-returned")
            guard !Task.isCancelled else { return }
        }
        #endif
        #if canImport(SaytileKit)
        if !enrolledFullscreenTrial, profileTrial, let options = profileOptions, let acceptanceSession, let display = passiveDisplayID {
            // A marked fixture selects the version without opening an AppKit pop-up over the desktop.
            // Reading this synthetic source still requires the same explicit Preview and Confirm controls.
            options.version = "P5.2"
            do { settings = try ProfileAcceptancePanel.present(options: options, session: acceptanceSession, displayID: display) }
            catch { terminateAfterStartupFailure() }
            return
        }
        #endif
        traceFullscreenStartup("creating-edge")
        LaunchRecovery.reached(.sidebar)
        let controller = EdgeWindowController(host: session, modules: modules)
        surface = controller
        if passiveDisplayID != nil { controller.window?.ignoresMouseEvents = true }
        #if canImport(RiftletCore) && canImport(SaytileKit)
        if enrolledFullscreenTrial, let acceptanceSession, let display = passiveDisplayID {
            do {
                traceFullscreenStartup("binding-witness")
                enrolledFullscreen = try EnrolledFullscreenFixture(session: acceptanceSession, display: display,
                    domains: modules, edge: controller.window)
                traceFullscreenStartup("witness-bound")
            } catch {
                traceFullscreenStartup("binding-witness", error: error)
                terminateAfterStartupFailure(); return
            }
        }
        #endif
        controller.place(screens: placementScreens())
        #if canImport(RiftletCore) && canImport(SaytileKit)
        if let acceptanceSession {
            if !fullscreenTrial { await desktopFixture?.observe(session) }
            do {
                if managementTrial, let display = passiveDisplayID, let manager = modules.workRect {
                    managementProbe = try NativeManagementAcceptance(session: acceptanceSession, display: display, host: session, manager: manager)
                }
                traceFullscreenStartup("opening-event-log")
                acceptanceProbe = try NativeAcceptanceProbe(session: acceptanceSession, host: session, modules: modules,
                    surface: controller, screens: { [weak self] in self?.placementScreens() ?? [] })
                traceFullscreenStartup("event-log-ready")
            }
            catch {
                traceFullscreenStartup("opening-event-log", error: error)
                terminateAfterStartupFailure(); return
            }
        }
        #endif
        let panels = DisplayPanels(host: session, primary: controller, domains: modules)
        self.panels = panels
        panels.setSuspended(sessionUnavailable)
        panels.refresh = { [weak self] in self?.updatePanels() }
        panels.primaryPlacementChanged = { [weak self] in self?.constrainSettingsWindow() }
        panels.topologyChanged = { [weak modules] displays in
            let ids = displays.compactMap { UUID(uuidString: $0)?.uuidString }.sorted()
            modules?.workRect?.send((["topology"] + ids).joined(separator: " "))
        }
        panels.managementChanged = { [weak self, weak modules] id, state, deadline in
            guard UUID(uuidString: id) != nil else { return }
            #if canImport(SaytileKit)
            if state == "hold", let self {
                let screens = MultiDisplayPresentationCoordinator.identifiedScreens(placementScreens())
                let resident = screens.first { $0.id == self.host?.configuration.preferredDisplayID } ?? screens.first
                if resident?.id == id { modules?.voice.interruptForHost(.fullscreen) }
            }
            #endif
            let expiry = deadline.map { " " + String($0) } ?? ""
            modules?.workRect?.ordinaryPresentation(state, display: id, deadline: deadline)
            modules?.workRect?.send("presentation " + state + " " + id + expiry)
        }
        #if canImport(SaytileKit)
        if let enrolledFullscreen {
            panels.fixtureFullscreen = { [weak enrolledFullscreen] display in enrolledFullscreen?.sample(display) }
            enrolledFullscreen.start { [weak self] in self?.updatePanels() }
        } else if fullscreenTrial, let acceptanceSession, let display = passiveDisplayID, let desktopFixture {
            do {
                let fixture = try FullscreenAcceptanceFixture(session: acceptanceSession, displayID: display,
                    ownedWindow: { try desktopFixture.fixtureWindowNumber() }, refresh: { [weak self] in self?.updatePanels() })
                fullscreenFixture = fixture
                if ProcessInfo.processInfo.environment["NEARPANE_TOPOLOGY_ACCEPTANCE"] == acceptanceSession.directory.lastPathComponent {
                    fixture.topologyHost = session
                }
                let sessionID = UUID()
                var revision: UInt64 = 0
                panels.fixtureFullscreen = { [weak fixture] id in
                    guard id == display, let fixture else { return nil }
                    let reading: DesktopFullscreenObservation
                    if !fixture.safe { reading = .unknown }
                    else if fixture.native { reading = fixture.witness.map { .native(window: $0) } ?? .unknown }
                    else { reading = .ordinary(workspace: nil) }
                    revision += 1
                    let begun = ProcessInfo.processInfo.systemUptime
                    return .init(session: sessionID, revision: revision, validUntil: begun + 12,
                                 observation: reading, beganUptime: begun)
                }
            } catch { terminateAfterStartupFailure(); return }
        }
        #endif
        session.presentationChanged = { [weak self] in
            guard let self else { return }
            let visible = presentationPause.isActive || (host?.menuBarIconVisible ?? true)
            if statusItem?.isVisible != visible { statusItem?.isVisible = visible }
            updatePanels()
        }
        updatePanels()
        traceFullscreenStartup("panels-updated")
        if passiveDisplayID == nil {
            installMenu()
            if !PublicReleasePreset.isActive, ProcessInfo.processInfo.environment["NEARPANE_NATIVE_ACCEPTANCE"] == nil, testSession == nil {
                DesktopOverviewShortcut.shared.start(session.configuration.overviewShortcut,
                    eligible: { [weak self] in self?.overviewAvailable == true },
                    open: { [weak self] in self?.openWindowOverview() == true })
                Logger(subsystem: "com.holdsnow.nearpane.alpha", category: "WindowOverview").notice("Shortcut: \(DesktopOverviewShortcut.shared.status, privacy: .public)")
            }
            if !PublicReleasePreset.localPreview && PublicReleasePreset.isActive && !UserDefaults.standard.bool(forKey: "NearpanePublicWelcomeShown") {
                pendingMainWindow = true
                settingsNavigation.prepareFirstOpen()
                UserDefaults.standard.set(true, forKey: "NearpanePublicWelcomeShown")
            }
            if testSession == nil { modules.startPermissionGuidance(host: session, presentAutomaticGuidance: !PublicReleasePreset.localPreview) }
            if pendingMainWindow { pendingMainWindow = false; showSettings() }
            LaunchRecovery.didOpen()
        }
    }

    private func terminateAfterStartupFailure() {
        // These fatal branches have finished their awaited I/O and return
        // immediately. Do not let termination wait on its own synchronous
        // NSApp.terminate caller; an existing termination already owns cleanup.
        startupTask = nil
        guard terminationTask == nil else { return }
        #if canImport(SaytileKit)
        failedBeforeHostInitialization = host == nil && modules == nil && profileLease == nil
        #else
        failedBeforeHostInitialization = host == nil && modules == nil
        #endif
        // AppKit may run a nested loop until our terminateLater reply.
        // Let the startup job leave the main actor first so the asynchronous
        // store drains can run, just as they do for a Quit menu event.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.terminationTask == nil, !self.terminationCommitted else { return }
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if failedBeforeHostInitialization {
            terminationCommitted = true
            return .terminateNow
        }
        // The existing termination owns the drain. A second terminate while AppKit is
        // waiting for our reply can bypass the remaining work.
        guard terminationTask == nil else {
            if let failure = terminationPreparation?.failure {
                if let terminationFailurePanel { terminationFailurePanel.present() }
                else { presentTerminationFailure(failure) }
                return .terminateCancel
            }
            return .terminateLater
        }
        let request = updater?.terminationGeneration
        if NearpaneDataPanel.shared.isTransferring {
            // A copy can start after installer preflight. Synchronous cancellation
            // skips the async refusal callback, but must retire the same request.
            if request != nil || presentationPause.isPrivate {
                let reason = NearpaneDataPanel.shared.transferWait ?? "正在复制资料。请等复制完成后重试，或查看进度。"
                let retry = updater?.retryAfterRefusal(of: request, reason: reason)
                presentTerminationFailure(.init(stage: .transfer, reason: reason, timedOut: false),
                                          installing: request != nil, retry: retry)
            } else {
                showPersonalData()
            }
            return .terminateCancel
        }
        terminationFailurePanel?.invalidate()
        terminationFailurePanel = nil
        let isCurrent: @MainActor () -> Bool = { [weak self] in
            request == nil || self?.updater?.terminationGeneration == request
        }
        let preparation = ApplicationTerminationPreparation(requestIsCurrent: isCurrent) { [weak self, weak sender] failure in
            guard let self, let sender else { return }
            let retry = updater?.retryAfterRefusal(of: request, reason: failure.reason)
            Logger(subsystem: "com.holdsnow.nearpane.alpha", category: "Termination")
                .error("Quit refused stage=\(failure.stage.rawValue, privacy: .public) timeout=\(failure.timedOut, privacy: .public) reason=\(failure.reason)")
            sender.reply(toApplicationShouldTerminate: false)
            presentTerminationFailure(failure, installing: request != nil, retry: retry)
        }
        terminationPreparation = preparation
        // Capture the accepted user write on this same main-actor turn. A
        // completed operation clears the panel's handle, including on failure.
        let historyChange = NearpaneDataPanel.shared.historyChange
        terminationTask = Task {
            var stoppedHost: HostSession?
            defer {
                terminationTask = nil
                terminationPreparation = nil
                terminationFailurePanel?.preparationDidFinish()
                DesktopOverviewShortcut.shared.refreshOwnership()
            }
            let ready = await prepareTermination(preparation, installation: request,
                                                 historyChange: historyChange, stoppedHost: &stoppedHost)
            guard ready, preparation.commit(finalCheck: {
                if modules?.prepareNotebookShutdown() == false {
                    return .init(stage: .notebook, reason: "最后的编辑尚未保存。可先另存文字副本，恢复写入后重试。", timedOut: false)
                }
                if modules?.voiceDraftsReadyForRelease == false {
                    return .init(stage: .voiceDraft, reason: modules?.voiceSaveIssue ?? "语音草稿仍在保存，请稍后重试。", timedOut: false)
                }
                return nil
            }) else {
                if let stoppedHost {
                    await modules?.finishStopping(restoreWindows: false, retiringServices: false)
                    await stoppedHost.waitForDesktopStop()
                }
                #if canImport(SaytileKit)
                await feedback?.resumeAfterDeferredUpdate()
                #endif
                // Keep this attempt owned until its accepted drains finish. A
                // timed-out old task must not overlap a later quit or reload
                // the profile while its stores are still closing.
                await stoppedHost?.start()
                modules?.boundary?.resumeAfterCancelledQuit()
                return
            }
            terminationCommitted = true
            modules?.stopPermissionGuidance()
            modules?.retireServicesAfterShutdown()
            settings?.close()
            settings?.window?.contentView = nil
            settingsWindowOpen = false
            panels?.withdrawForTermination()
            wakeReadback?.cancel()
            updater?.stop()
            passiveShutdownTimer?.invalidate()
            passiveShutdownTimer = nil
            settingsPreview.withdraw()
            panels?.stop()
            #if canImport(RiftletCore) && canImport(SaytileKit)
            fullscreenFixture?.stop()
            enrolledFullscreen?.stop()
            managementProbe?.stop()
            acceptanceProbe?.finish()
            #endif
            sender.reply(toApplicationShouldTerminate: true)
        }
        DesktopOverviewShortcut.shared.refreshOwnership()
        return .terminateLater
    }

    private func prepareTermination(_ preparation: ApplicationTerminationPreparation, installation: UInt64?,
                                    historyChange: Task<Bool, Never>?, stoppedHost: inout HostSession?) async -> Bool {
        if let historyChange {
            guard await preparation.check(.configuration, reason: {
                "文字历史更改尚未完成。请在数据与存储中确认后重试。"
            }, operation: { await historyChange.value }) else { return false }
        }
        guard await preparation.check(.startup, reason: { "启动任务尚未结束，请稍后重试。" }, operation: {
            // A refused quit must leave startup able to finish wiring the same
            // Host's updater, panels and menu. The preparation deadline bounds
            // this request without cancelling accepted initialization work.
            await startupTask?.value
            return true
        }) else { return false }
        // Stop feedback edits before the single live update check. Every
        // stage also validates that this is still the same install request.
        #if canImport(SaytileKit)
        guard await preparation.check(.feedback, reason: {
            feedback?.draftSaveIssue ?? feedback?.notice ?? "反馈尚未保存，请完成当前操作后重试。"
        }, operation: { await feedback?.prepareForTermination() != false }) else { return false }
        #endif
        guard await preparation.check(.update, reason: {
            updater?.status ?? "更新尚未准备完成，请稍后重试。"
        }, operation: { await updater?.permitsTermination(for: installation) != false }) else { return false }
        #if canImport(SaytileKit)
        guard await preparation.check(.profile, reason: { "资料切换尚未完成，请稍后重试。" }, operation: {
            if let profileSwitch { _ = await profileSwitch.result }
            return true
        }) else { return false }
        #endif
        // Flush before stopping services, then cover edits made during the drain.
        guard await preparation.check(.notebook, reason: {
            "最新的记事本或待办内容尚未保存，请恢复保存后重试。"
        }, operation: { await modules?.finishNotebookSaving() != false }) else { return false }
        guard await preparation.check(.voiceDraft, reason: {
            modules?.voiceSaveIssue ?? "语音草稿尚未保存，请恢复写入后重试。"
        }, operation: { await modules?.finishVoiceDraftSaving() != false }) else { return false }
        if PublicReleasePreset.isActive {
            modules?.boundary?.stopForExit()
        } else {
            guard await preparation.checkWindows(reason: {
                modules?.windowShutdownIssue ?? "工作组窗口尚未恢复，请稍后重试。"
            }, operation: { await modules?.prepareStageWindowShutdown() != false }) else { return false }
        }
        guard await preparation.check(.configuration, reason: {
            "设置尚未保存。当前选择已保留，请恢复存储条件后重试。"
        }, operation: {
            guard let host else { return true }
            let wasRunning = host.isRunning
            guard await host.stopAfterSavingConfiguration(shouldStop: {
                preparation.failure == nil && !preparation.committed
            }) else { return false }
            if wasRunning { stoppedHost = host }
            return true
        }) else { return false }
        guard await preparation.check(.modules, reason: { "模块收尾尚未完成，请稍后重试。" }, operation: {
            await modules?.finishStopping(restoreWindows: false, retiringServices: false)
            return true
        }) else { return false }
        guard await preparation.check(.desktop, reason: { "桌面观察尚未结束，请稍后重试。" }, operation: {
            await host?.waitForDesktopStop()
            return true
        }) else { return false }
        guard await preparation.check(.notebook, reason: {
            "最新的记事本或待办内容尚未保存，请恢复保存后重试。"
        }, operation: { await modules?.finishNotebookSaving() != false }) else { return false }
        guard await preparation.check(.voiceDraft, reason: {
            modules?.voiceSaveIssue ?? "最后的语音草稿尚未保存，请恢复写入后重试。"
        }, operation: { await modules?.finishVoiceDraftSaving() != false }) else { return false }
        // The final writing check belongs to the synchronous commit above.
        return true
    }

    private func presentTerminationFailure(_ failure: ApplicationTerminationPreparation.Failure,
                                           installing: Bool = false, retry: (@MainActor () -> Bool)? = nil) {
        guard passiveDisplayID == nil, !terminationCommitted else { return }
        terminationFailurePanel?.invalidate()
        let windowResult = failure.stage == .windows ? terminationPreparation?.windowResult : nil
        let detailsTitle: String?
        switch failure.stage {
        case .transfer: detailsTitle = "查看进度"
        case .notebook: detailsTitle = "另存文字副本…"
        case .voiceDraft: detailsTitle = "另存语音草稿…"
        case .update, .feedback:
            // Without an install callback the retry action already opens this page.
            detailsTitle = installing && retry == nil ? nil : (failure.stage == .update ? "查看更新" : "查看反馈")
        default: detailsTitle = "查看设置"
        }
        let panel = WindowRecoveryPanel(installing: installing, canResumeInstall: retry != nil,
                                       detailsTitle: detailsTitle,
                                       privateStatus: failure.stage == .transfer
                                           ? "复制期间已暂缓退出。请稍后重试，或结束演示模式后查看进度。"
                                           : nil,
                                       status: {
            windowResult?.message(or: failure.reason) ?? failure.reason
        }) { [weak self] choice in
            guard let self else { return }
            terminationFailurePanel = nil
            switch choice {
            case .keepWorking: break
            case .settings:
                switch failure.stage {
                case .transfer: showPersonalData(); return
                case .notebook, .voiceDraft: return // Handled in the recovery panel without navigating.
                case .update, .feedback: settingsNavigation.showApplicationServices()
                case .startup, .profile, .windows, .configuration, .modules, .desktop: settingsNavigation.showGeneral()
                }
                showSettings()
            case .retry:
                guard terminationTask == nil else { return }
                if installing {
                    if retry?() != true && !presentationPause.isPrivate {
                        settingsNavigation.showApplicationServices()
                        showSettings()
                    }
                } else { NSApp.terminate(nil) }
            }
        }
        panel.isPrivatePresentation = { [weak self] in self?.presentationPause.isPrivate ?? true }
        if failure.stage == .notebook || failure.stage == .voiceDraft {
            panel.offerCopy = { [weak self] window in
                self?.modules?.offerWritingCopy(in: window, voiceDrafts: failure.stage == .voiceDraft)
            }
        }
        terminationFailurePanel = panel
        if terminationTask == nil { panel.preparationDidFinish() }
        panel.present()
    }

    func applicationWillTerminate(_ notification: Notification) {
        LaunchRecovery.finish()
        #if DEBUG
        AppleStageMergeFixture.stop()
        #endif
        DesktopOverviewShortcut.shared.stop()
        updater?.stop()
        updateMenuObservation?.cancel()
        passiveShutdownTimer?.invalidate()
        passiveShutdownTimer = nil
        startupTask?.cancel()
        host?.stop()
        panels?.stop()
        #if canImport(SaytileKit)
        desktopFixture?.stop()
        #endif
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
    }

    private func installMenu() {
        let menu = makeStatusMenu()
        if let app = NSApp.mainMenu?.items.first?.submenu, app.title == "Nearpane",
           !app.items.contains(where: { $0.identifier == Self.surfaceCommandID }) {
            // Keep AppKit's Quit command and keyboard equivalents. The same
            // commands remain reachable when the status icon is hidden.
            app.delegate = self
            installSurfaceCommands(in: app, at: 0)
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NearpaneMenuBarIcon.image()
        item.button?.toolTip = "Nearpane"
        item.button?.setAccessibilityLabel("Nearpane")
        item.menu = menu
        statusItem = item
        item.isVisible = presentationPause.isActive || (host?.menuBarIconVisible ?? true)
        if PublicReleasePreset.localPreview {
            item.length = 44
            item.button?.imagePosition = .imageLeading
            item.button?.title = PublicReleasePreset.version.split(separator: ".").last.map(String.init) ?? PublicReleasePreset.version
            let previewLabel = "Nearpane \(PublicReleasePreset.version) 预览版"
            item.button?.toolTip = previewLabel
            item.button?.setAccessibilityLabel(previewLabel)
        } else if let updater {
            updateMenuObservation = updater.$offeredVersion.sink { [weak item] version in
                item?.length = version == nil ? NSStatusItem.squareLength : 38
                item?.button?.imagePosition = .imageLeading
                item?.button?.title = version == nil ? "" : "•"
                item?.button?.toolTip = version.map { "Nearpane \($0) 可用，点击菜单查看更新。" } ?? "Nearpane"
            }
        }
    }

    private static let surfaceCommandID = NSUserInterfaceItemIdentifier("nearpane.surface")

    private static let pauseCommandID = NSUserInterfaceItemIdentifier("nearpane.pause")
    private static let privacyCommandID = NSUserInterfaceItemIdentifier("nearpane.presentation")

    func installSurfaceCommands(in menu: NSMenu, at index: Int) {
        func command(_ offset: Int, _ id: NSUserInterfaceItemIdentifier, _ title: String, _ action: Selector?) -> NSMenuItem {
            let item = menu.insertItem(withTitle: title, action: action, keyEquivalent: "", at: index + offset)
            item.target = self
            item.identifier = id
            return item
        }
        _ = command(0, Self.surfaceCommandID, "侧栏最小化", #selector(minimizeSidebar))
        let pause = command(1, Self.pauseCommandID, "暂停侧栏与避让", nil)
        pause.submenu = pauseDurations()
        _ = command(2, Self.privacyCommandID, "开始演示模式", #selector(beginPresentation))
    }

    private func pauseDurations() -> NSMenu {
        let menu = NSMenu()
        for (label, seconds) in [("15 分钟", 900), ("1 小时", 3600), ("直到重新启动", 0)] {
            let item = menu.addItem(withTitle: label, action: #selector(startPause(_:)), keyEquivalent: "")
            item.target = self
            item.tag = seconds
        }
        return menu
    }

    @objc private func startPause(_ item: NSMenuItem) {
        guard !presentationPause.isActive, [0, 900, 3600].contains(item.tag) else { return }
        pauseSidebar(for: item.tag == 0 ? nil : .seconds(item.tag))
    }

    @objc private func beginPresentation() { pauseSidebar(for: nil, privacy: true) }

    /// Verify the same menu in packaged acceptance and the native integration test.
    func verifiedStatusMenuTitles(_ menu: NSMenu) throws -> [String] {
        let entries = menu.items.filter { !$0.isSeparatorItem }
        let titles = entries.map(\.title)
        let actions: [Selector?] = [#selector(openMainWindow), #selector(showGeneralSettings),
            #selector(minimizeSidebar), nil, #selector(beginPresentation), #selector(checkForUpdates), #selector(quit)]
        guard titles == ["打开 Nearpane", "设置", "侧栏最小化", "暂停侧栏与避让", "开始演示模式", "检查更新", "退出 Nearpane"],
              zip(entries, actions).allSatisfy({ item, action in
                  if let action {
                      return item.submenu == nil && item.target === self && item.action == action && responds(to: action)
                  }
                  return item.submenu != nil
              }),
              let pause = entries[3].submenu?.items,
              pause.map(\.title) == ["15 分钟", "1 小时", "直到重新启动"],
              pause.map(\.tag) == [900, 3600, 0],
              pause.allSatisfy({ $0.target === self && $0.action == #selector(startPause(_:)) }),
              responds(to: #selector(startPause(_:))) else { throw CocoaError(.featureUnsupported) }
        return titles
    }

    func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        func action(_ title: String, _ selector: Selector) -> NSMenuItem {
            let entry = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            entry.target = self
            return entry
        }
        _ = action("打开 Nearpane", #selector(openMainWindow))
        _ = action("设置", #selector(showGeneralSettings))
        installSurfaceCommands(in: menu, at: menu.numberOfItems)
        presentationPause.changed = { [weak self] in self?.applyDesktopSessionState() }
        menu.addItem(.separator())
        _ = action("检查更新", #selector(checkForUpdates))
        menu.addItem(.separator())
        _ = action("退出 Nearpane", #selector(quit))
        return menu
    }

    private func showPersonalData() {
        guard !presentationPause.isPrivate, terminationTask == nil else { return }
        settingsNavigation.showData()
        showSettings()
        if NearpaneDataPanel.shared.isTransferring { NearpaneDataPanel.shared.presentTransfer() }
    }

    private func showGettingStarted() {
        guard !presentationPause.isPrivate, terminationTask == nil else { return }
        settingsNavigation.showGettingStarted()
        showSettings()
    }

    private func pauseSidebar(for duration: Duration?, privacy: Bool = false) {
        guard host?.isRunning == true, terminationTask == nil, !presentationPause.isPrivate,
              settings?.window?.attachedSheet == nil, NSApp.modalWindow == nil else { return }
        if privacy { presentationPause.togglePrivacy() }
        else { presentationPause.pause(for: duration) }
    }

    private static let entryGroupID = NSUserInterfaceItemIdentifier("nearpane.entry-group")

    private func updateEntryGroup(in menu: NSMenu) {
        for item in menu.items where item.identifier == Self.entryGroupID { menu.removeItem(item) }
        guard let host, host.isRunning, let modules, !sessionUnavailable,
              terminationTask == nil, !host.configuration.surfaceHidden else { return }
        let entries = modules.statusEntries(host: host, panels: panels)
        guard !entries.isEmpty else { return }
        for (index, entry) in entries.enumerated() {
            let item = NSMenuItem(title: entry.title, action: #selector(selectStatusEntry(_:)), keyEquivalent: "")
            item.target = self
            item.identifier = Self.entryGroupID
            item.representedObject = entry.id
            item.state = entry.selected ? .on : .off
            menu.insertItem(item, at: index)
        }
        let separator = NSMenuItem.separator()
        separator.identifier = Self.entryGroupID
        menu.insertItem(separator, at: entries.count)
    }

    @objc private func selectStatusEntry(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let host, !sessionUnavailable,
              terminationTask == nil else { return }
        modules?.activateStatusEntry(id, host: host, panels: panels)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu.supermenu == nil { updateEntryGroup(in: menu) }
        for item in menu.items {
            item.isHidden = presentationPause.isPrivate && item.identifier != Self.privacyCommandID
                && item.action != #selector(quit) && item.action != #selector(NSApplication.terminate(_:))
        }
        if let settings = menu.items.first(where: { $0.action == #selector(showGeneralSettings) }) {
            let issue = modules?.boundary?.actionableAdjustmentIssue
            settings.toolTip = issue.map { $0 + " 可在「设置 → 侧栏」中处理。" }
            settings.image = issue == nil ? nil : NSImage(systemSymbolName: "exclamationmark.triangle",
                accessibilityDescription: "窗口避让需要处理，请查看侧栏设置")
        }
        guard let entry = menu.items.first(where: { $0.identifier == Self.surfaceCommandID }) else { return }
        // Bind the intent shown when tracking began. A timer, Space change or
        // presentation transition can invalidate it before AppKit dispatches it.
        let minimized = panels?.isSidebarMinimized == true
        entry.title = minimized ? "恢复侧栏" : "侧栏最小化"
        entry.action = minimized ? #selector(restoreSidebar) : #selector(minimizeSidebar)
        entry.isEnabled = host?.isRunning == true && !presentationPause.isActive
        if let pause = menu.items.first(where: { $0.identifier == Self.pauseCommandID }) {
            let paused = presentationPause.pausesAvoidance
            pause.title = paused ? "恢复侧栏与避让" : "暂停侧栏与避让"
            if paused { pause.submenu = nil }
            pause.action = paused ? #selector(resumeAvoidance) : nil
            if !paused, pause.submenu == nil { pause.submenu = pauseDurations() }
            pause.isEnabled = paused || host?.isRunning == true
        }
        if let privacy = menu.items.first(where: { $0.identifier == Self.privacyCommandID }) {
            privacy.title = presentationPause.isPrivate ? "结束演示模式" : "开始演示模式"
            privacy.action = presentationPause.isPrivate ? #selector(endPresentation) : #selector(beginPresentation)
            privacy.isEnabled = presentationPause.isPrivate || host?.isRunning == true
        }
    }

    @objc private func openMainWindow() { requestMainWindow() }

    private func connectManagementNavigation(_ modules: EmbeddedModules) {
        modules.permissions.openGuidance = { [weak self] in self?.requestMainWindow() }
        modules.openManagementPage = { [weak self] id, page in
            guard let self else { return }
            if page == "permissions" {
                settingsNavigation.showPermissions()
            } else if page == "modules" {
                settingsNavigation.showModules()
            } else if (id == BuiltinCatalog.memo || id == BuiltinCatalog.tasks),
                      page == "library" || page?.hasPrefix("record:") == true {
                if page == "library" {
                    settingsNavigation.showModuleContent(id)
                } else {
                    settingsNavigation.showNotebookLibrary(page ?? "all")
                }
            } else if page == "library" {
                switch id {
                case BuiltinCatalog.voice: settingsNavigation.showVoiceArchive()
                case BuiltinCatalog.screenshots: settingsNavigation.showScreenshotArchive()
                default: settingsNavigation.showLibrary()
                }
            } else if id == BuiltinCatalog.lyrics {
                settingsNavigation.showLyrics(page ?? "settings")
            } else {
                settingsNavigation.showModule(id)
            }
            showSettings()
        }
    }

    @objc private func showModules() { settingsNavigation.showModules(); showSettings() }
    @objc private func showLibrary() {
        settingsNavigation.showLibrary(for: modules?.selectedDomainID)
        showSettings()
    }
    @objc private func showGeneralSettings() { settingsNavigation.showGeneral(); showSettings() }

    @objc private func showWindowManagement() {
        settingsNavigation.showWindowManagement()
        showSettings()
    }

    private var overviewAvailable: Bool {
        guard let host, host.isRunning, !sessionUnavailable, terminationTask == nil, passiveDisplayID == nil,
              panels?.windowDispatchEligible == true else { return false }
        return host.registry.preferences.contains { $0.id == BuiltinCatalog.desktop && $0.enabled }
    }

    @objc private func showWindowOverview() { _ = openWindowOverview() }

    private func openWindowOverview() -> Bool {
        guard overviewAvailable, let host, let panels else { return false }
        let point = NSEvent.mouseLocation
        let hits = SystemScreens.geometry().filter { screen in
            let r = screen.frame
            return NSPointInRect(point, NSRect(x: r.x, y: r.y, width: r.width, height: r.height))
        }
        guard hits.count == 1, let screen = hits.first else { return false }
        Task { @MainActor [weak self] in
            guard await panels.confirmWindowDispatch(), let self, self.host === host,
                  self.panels === panels, overviewAvailable,
                  SystemScreens.geometry().contains(where: { $0.id == screen.id }) else { return }
            await host.setSurfaceHidden(false)
            panels.request(screen.id)
            updatePanels()
        }
        return true
    }

    func connectUpdater(_ updater: ApplicationUpdater, modules: EmbeddedModules) {
        self.updater = updater
        updater.writingModules = modules
        updater.openManagement = { [weak self] in
            guard let self, !presentationPause.isPrivate else { return }
            settingsNavigation.showApplicationServices()
            showSettings()
        }
    }

    @objc private func checkForUpdates() {
        guard !presentationPause.isPrivate else { return }
        if let updater { updater.check() }
        else { settingsNavigation.showApplicationServices(); showSettings() }
    }

    @objc private func lockChanged(_ note: Notification) {
        let locked = note.name.rawValue == "com.apple.screenIsLocked"
        desktopAvailabilityChanged(locked ? .locked : .unlocked, settling: !locked)
    }

    private func applyDesktopSessionState() {
        statusItem?.isVisible = presentationPause.isActive || (host?.menuBarIconVisible ?? true)
        terminationFailurePanel?.presentationChanged()
        if presentationPause.isPrivate {
            NearpaneDataPanel.shared.concealForPresentation()
            settings?.window?.orderOut(nil)
        }
        modules?.setPresentationPause(active: presentationPause.isActive, privacy: presentationPause.isPrivate)
        if sessionUnavailable { selectionService?.invalidateSelectionContext() }
        if sessionUnavailable { modules?.stopWindowContentPreview(reason: "session-unavailable") }
        #if canImport(SaytileKit)
        if sessionUnavailable {
            modules?.voice.stopArchivePlayback()
            modules?.voice.interruptForHost(.session)
        }
        #endif
        refreshSettingsExposure()
        modules?.workRect?.setOrdinaryHold("session", active: sessionUnavailable)
        panels?.setSuspended(sessionUnavailable)
        host?.setDesktopPause(.screensAsleep, paused: desktopAvailability.desktopAsleep)
        host?.setDesktopPause(.inactiveSession, paused: desktopAvailability.sessionRestricted || presentationPause.isActive)
        updatePanels()
    }

    @objc private func desktopChanged(_ note: Notification) {
        if note.name == NSWorkspace.didDeactivateApplicationNotification {
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == "com.apple.systempreferences" {
                DesktopOverviewShortcut.shared.refreshOwnership(recheckReservation: true)
            }
            return
        }
        if note.name == NSWorkspace.didActivateApplicationNotification {
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            selectionService?.foregroundChanged(to: app?.processIdentifier)
        }
        switch note.name {
        case NSWorkspace.willSleepNotification: desktopAvailabilityChanged(.willSleep)
        case NSWorkspace.didWakeNotification:
            desktopAvailabilityChanged(.didWake, settling: true)
        case NSWorkspace.screensDidSleepNotification: desktopAvailabilityChanged(.screensSleep)
        case NSWorkspace.screensDidWakeNotification: desktopAvailabilityChanged(.screensWake, settling: true)
        case NSWorkspace.sessionDidResignActiveNotification: desktopAvailabilityChanged(.resigned)
        case NSWorkspace.sessionDidBecomeActiveNotification: desktopAvailabilityChanged(.becameActive, settling: true)
        case NSWorkspace.activeSpaceDidChangeNotification:
            selectionService?.invalidateSelectionContext()
            modules?.stopWindowContentPreview(spaceChanged: true, reason: "active-space")
            host?.invalidateDesktop(settling: true)
        default:
            modules?.desktopWindowsChanged()
            host?.refreshAfterWindowChange()
        }
    }

    private func updatePanels() {
        DesktopOverviewShortcut.shared.refreshOwnership()
        guard host?.isRunning == true else { return }
        #if canImport(SaytileKit)
        if CandidateProfile.selected, requestsDesktopFixture || enrolledFullscreenTrial, let passiveDisplayID {
            let screens = SystemScreens.geometry()
            guard screens.count == 2, screens.last?.id == passiveDisplayID,
                  screens.first?.id != passiveDisplayID,
                  screens[0].frame.geometry.intersection(screens[1].frame.geometry) == nil
            else { panels?.update(screens: []); return }
            let projected = fullscreenFixture?.omitsPrimary == true ? [screens[1]] : screens
            panels?.update(screens: projected, presentingOnly: passiveDisplayID)
            return
        }
        #endif
        panels?.update(screens: placementScreens())
    }

    @objc private func screensChanged() {
        selectionService?.invalidateSelectionContext()
        // AppKit posts this for fullscreen menu bar / Dock work-area changes too.
        let screens = physicalPreviewScreens()
        modules?.stopWindowContentPreview(spaceChanged: !screens.isEmpty && screens == previewScreens, reason: "screen-parameters")
        previewScreens = screens
        let before = desktopAvailability
        readDesktopAvailability(.sample)
        if before != desktopAvailability {
            applyDesktopSessionState()
        } else {
            host?.invalidateDesktop()
            updatePanels()
        }
        if settings != nil {
            settingsScreens.update(SystemScreens.geometry())
            constrainSettingsWindow()
        }
    }

    @objc private func endPresentation() {
        guard presentationPause.isPrivate else { return }
        presentationPause.togglePrivacy()
    }

    @objc private func resumeAvoidance() {
        guard !presentationPause.isPrivate else { return }
        presentationPause.resumeSidebar()
    }

    @objc private func minimizeSidebar() { setSidebarMinimized(true) }
    @objc private func restoreSidebar() { setSidebarMinimized(false) }

    private func setSidebarMinimized(_ minimized: Bool) {
        guard !presentationPause.isActive, let panels else { return }
        Task {
            #if canImport(SaytileKit)
            guard profileSwitch == nil else { return }
            #endif
            guard panels === self.panels, !sessionUnavailable, terminationTask == nil,
                  panels.isSidebarMinimized != minimized else { return }
            await panels.toggleSidebarMinimization()
            updatePanels()
        }
    }

    @objc private func showSettings() {
        guard !presentationPause.isPrivate else { return }
        settingsNavigation.prepareFirstOpen()
        guard !terminationCommitted else { return }
        #if canImport(SaytileKit)
        if profileSwitch != nil { constrainSettingsWindow(); settings?.showWindow(nil); return }
        #endif
        guard host != nil, passiveDisplayID == nil else { return }
        if settings == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 790, height: 604),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
            window.contentMinSize = MainWindowGeometry.minimumContentSize
            window.title = "Nearpane"
            window.identifier = .init("nearpane-main-window")
            window.tabbingMode = .disallowed
            window.delegate = self
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
            window.isOpaque = false
            window.backgroundColor = .clear
            window.isReleasedWhenClosed = false
            if let screen = surface?.window?.screen {
                let f = screen.visibleFrame
                window.setFrameOrigin(NSPoint(x: f.midX - window.frame.width / 2, y: f.midY - window.frame.height / 2))
            } else { window.center() }
            settings = NSWindowController(window: window)
            // This is one restored product window, not a new document window.
            // The controller installs its own autosave name when given a window;
            // setting it only on the window beforehand would lose the name.
            settings?.shouldCascadeWindows = false
            settings?.windowFrameAutosaveName = "NearpaneMainWindow"
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(settingsClosing(_:)), name: NSWindow.willCloseNotification, object: window)
            center.addObserver(self, selector: #selector(settingsWithdrawing(_:)), name: NSWindow.willMiniaturizeNotification, object: window)
            center.addObserver(self, selector: #selector(settingsWithdrawing(_:)), name: NSApplication.willHideNotification, object: NSApp)
            for name in [NSWindow.didDeminiaturizeNotification, NSWindow.didChangeOcclusionStateNotification] {
                center.addObserver(self, selector: #selector(settingsVisibilityChanged(_:)), name: name, object: window)
            }
            center.addObserver(self, selector: #selector(settingsVisibilityChanged(_:)), name: NSApplication.didUnhideNotification, object: NSApp)
        }
        if !settingsWindowOpen {
            updateSettingsContent()
        }
        settingsScreens.update(SystemScreens.geometry())
        settingsWindowOpen = true
        if NSApp.isHidden { NSApp.unhide(nil) }
        if settings?.window?.isMiniaturized == true { settings?.window?.deminiaturize(nil) }
        constrainSettingsWindow(afterLayout: false)
        settings?.showWindow(nil)
        refreshSettingsExposure()
        refreshSettingsPermissionManagement()
        // Only the product window requested by an open action needs keyboard focus.
        NSApp.activate(ignoringOtherApps: true)
        // Queue the single layout check after AppKit's initial show/activation.
        constrainSettingsWindow()
    }

    @objc private func settingsClosing(_ note: Notification) {
        settingsFitAfterRelease = false
        modules?.permissions.setManagementRequirements(nil)
        modules?.permissions.dismissGuidance()
        #if canImport(SaytileKit)
        modules?.voice.stopArchivePlayback()
        #endif
        settingsWindowOpen = false
        settingsPreview.withdraw()
        #if canImport(SaytileKit)
        guard profileSwitch == nil else { return }
        #endif
        // Closing the product window cancels archive view tasks and releases any selected media.
        settings?.window?.contentView = nil
    }
    @objc private func settingsWithdrawing(_ note: Notification) {
        settingsFitAfterRelease = false
        modules?.permissions.setManagementRequirements(nil)
        modules?.permissions.dismissGuidance()
        #if canImport(SaytileKit)
        modules?.voice.stopArchivePlayback()
        #endif
        settingsPreview.withdraw()
    }
    @objc private func settingsVisibilityChanged(_ note: Notification) {
        if note.name == NSWindow.didDeminiaturizeNotification || note.name == NSApplication.didUnhideNotification {
            constrainSettingsWindow()
        }
        refreshSettingsExposure()
        refreshSettingsPermissionManagement()
    }

    private func refreshSettingsPermissionManagement() {
        guard let modules, let host else { return }
        guard settingsWindowOpen, settingsNavigation.selectedPageIdentifier == "permissions",
              let window = settings?.window, window.isVisible, !window.isMiniaturized, !NSApp.isHidden else {
            modules.permissions.setManagementRequirements(nil)
            return
        }
        modules.permissions.setManagementRequirements { [weak modules, weak host] in
            guard let modules, let host, host.isRunning else { return [] }
            return modules.permissionManagementRequirements(host: host)
        }
    }

    // A title-bar move can deliver its last didMove while the mouse is
    // still held. Unlike resizing there is no didEndMove. The first AppKit
    // update after release must use the user's final frame, never a snapshot.
    func applicationDidUpdate(_ notification: Notification) {
        guard settingsFitAfterRelease, NSEvent.pressedMouseButtons == 0 else { return }
        settingsFitAfterRelease = false
        if settingsWindowOpen { constrainSettingsWindow() }
    }

    private func constrainSettingsWindow(afterLayout: Bool = true) {
        guard let window = settings?.window else { return }
        if afterLayout {
            guard !settingsConstraintPending else { return }
            settingsConstraintPending = true
            // Coalesce content, sidebar and window notifications. Defer the
            // final fit for the whole gesture, even across several event turns.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self else { return }
                self.settingsConstraintPending = false
                guard let window, self.settings?.window === window,
                      self.settingsWindowOpen, window.isVisible, !window.isMiniaturized,
                      !window.inLiveResize, !window.styleMask.contains(.fullScreen) else { return }
                self.settingsFitAfterRelease = NSEvent.pressedMouseButtons != 0
                guard !self.settingsFitAfterRelease else { return }
                window.contentView?.layoutSubtreeIfNeeded()
                self.constrainSettingsWindow(afterLayout: false)
            }
            return
        }
        guard !window.styleMask.contains(.fullScreen),
              !window.inLiveResize, NSEvent.pressedMouseButtons == 0 else { return }
        let screens = NSScreen.screens
        @MainActor func liveScreen(_ candidate: NSScreen?) -> NSScreen? {
            guard let number = candidate?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            for screen in screens {
                if (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber) == number { return screen }
            }
            return nil
        }
        var target = liveScreen(window.screen)
        if target == nil { target = liveScreen(surface?.window?.screen) }
        if target == nil { target = NSScreen.main }
        if target == nil { target = screens.first }
        guard let screen = target else { return }
        let workArea = settingsWorkArea(on: screen)
        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        guard var placement = MainWindowPlacement(current: window.frame, displayID: displayID,
            in: workArea, previous: settingsPlacement, minimumFrameSize: MainWindowGeometry.minimumFrameSize(of: window))
        else { return }
        let availableContent = window.contentRect(forFrameRect: workArea).size
        let minimum = MainWindowGeometry.minimumContentSize
        let limit = NSSize(width: min(minimum.width, max(0, availableContent.width)),
                           height: min(minimum.height, max(0, availableContent.height)))
        if window.contentMinSize != limit { window.contentMinSize = limit }
        placement.apply { fitted in
            window.setFrame(fitted, display: window.isVisible)
            return window.frame
        }
        settingsPlacement = placement
    }

    private func settingsWorkArea(on screen: NSScreen) -> CGRect {
        guard let sidebar = surface?.window, sidebar.isVisible, let host else { return screen.visibleFrame }
        let screenID = SystemScreens.geometry().first { geometry in
            geometry.frame.x == screen.frame.minX && geometry.frame.y == screen.frame.minY &&
            geometry.frame.width == screen.frame.width && geometry.frame.height == screen.frame.height
        }?.id
        let edge = screenID.flatMap { host.configuration.displays[$0]?.edge } ?? host.configuration.edge
        return MainWindowGeometry.workArea(in: screen.visibleFrame, sidebarFrame: sidebar.frame, edge: edge)
    }

    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        guard window === settings?.window, let screen = window.screen else { return newFrame }
        return MainWindowGeometry.fitting(newFrame, in: settingsWorkArea(on: screen),
                                          minimumFrameSize: MainWindowGeometry.minimumFrameSize(of: window)) ?? newFrame
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        // Let AppKit retain normal resize/zoom semantics elsewhere. The
        // ordinary management window should not offer an oversized proposal
        // only to shrink afterward. Final fitting still handles its origin.
        guard sender === settings?.window, sender.inLiveResize,
              !sender.styleMask.contains(.fullScreen), let screen = sender.screen else { return frameSize }
        return MainWindowGeometry.liveResizeSize(frameSize, current: sender.frame, in: settingsWorkArea(on: screen),
                                                 minimumFrameSize: MainWindowGeometry.minimumFrameSize(of: sender))
    }

    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settings?.window,
              !window.inLiveResize else { return }
        // Accessibility, system tiling and programmatic size changes do not
        // send didEndLiveResize. Reconcile the same native window after its
        // final layout, without moving it during a user's live resize.
        constrainSettingsWindow()
    }

    func windowDidMove(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settings?.window else { return }
        // Native layout tools can set size and origin in separate calls. The
        // later move must use the same final-frame constraint as the resize.
        constrainSettingsWindow()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settings?.window else { return }
        constrainSettingsWindow()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settings?.window else { return }
        constrainSettingsWindow()
    }
    private func refreshSettingsExposure() {
        guard settingsWindowOpen, let window = settings?.window, host?.isRunning == true else {
            settingsPreview.withdraw()
            return
        }
        settingsPreview.update(visible: window.isVisible && window.occlusionState.contains(.visible),
                               miniaturized: window.isMiniaturized, appHidden: NSApp.isHidden,
                               sessionUnavailable: sessionUnavailable)
    }

    private func updateSettingsContent() {
        #if canImport(SaytileKit)
        guard profileSwitch == nil else { return }
        let importer = PublicReleasePreset.isActive ? nil : profileOptions.map { AnyView(ProfileImportSettings(options: $0)) }
        #else
        let importer: AnyView? = nil
        #endif
        guard let host, let window = settings?.window else { return }
        let view = NSHostingView(rootView: SettingsView(host:host,inventory:settingsScreens,previewExposure:settingsPreview,navigation:settingsNavigation,domains:modules,profileImport:importer,applicationServices:AnyView(applicationServices),
            dataStorage: PublicReleasePreset.isActive ? AnyView(NearpaneDataPanel.shared.content(in: window)) : nil,
            requestSecondary: { [weak self] id in self?.panels?.request(id); self?.updatePanels() },
            dismissSpaces: { [weak self] id in self?.panels?.dismiss(id); self?.updatePanels() },
            menuVisibilityChanged: { [weak self] visible in self?.statusItem?.isVisible = visible || self?.presentationPause.isActive == true },
            placementChanged: { [weak self] in self?.updatePanels() }))
        // The native window owns its bounded outer geometry. Match the existing
        // profile-content path instead of allowing a new host view to grow it.
        view.sizingOptions = []
        // The native titlebar remains draggable; SettingsView reserves its traffic lights.
        view.safeAreaRegions = []
        view.frame = NSRect(origin: .zero, size: window.contentRect(forFrameRect: window.frame).size)
        view.autoresizingMask = [.width, .height]
        window.contentView = MainWindowBackdrop(content: view)
    }

    #if canImport(SaytileKit)
    /// Exercise the packaged product in an executable-bound, disposable cloud profile.
    func renderSettingsReadback(_ session: NativeAcceptanceSession) async throws {
        #if DEBUG
        session.traceStartup("render-entered")
        // Direct fixture launch skips applicationDidFinishLaunching and its
        // initial session sample. Apply the same real console/display guard
        // before asking the production status menu for its available actions.
        readDesktopAvailability(.sample)
        let app = NSApplication.shared
        session.traceStartup("render-activation-policy-ready")
        session.traceStartup("profile-prepare-begin")
        let desktopVisual = ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_DESKTOP_VISUAL"] == session.directory.lastPathComponent
        if desktopVisual { try await SidebarDesktopAcceptance.prepareAssets(session) }
        let settingsExperience = ProcessInfo.processInfo.environment["NEARPANE_SETTINGS_EXPERIENCE"] == session.directory.lastPathComponent
        let settingsInstallation: OfficialModuleStore?
        if settingsExperience {
            settingsInstallation = try await SettingsModuleLifecycleAcceptance.prepareInstallation(session)
        } else { settingsInstallation = nil }
        session.traceStartup("profile-prepare-end")
        session.traceStartup("embedded-create-begin")
        let embedded = EmbeddedModules(support: session.support.appendingPathComponent("Nearpane"),
                                       testSession: session.directory, candidate: true, installation: settingsInstallation)
        session.traceStartup("embedded-create-end")
        modules = embedded
        connectManagementNavigation(embedded)
        let store = FileConfigurationStore(url: session.support.appendingPathComponent("Nearpane/host-configuration.json"))
        let experienceV24 = ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V24"] == session.directory.lastPathComponent
        let browserFullscreen = ProcessInfo.processInfo.environment["NEARPANE_BROWSER_FULLSCREEN"] == session.directory.lastPathComponent
        // Settings uses real installation/lifecycle gates with local ad-hoc fixture
        // ZIPs. Fullscreen fixtures exercise linked Stable tools. Neither qualifies
        // official release signatures; production installation/defaults are unchanged.
        session.traceStartup("host-create-begin")
        let host: HostSession
        if settingsExperience {
            host = embedded.makeHost(store: store, provider: UnavailableDesktopProvider())
        } else if experienceV24 || browserFullscreen {
            host = HostSession(store: store,
                provider: NativeDesktopProvider.packaged(toolsPresentationOnly: true),
                includeSampleModules: false,
                coreFactories: embedded.factories.filter { PublicReleasePreset.hostModuleIDs.contains($0.key) },
                publicRelease: true)
        } else {
            host = embedded.makeHost(store: store, provider: UnavailableDesktopProvider())
        }
        session.traceStartup("host-create-end")
        self.host = host
        session.traceStartup("host-start-begin")
        await host.start()
        session.traceStartup("host-start-end")
        session.traceStartup("voice-wait-begin")
        await embedded.voice.waitForTransition()
        session.traceStartup("voice-wait-end")
        session.traceStartup("tray-connect-begin")
        await embedded.tray.connect()
        session.traceStartup("tray-connect-end")
        if settingsExperience {
            session.traceStartup("permission-refresh-begin")
            embedded.startPermissionGuidance(host: host, presentAutomaticGuidance: false)
            await embedded.permissions.refresh()
            session.traceStartup("permission-refresh-end")
        } else if ProcessInfo.processInfo.environment["NEARPANE_WORKBENCH_EXPERIENCE"] == session.directory.lastPathComponent {
            // This fixture has no installation service. Let the production page
            // supply its live management requirements only while it is visible.
            embedded.permissions.start(presentAutomaticGuidance: false) { [] }
        }
        session.traceStartup("settings-prepare-begin")
        connectUpdater(ApplicationUpdater(allowNetwork: false), modules: embedded)
        settingsScreens.update(SystemScreens.geometry())
        settingsNavigation.showModules()
        session.traceStartup("settings-prepare-end")
        // Construct the window through the same path used by the menu and module
        // deep links, including its retained controller and close notifications.
        session.traceStartup("show-settings-begin")
        let settingsOpenStarted = ContinuousClock().now
        if settingsExperience { showGeneralSettings() } else { showSettings() }
        session.traceStartup("show-settings-end")
        guard let window = settings?.window else { throw CocoaError(.validationMissingMandatoryProperty) }
        window.appearance = NSAppearance(named: .aqua)
        session.traceStartup("acceptance-dispatch-begin")
        do {
            if browserFullscreen {
                try await BrowserFullscreenAcceptance.run(session: session, host: host, modules: embedded, mainWindow: window)
            } else if settingsExperience {
                try await SettingsExperienceAcceptance.run(session: session, host: host, modules: embedded,
                    navigation: settingsNavigation, window: window, initialOpenStarted: settingsOpenStarted,
                    openMainWindow: { [self] in
                        showSettings()
                        return settings?.window
                    })
            } else if experienceV24 {
                try await ExperienceV24Acceptance.run(session: session, host: host, modules: embedded, mainWindow: window)
            } else if ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V23"] == session.directory.lastPathComponent {
                let menuOnly = ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V23_MENU_ONLY"] == session.directory.lastPathComponent
                if !menuOnly {
                    try await ExperienceV23Acceptance.run(session: session, host: host, modules: embedded, mainWindow: window)
                }
                installMenu()
                guard let item = statusItem else { throw CocoaError(.validationMissingMandatoryProperty) }
                defer {
                    item.menu?.cancelTracking()
                    NSStatusBar.system.removeStatusItem(item)
                    statusItem = nil
                }
                if menuOnly {
                    try await ExperienceV23VisualAcceptance.runMenuOnly(session: session, mainWindow: window, statusItem: item)
                } else {
                    try await ExperienceV23VisualAcceptance.run(session: session, host: host, modules: embedded,
                        mainWindow: window, statusItem: item)
                }
            } else if desktopVisual {
                try await SidebarDesktopAcceptance.run(session: session, host: host, modules: embedded, window: window)
            } else if let mode = ProcessInfo.processInfo.environment["NEARPANE_QUICK_NOTES_ACCEPTANCE"] {
                try await QuickNotesAcceptance.run(mode: mode, session: session, host: host, modules: embedded,
                    navigation: settingsNavigation, window: window, openMainWindow: { [self] in
                        showSettings()
                        return settings?.window
                    })
            } else {
                // The native workbench uses the same primary surface read by
                // the retained main window's production geometry delegate.
                let previousSurface = surface
                let workbenchSurface = EdgeWindowController(host: host, modules: embedded)
                surface = workbenchSurface
                defer {
                    workbenchSurface.hide()
                    if surface === workbenchSurface { surface = previousSurface }
                }
                try await UnifiedWorkbenchAcceptance.run(session: session, host: host, modules: embedded,
                    navigation: settingsNavigation, window: window, primarySurface: workbenchSurface,
                    menu: makeStatusMenu(), openMainWindow: { [self] in
                        showSettings()
                        return settings?.window
                    })
            }
            session.traceStartup("acceptance-dispatch-end")
            let titles = try verifiedStatusMenuTitles(makeStatusMenu())
            try JSONEncoder().encode(titles).write(to: session.directory.appendingPathComponent("status-menu.json"), options: .atomic)
        } catch {
            session.traceStartup("acceptance-failed")
            window.close()
            _ = await embedded.prepareStageWindowShutdown()
            host.stop()
            await embedded.finishStopping()
            throw error
        }
        if ProcessInfo.processInfo.environment["NEARPANE_QUICK_NOTES_ACCEPTANCE"] == "ui" {
            // A successful notes trial must exercise the actual asynchronous
            // application delegate, not the acceptance helper's manual drain.
            // The retained async call keeps this delegate alive until AppKit
            // terminates the process or the bounded failure timeout expires.
            let expected = embedded.quickNotesVerificationState
            let directory = session.support.appendingPathComponent("Nearpane", isDirectory: true)
            let target = session.directory.appendingPathComponent("quick-notes/normal-termination.json")
            let observer = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                object: app, queue: .main) { [self, embedded, host] _ in
                    MainActor.assumeIsolated {
                        let unchanged = embedded.quickNotesVerificationState == expected
                        let persisted = embedded.quickNotesVerificationReload(directory: directory) == expected
                        let committed = terminationCommitted && !host.isRunning
                        let result: [String: Any] = ["schema": 1,
                            "status": unchanged && persisted && committed ? "PASS" : "FAIL",
                            "willTerminateNotificationObserved": true,
                            "productionTerminationCommitted": terminationCommitted,
                            "hostStopped": !host.isRunning, "stateUnchanged": unchanged,
                            "diskMatches": persisted, "pid": getpid(),
                            "scope": "Real NSApp.terminate and production applicationShouldTerminate delegate on the isolated native profile"]
                        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
                            try? data.write(to: target, options: .atomic)
                        }
                    }
                }
            defer { NotificationCenter.default.removeObserver(observer) }
            app.delegate = self
            // AppKit's terminateLater flow may enter its own event loop. Start
            // it from an AppKit run-loop callback, after this async caller has
            // yielded its MainActor job, so the delegate's asynchronous drain
            // can run just as it does after the user's Quit menu action.
            RunLoop.main.perform(inModes: [.default]) {
                MainActor.assumeIsolated { NSApplication.shared.terminate(nil) }
            }
            try await Task.sleep(for: .seconds(30))
            throw CocoaError(.userCancelled, userInfo: [NSLocalizedDescriptionKey:
                "The production termination delegate did not finish the isolated notes trial."])
        }
        window.close()
        _ = await embedded.prepareStageWindowShutdown()
        host.stop()
        await embedded.finishStopping()
        #else
        throw CocoaError(.featureUnsupported)
        #endif
    }

    private func renderHiddenSettings(_ window: NSWindow, to url: URL) async throws {
        guard let view = window.contentView else { throw CocoaError(.validationMissingMandatoryProperty) }
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard !window.isVisible, !window.isMainWindow, !window.isKeyWindow,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.featureUnsupported) }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let image = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try image.write(to: url, options: .withoutOverwriting)
    }
    #endif

    private var applicationServices: some View {
        Form {
            Section { BundledDomainVersions() }
            if let updater { ApplicationUpdateSettings(updater: updater) }
            Section("帮助与恢复") {
                Button("数据与存储…") { [weak self] in self?.showPersonalData() }
                Button("使用帮助") { [weak self] in self?.showGettingStarted() }
                Button("启动诊断…") { LaunchRecovery.showDiagnostics() }
            }
            #if canImport(RiftletCore) && canImport(SaytileKit)
            if let feedback { Section { ProductFeedbackSettings(controller: feedback) } }
            #endif
        }.formStyle(.grouped).toggleStyle(.switch).controlSize(.small)
    }

    #if canImport(SaytileKit)
    enum ProfileSwitchBlock: Int { case notebook = 2, voiceDraft = 4, configuration = 6 }

    // Profile replacement must not withdraw input or retire a writer until all
    // three stores agree. The last checks run on the same turn as host.stop().
    static func stopForProfileSwitch(host: HostSession, modules: EmbeddedModules,
                                     withdraw: () -> Void) async -> ProfileSwitchBlock? {
        guard await modules.finishNotebookSaving() else { return .notebook }
        guard await modules.finishVoiceDraftSaving() else { return .voiceDraft }
        var blocked = ProfileSwitchBlock.configuration
        let stopped = await host.stopAfterSavingConfiguration {
            guard modules.prepareNotebookShutdown() else { blocked = .notebook; return false }
            guard modules.voiceDraftsReadyForRelease else { blocked = .voiceDraft; return false }
            withdraw()
            return true
        }
        return stopped ? nil : blocked
    }

    private func switchProfile(_ action: String, source: URL?, groups: [String], token: String) async throws -> ProfileReply {
        guard !PublicReleasePreset.isActive else {
            throw NSError(domain: "com.holdsnow.nearpane.profile", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "此版本未开放旧测试版的资料导入。当前资料已保留。"])
        }
        guard terminationTask == nil, !terminationCommitted else {
            throw NSError(domain: "com.holdsnow.nearpane.profile", code: 5,
                          userInfo: [NSLocalizedDescriptionKey: "正在准备退出，请稍后重试。"])
        }
        guard updater?.canSwitchProfile != false else {
            throw NSError(domain: "com.holdsnow.nearpane.profile", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "请先完成或取消应用更新，再切换资料。"])
        }
        guard profileSwitch == nil, let root = profileLease?.root, let host, let modules else { throw CancellationError() }
        // Own the switch before the first suspension, including the save phase.
        let operation = Task { @MainActor () throws -> ProfileReply in
            let blocked = await Self.stopForProfileSwitch(host: host, modules: modules) {
                settingsPreview.withdraw()
                replaceProfileContent(ProgressView("正在切换资料…").padding())
                panels?.withdrawForTermination()
                surface?.window?.orderOut(nil)
                modules.stopPermissionGuidance()
            }
            if let blocked {
                profileSwitch = nil
                let reason: String
                switch blocked {
                case .notebook:
                    settingsNavigation.showNotebookLibrary()
                    showSettings()
                    reason = "随手记或文字副本尚未保存。请完成保存后再切换资料。"
                case .voiceDraft:
                    reason = modules.voiceSaveIssue ?? "语音草稿尚未保存，请恢复写入后再切换资料。"
                case .configuration:
                    reason = "设置尚未保存。当前资料已保留，请恢复写入后重试。"
                }
                throw NSError(domain: "com.holdsnow.nearpane.profile", code: blocked.rawValue,
                              userInfo: [NSLocalizedDescriptionKey: reason])
            }
            do {
                // Keep the window controller and writer lease through restoration.
                guard await modules.prepareStageWindowShutdown() else { throw StageSwitchError.ownership }
                panels?.stop()
                await modules.finishStopping(restoreWindows: false)
                await host.waitForDesktopStop()
                self.host = nil
                self.modules = nil
                self.panels = nil
                self.surface = nil
                profileLease = nil
                if let source {
                    let name = source.lastPathComponent
                    guard name.hasPrefix("Nearpane Alpha ") else { throw CocoaError(.fileReadInvalidFileName) }
                    try ProfileImportOptions.requireClosed(String(name.dropFirst("Nearpane Alpha ".count)))
                }
                let result = try await ProfileHelper.run(action, root: root, source: source, sections: groups, token: token)
                showSwitchResult(result.message)
                return result
            } catch {
                showSwitchResult(error.localizedDescription)
                throw error
            }
        }
        profileSwitch = operation
        return try await operation.value
    }

    private func replaceProfileContent(_ contents: some View) {
        guard let window = settings?.window else { return }
        let frame = window.frame
        let view = NSHostingView(rootView: contents)
        view.sizingOptions = []
        view.frame = NSRect(origin: .zero, size: window.contentRect(forFrameRect: frame).size)
        view.autoresizingMask = [.width, .height]
        window.contentView = view
        if window.frame != frame { window.setFrame(frame, display: true) }
    }

    private func showSwitchResult(_ message: String) {
        replaceProfileContent(VStack(alignment: .leading, spacing: 12) {
            Text(message).textSelection(.enabled)
            Text("请退出后重新打开 Nearpane。启动时会核对上次切换的结果；可在「设置 → 模块」中再次导入或恢复上一份资料。").font(.callout)
            Button("退出 Nearpane") { NSApp.terminate(nil) }.accessibilityIdentifier("np.profile.quit")
        }.frame(maxWidth: .infinity, alignment: .leading).padding(24))
    }
    #endif

    @objc private func quit() { NSApp.terminate(nil) }
}
