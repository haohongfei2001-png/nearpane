import AppKit
import Carbon.HIToolbox
import CReadOnlySpaces
import Darwin
import NearpaneCore
import NearpaneOrdinaryWindowRuntime
import NearpaneWindowEngine
import QuartzCore
import Security

/// An isolated app exercises the real R4 views and their production click handlers.
/// The configuration names only the two signed fixture processes created by run.py.
/// An engine receipt alone never sets PRODUCT_R4_PASS.
@MainActor public enum IndependentStageAcceptance {
    struct Configuration: Decodable {
        struct Window: Decodable, Sendable { let index: Int; let number: UInt32 }
        struct Fixture: Decodable, Sendable {
            let directory: String, executable: String
            let cdhash: String?
            let pid: Int32, birth: UInt64
            let windows: [Window]
        }
        let schema: Int, nonce: UUID, output: String, profile: String, iterations: Int
        let purpose: String?
        let productScenario: String?
        let fixtureLayout: String?
        let systemHelper: String?
        let r4Controller: String?
        let operatorRapid: OperatorRapid?
        let fixtures: [Fixture]
    }
    struct OperatorRapid: Decodable {
        struct Desktop: Decodable { let id: UInt64, uuid: UUID }
        let nonce: UUID, display: UUID, home: UInt64, pair: [Desktop], input: [UInt32]
        let protectedTopology: DisplayTopology

        @MainActor func permitsScope(_ config: Configuration) -> Bool {
            guard nonce == config.nonce, home > 0, pair.count == 2, pair.allSatisfy({ $0.id > 0 }),
                  Set(pair.map(\.id)).count == 2, Set(pair.map(\.uuid)).count == 2, pair.contains(where: { $0.id == home }),
                  let raw = NPReadInventory() as? [[String: Any]],
                  IndependentStageAcceptance.displayTopology(display: display, inventory: raw,
                    screens: IndependentStageAcceptance.screenTopology()) == protectedTopology,
                  let row = IndependentStageAcceptance.displayRow(raw, display: display),
                  let current = row["Current Space"] as? [String: Any], current["id64"] as? UInt64 == home,
                  current["type"] as? Int == 0, let spaces = row["Spaces"] as? [[String: Any]],
                  pair.allSatisfy({ original in spaces.filter { item in
                      item["type"] as? Int == 0 && item["id64"] as? UInt64 == original.id &&
                      (item["uuid"] as? String).flatMap(UUID.init(uuidString:)) == original.uuid
                  }.count == 1 }) else { return false }
            return true
        }

        @MainActor func permits(_ config: Configuration, expectedFront: Int32? = nil) -> Bool {
            guard permitsScope(config), input == NativeSelectionPermit.inputCounters(),
                  let session = CGSessionCopyCurrentDictionary() as? [String: Any],
                  session[kCGSessionUserIDKey as String] as? UInt32 == getuid(), session[kCGSessionOnConsoleKey as String] as? Bool == true,
                  session[kCGSessionLoginDoneKey as String] as? Bool == true, session["CGSSessionScreenIsLocked"] as? Bool != true,
                  let front = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  expectedFront == nil || expectedFront == front else { return false }
            return front == getpid() || config.fixtures.contains { f in
                guard f.pid == front, let original = try? OrdinaryProcessImage.read(f.pid) else { return false }
                return original.launch == f.birth && original.executable == URL(fileURLWithPath: f.executable).resolvingSymlinksInPath()
            }
        }
    }

    // The same shape is retained by operator_desktops / physical-gesture.swift.
    // Only the selected display may change its current native Space during a run.
    struct DisplayTopology: Codable, Equatable {
        struct Screen: Codable, Equatable { let display: UUID, bounds: [Double], scale: Double, rotation: Double }
        struct Space: Codable, Equatable { let id64: UInt64, type: Int, uuid: String? }
        struct Current: Codable, Equatable { let id64: UInt64, type: Int?, uuid: String? }
        struct Display: Codable, Equatable { let display: UUID, current: Current, spaces: [Space] }
        let screens: [Screen], otherDisplays: [Display]
    }
    private static var targetDisplay: (id: UUID, topology: DisplayTopology, pair: [UInt64: UUID]?)?

    static func displayRow(_ inventory: [[String: Any]], display: UUID) -> [String: Any]? {
        let rows = inventory.filter { ($0["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)) == display }
        return rows.count == 1 ? rows[0] : nil
    }

    static func displayTopology(display: UUID, inventory: [[String: Any]], screens: [[String: Any]]) -> DisplayTopology? {
        let ids = inventory.compactMap { ($0["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)) }
        let physical = screens.compactMap { ($0["display"] as? String).flatMap(UUID.init(uuidString:)) }
        guard ids.count == inventory.count, Set(ids).count == ids.count, ids.contains(display),
              physical.count == screens.count, Set(physical).count == physical.count, Set(ids) == Set(physical) else { return nil }
        let others = inventory.filter { ($0["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)) != display }.compactMap { row -> [String: Any]? in
            guard let id = row["Display Identifier"] as? String, let current = row["Current Space"] as? [String: Any],
                  let spaces = row["Spaces"] as? [[String: Any]] else { return nil }
            return ["display": id, "current": current.filter { ["id64", "uuid", "type"].contains($0.key) },
                    "spaces": spaces.map { $0.filter { ["id64", "uuid", "type"].contains($0.key) } }]
        }.sorted { ($0["display"] as! String) < ($1["display"] as! String) }
        let ordered = screens.sorted { ($0["display"] as! String) < ($1["display"] as! String) }
        guard others.count == inventory.count - 1,
              let bytes = try? JSONSerialization.data(withJSONObject: ["screens": ordered, "otherDisplays": others]),
              let result = try? JSONDecoder().decode(DisplayTopology.self, from: bytes),
              result.screens.allSatisfy({ $0.bounds.count == 4 && $0.bounds.allSatisfy(\.isFinite) &&
                  $0.bounds[2] > 0 && $0.bounds[3] > 0 && $0.scale > 0 && $0.scale.isFinite && $0.rotation.isFinite }),
              result.otherDisplays.allSatisfy({ row in
                  guard !row.spaces.isEmpty, row.spaces.allSatisfy({ $0.id64 > 0 && $0.type >= 0 }),
                        Set(row.spaces.map(\.id64)).count == row.spaces.count,
                        let active = row.spaces.first(where: { $0.id64 == row.current.id64 }) else { return false }
                  return (row.current.type == nil || row.current.type == active.type) &&
                      (row.current.uuid == nil || row.current.uuid == active.uuid)
              }) else { return nil }
        return result
    }

    private static func screenTopology() -> [[String: Any]] {
        let screens = NSScreen.screens
        let rows = screens.compactMap { screen -> [String: Any]? in
            guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? UInt32,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
            let bounds = CGDisplayBounds(id)
            return ["display": CFUUIDCreateString(nil, uuid) as String, "bounds": [bounds.minX, bounds.minY, bounds.width, bounds.height],
                    "scale": screen.backingScaleFactor, "rotation": CGDisplayRotation(id)]
        }
        return rows.count == screens.count ? rows : []
    }

    private static func scopedInventory() -> [[String: Any]]? {
        guard let targetDisplay, let raw = NPReadInventory() as? [[String: Any]],
              displayTopology(display: targetDisplay.id, inventory: raw, screens: screenTopology()) == targetDisplay.topology else { return nil }
        return raw
    }

    private static func targetScreen() -> NSScreen? {
        guard let targetDisplay, scopedInventory() != nil else { return nil }
        let matches = NSScreen.screens.filter { screen in
            guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? UInt32,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return false }
            return UUID(uuidString: CFUUIDCreateString(nil, uuid) as String) == targetDisplay.id
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func targetBounds() -> CGRect? {
        (targetScreen()?.deviceDescription[.init("NSScreenNumber")] as? UInt32).map(CGDisplayBounds)
    }

    struct Target: Sendable {
        let fixture: Configuration.Fixture, window: Configuration.Window, frame: CGRect, home: UInt64
        var key: NativeSpaceWindow { .init(pid: fixture.pid, birth: fixture.birth, number: window.number) }
    }
    private struct FailedFixtureYellow {
        let receiver: AXUIElement, target: NativeSpaceWindow, owner: StageEngineOwner, scope: StageGroupScope
        let input: [UInt32], epoch: UUID, command: Int
        var cleanupFront: OrdinaryProcessImage?
    }
    struct WindowPhysicalRead: Sendable {
        let birth: UInt64?, executable: URL?, expectedExecutable: URL
        let observed: (pid: Int32, frame: CGRect, visible: Bool)?
        let membership: [UInt64]?, reverseMembership: [UInt32]?
        var minimizedReturnInventory: [UInt64]? = nil
    }
    private struct PhysicalStateRead: Sendable {
        let start: TimeInterval
        var end: TimeInterval
        var windows: [WindowPhysicalRead]
        let rootTimeoutError: Int32?, focusedWindowError: Int32?, focusedTimeoutError: Int32?
        let focusedElementTypeConfirmed: Bool, focusedNumber: UInt32?
    }
    private struct Failure: Error { let reason: String }

    enum ProductScenario: String { case full, nativeSplitHost, switching, rapidSelection, rapidTakeover, mixedSelection, naturalSibling, lastVisibleYellow, physicalGestures, sidebarPairGeometry, sidebarOverlapGeometry, sidebarPressureTop, sidebarPressureBottom, sidebarPressureLeft, sidebarPressureRight
        var requiresCommittedLayoutReadback: Bool {
            [.full, .switching, .rapidSelection, .mixedSelection].contains(self)
        }
        var pressureEdge: SurfaceEdge? {
            switch self {
            case .sidebarPressureTop: .top
            case .sidebarPressureBottom: .bottom
            case .sidebarPressureLeft: .left
            case .sidebarPressureRight: .right
            default: nil
            }
        }
    }

    static func productScenario(_ value: String?, purpose: String?) -> ProductScenario? {
        guard let scenario = ProductScenario(rawValue: value ?? "full"),
              scenario == .full || purpose == nil || purpose == "product" else { return nil }
        return scenario
    }

    static func lifecycleScope(displayID: String, home: UInt64, scopes: [ManagedDisplayScope]) -> StageGroupScope? {
        let displays = scopes.filter { $0.displayID == displayID }
        guard home > 0, let display = UUID(uuidString: displayID), displays.count == 1,
              let records = displays.first?.records else { return nil }
        let current = records.filter(\.isCurrent)
        guard current.count == 1, let record = current.first, record.id == String(home),
              let ordinary = record.ordinaryUUID else { return nil }
        return StageGroupScope(display: display, nativeSpace: ordinary)
    }

    /// Resolve the original fixtures' own current ordinary home. Other displays
    /// and pre-existing Spaces remain part of the full read-only inventory.
    static func fixtureScope(home: UInt64, inventory: [[String: Any]]?) -> StageGroupScope? {
        guard home > 0, let inventory else { return nil }
        let matches = inventory.filter { ($0["Current Space"] as? [String: Any])?["id64"] as? UInt64 == home }
        guard matches.count == 1, let row = matches.first,
              let display = (row["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)),
              inventory.filter({ ($0["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)) == display }).count == 1,
              let current = row["Current Space"] as? [String: Any], current["type"] as? Int == 0,
              let spaces = row["Spaces"] as? [[String: Any]] else { return nil }
        let homes = spaces.filter { $0["id64"] as? UInt64 == home }
        guard homes.count == 1, let original = homes.first, original["type"] as? Int == 0,
              let uuid = (original["uuid"] as? String).flatMap(UUID.init(uuidString:)),
              current["uuid"] == nil || (current["uuid"] as? String).flatMap(UUID.init(uuidString:)) == uuid else { return nil }
        return .init(display: display, nativeSpace: uuid)
    }

    static func acceptedR4Input(_ navigation: NativeSidebarNavigation, after previous: UUID) -> NativeSidebarNavigation.R4DisplayStamp? {
        guard let accepted = navigation.lastAcceptedR4Selection,
              accepted.job != previous, accepted.job == navigation.generation,
              accepted.epoch == navigation.ownershipEpoch, navigation.dispatchAvailable else { return nil }
        return accepted
    }

    static func r4ButtonIdentifiers(pid: Int32, number: UInt32, verifiedDisplay: String,
                                    verifiedHome: UInt64, group: UUID, exactMember: Bool) -> Set<String> {
        let window = "current-desktop-window:\(pid):\(number)"
        guard exactMember else {
            return ["native-held-group:" + group.uuidString, "stage-group-select:" + group.uuidString, window]
        }
        // Physical restoration can finish before the coalesced presentation is
        // published. Use the original verified fixture scope to locate this exact
        // member once the real AX tree catches up; a group button cannot substitute
        // for the requested member's focus action.
        return [window, "native-space-window:\(verifiedDisplay):\(verifiedHome):\(pid):\(number)"]
    }

    static func configurationDirectoriesMatch(configuration: URL, output: URL, profile: URL, purpose: String? = nil) -> Bool {
        func canonical(_ url: URL) -> URL { url.resolvingSymlinksInPath().standardizedFileURL }
        func parent(_ url: URL) -> String { canonical(canonical(url).deletingLastPathComponent()).path }
        // Resolve the existing parent as well as the child. On 26A428 an absent
        // profile can retain /private/tmp while its existing output becomes /tmp.
        // A resolved child that actually escapes the output still fails.
        let directory = canonical(output).path
        guard configuration.isFileURL, output.isFileURL, profile.isFileURL,
              parent(configuration) == directory else { return false }
        if purpose == "hostCrash" || purpose == "restartLifecycle" {
            let phase = canonical(output)
            let original = phase.deletingLastPathComponent().appendingPathComponent("product", isDirectory: true)
            let expected = original.appendingPathComponent("profile", isDirectory: true)
            var isDirectory: ObjCBool = false
            return phase.lastPathComponent == "product-crash" && canonical(original).path == original.path &&
                canonical(profile).path == expected.path && canonical(expected).path == expected.path &&
                FileManager.default.fileExists(atPath: expected.path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
        return parent(profile) == directory
    }

    public static func run(configuration url: URL) async -> Int32 {
        let config: Configuration
        do { config = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: url)) }
        catch { return 2 }
        return await run(configuration: url, config: config, cohort: nil)
    }

    /// Metadata from this process. Missing kernel, signing, or bundle fields stay unknown.
    static func hostPermissionObservation() -> [String: Any] {
        let pid = getpid()
        let image = try? OrdinaryProcessImage.read(pid)
        let digest = try? OrdinaryProcessImage.signingDigest(pid)
        let bundle = Bundle.main
        return [
            "uptime": ProcessInfo.processInfo.systemUptime,
            "pid": pid,
            "birth": image?.launch as Any? ?? NSNull(),
            "executable": image.flatMap { OrdinaryProcessImage.canonicalPath($0.executable) } as Any? ?? NSNull(),
            "cdhash": digest?.map { String(format: "%02x", $0) }.joined() as Any? ?? NSNull(),
            "bundleID": bundle.bundleIdentifier as Any? ?? NSNull(),
            "version": bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? NSNull(),
            "build": bundle.object(forInfoDictionaryKey: "CFBundleVersion") ?? NSNull(),
            "sourceRevision": bundle.object(forInfoDictionaryKey: "NearpaneSourceRevision") ?? NSNull(),
            "accessibility": AXIsProcessTrusted(),
            "screenCapture": CGPreflightScreenCaptureAccess(),
            "postEvent": CGPreflightPostEventAccess(),
            "listenEvent": CGPreflightListenEventAccess()
        ]
    }

    public typealias PassiveMetrics = @MainActor (HostSession, EmbeddedModules, DisplayPanels) -> @MainActor () -> Void

    public static func runSigned(configuration url: URL, metrics: @escaping PassiveMetrics) async -> Int32 {
        do {
            let (config, cohort) = try await SignedStageProductCohort.admit(url)
            defer { cohort.grant.invalidate() }
            return await run(configuration: url, config: config, cohort: cohort, metrics: metrics)
        } catch {
            FileHandle.standardError.write(Data(("signedProductCohortRefused: " + String(describing: error) + "\n").utf8))
            return 2
        }
    }

    private static func run(configuration url: URL, config: Configuration, cohort: SignedStageProductCohort?, metrics: PassiveMetrics? = nil) async -> Int32 {
        let output = URL(fileURLWithPath: config.output).standardizedFileURL
        var report: [String: Any] = ["schema": 1, "status": "BLOCKED", "reason": "preflight",
            "selectionTimingSchema": 1,
            "nonce": config.nonce.uuidString.lowercased(), "purpose": config.purpose ?? "product",
            "productScenario": config.productScenario ?? "full",
            "actualR4Inputs": 0, "foreignWindowReadback": false, "cleanup": true,
            "missionControl": "NOT_RUN", "desktopGestures": "NOT_RUN", "fullScreenSplitView": "NOT_RUN",
            "nativeFullScreen": "NOT_RUN", "nativeDesktopSwitch": "NOT_RUN", "appExpose": "NOT_RUN",
            "nativeDesktopReveal": "NOT_RUN",
            "newWindowLifecycle": "NOT_RUN", "windowCloseLifecycle": "NOT_RUN", "applicationExitLifecycle": "NOT_RUN",
            "coldHiddenPreview": "NOT_RUN",
            "yellowButtonRouting": "NOT_RUN", "groupMergeSplit": "NOT_RUN", "qualificationGranted": false]
        if let cohort {
            report["signedProductCohort"] = ["phase": cohort.grant.request.phase.rawValue,
                "challenge": cohort.grant.request.challenge.uuidString, "evidence": cohort.grant.request.evidenceID.uuidString,
                "sourceRevision": cohort.grant.request.sourceRevision, "hostCDHash": cohort.grant.request.hostCDHash,
                "workerSHA256": cohort.grant.request.workerSHA256]
        }
        var events = [[String: Any]](), selectionNavigation = [[String: Any]](), selectionRejections = [[String: Any]]()
        var capturesSelectionNavigation = false
        func record(_ phase: String, _ fields: [String: Any] = [:]) {
            var row = fields; row["phase"] = phase; row["uptime"] = ProcessInfo.processInfo.systemUptime
            events.append(row)
        }
        func save() {
            report["events"] = events
            if capturesSelectionNavigation {
                report["selectionNavigation"] = selectionNavigation
                report["selectionRejections"] = selectionRejections
            }
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: output.appendingPathComponent("product-result.json"), options: .atomic)
            }
        }
        guard let productScenario = Self.productScenario(config.productScenario, purpose: config.purpose) else {
            report["reason"] = "invalidProductScenario"; save(); return 2
        }
        let measurement = [.switching, .rapidSelection, .mixedSelection].contains(productScenario)
        let fixtureLayout = config.fixtureLayout ?? "automatic"
        guard fixtureLayout == "automatic" || (fixtureLayout == "naturalSize" &&
                (measurement || productScenario == .nativeSplitHost) && cohort == nil) else {
            report["reason"] = "invalidFixtureLayoutMeasurement"; save(); return 2
        }
        report["fixtureLayout"] = fixtureLayout
        // Full and restarted lifecycle steps are sequential product operations,
        // too. Visibility of the original small fixture is not a finished layout.
        let measuresCurrentLayout = productScenario.requiresCommittedLayoutReadback && fixtureLayout == "automatic"
        if measuresCurrentLayout { report["automaticLayoutReadbackRequired"] = true }
        if fixtureLayout == "naturalSize" { report["automaticTilingValidation"] = "NOT_RUN" }
        // These snapshots bracket the timed input sequence and teardown. Only
        // the independent Controller can certify the original inventory's return.
        func recordMixedInventory(_ checkpoint: String) {
            guard productScenario == .mixedSelection else { return }
            let began = ProcessInfo.processInfo.systemUptime
            let numbers = NPReadAllSpaceNumbers() as? [UInt64]
            record("mixedSpaceInventory", ["checkpoint": checkpoint, "readStart": began,
                "numbers": numbers.map { $0 as Any } ?? NSNull()])
        }
        let pressureEdge = productScenario.pressureEdge
        if pressureEdge != nil {
            guard let cohort, cohort.grant.request.phase == .product else { report["reason"] = "signedPressureRequired"; save(); return 2 }
        }
        let geometry = [.sidebarPairGeometry, .sidebarOverlapGeometry].contains(productScenario)
        if geometry, cohort?.grant.request.phase != .product {
            report["reason"] = "signedSidebarGeometryCohortRequired"; save(); return 2
        }
        if productScenario == .physicalGestures {
            guard cohort?.grant.request.phase == .product, metrics != nil else {
                report["reason"] = "signedInteractiveCohortRequired"; save(); return 2
            }
        }
        if productScenario == .rapidTakeover {
            let env = ProcessInfo.processInfo.environment
            let hosted = env["GITHUB_ACTIONS"] == "true" && env["RUNNER_ENVIRONMENT"] == "github-hosted" &&
                env["GITHUB_REPOSITORY"] == "haohongfei2001-png/nearpane" && config.operatorRapid == nil
            let physical = env["GITHUB_ACTIONS"] != "true" && config.operatorRapid?.permits(config) == true
            guard (cohort == nil && hosted) || physical, config.r4Controller != nil else {
                report["reason"] = "enrolledRapidTakeoverWorkspaceRequired"; save(); return 2
            }
        } else if let binding = config.operatorRapid {
            guard cohort != nil, binding.permitsScope(config) else {
                report["reason"] = "signedOriginalOperatorDisplayRequired"; save(); return 2
            }
        }
        let pids = Set(config.fixtures.map(\.pid))
        let admitted: @MainActor @Sendable () -> Bool = {
            if let cohort {
                return cohort.grant.matchesLiveProfile(URL(fileURLWithPath: cohort.grant.request.profile)) &&
                    Set(cohort.grant.request.fixtures.map(\.pid)) == pids
            }
            return IndependentStagePolicy.candidateRequested && pids == IndependentStagePolicy.candidatePIDs
        }
        guard admitted(), config.schema == 1,
              pids.count == 2, config.fixtures.count == 2,
              !pids.contains(getpid()), config.fixtures.map(\.windows.count).sorted() == [1, 2],
              cohort != nil || configurationDirectoriesMatch(configuration: url, output: output,
                  profile: URL(fileURLWithPath: config.profile), purpose: config.purpose) else {
            report["reason"] = "isolatedFixtureConfigurationRequired"; save(); return 2
        }
        report["hostPermissionObservation"] = hostPermissionObservation()
        save()
        guard AXIsProcessTrusted(), NPProbeReadOnlyCatalog() == 1 else {
            report["reason"] = AXIsProcessTrusted() ? "windowServerReadbackUnavailable" : "candidateAccessibilityUnavailable"
            save(); return 2
        }
        var targets = [Target]()
        for fixture in config.fixtures {
            guard let image = try? NearpaneCore.OrdinaryProcessImage.read(fixture.pid), image.launch == fixture.birth,
                  image.executable == URL(fileURLWithPath: fixture.executable).resolvingSymlinksInPath(),
                  (try? NearpaneCore.OrdinaryProcessImage.signingDigest(fixture.pid)) != nil else {
                report["reason"] = "fixtureProcessIdentityChanged"; save(); return 2
            }
            for window in fixture.windows {
                guard let row = cg(window.number), row.pid == fixture.pid, row.visible,
                      let spaces = NPReadWindowSpacesIncludingHidden(window.number) as? [UInt64], spaces.count == 1,
                      let home = spaces.first, home > 0 else {
                    report["reason"] = "fixtureBaselineUnavailable"; save(); return 2
                }
                targets.append(.init(fixture: fixture, window: window, frame: row.frame, home: home))
            }
        }
        guard targets.count == 3, Set(targets.map(\.home)).count == 1 else {
            report["reason"] = "sameOrdinaryDesktopRequired"; save(); return 2
        }
        guard let inventory = NPReadInventory() as? [[String: Any]],
              let fixtureScope = Self.fixtureScope(home: targets[0].home, inventory: inventory),
              let fixtureDisplay = SystemScreens.geometry().first(where: { UUID(uuidString: $0.id) == fixtureScope.display }),
              let topology = displayTopology(display: fixtureScope.display, inventory: inventory, screens: screenTopology()),
              config.operatorRapid.map({ $0.display == fixtureScope.display && $0.home == targets[0].home &&
                  $0.protectedTopology == topology }) != false, targetDisplay == nil else {
            report["reason"] = "fixtureCurrentOrdinaryDisplayUnavailable"; save(); return 2
        }
        targetDisplay = (fixtureScope.display, topology, config.operatorRapid.map {
            Dictionary(uniqueKeysWithValues: $0.pair.map { ($0.id, $0.uuid) })
        })
        defer { targetDisplay = nil }
        report["fixtureDisplay"] = fixtureDisplay.id
        report["fixtureHome"] = targets[0].home
        record("R4PhysicalBaseline", ["windows": targets.map {
            ["pid": $0.fixture.pid, "number": $0.window.number, "space": $0.home, "onScreen": true] as [String: Any]
        }])
        let original = NSWorkspace.shared.frontmostApplication
        let originalImage = original.flatMap { try? NearpaneCore.OrdinaryProcessImage.read($0.processIdentifier) }
        let support = URL(fileURLWithPath: config.profile).appendingPathComponent("Nearpane")
        do { try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true) }
        catch { report["reason"] = "privateProfileUnavailable"; save(); return 2 }
        guard let hostImage = try? NearpaneCore.OrdinaryProcessImage.read(getpid()) else {
            report["reason"] = "originalHostIdentityUnavailable"; save(); return 2
        }
        report["hostPID"] = getpid(); report["hostBirth"] = hostImage.launch
        report["profile"] = URL(fileURLWithPath: config.profile).resolvingSymlinksInPath().path
        let modules = EmbeddedModules(support: support, candidate: true, installation: cohort?.installation, cohort: cohort)
        let companionRequested = IndependentStageModuleAcceptance.requested(scenario: productScenario, signed: cohort != nil)
        var configuration = HostConfiguration()
        configuration.overviewShortcut = .off
        configuration.preferredDisplayID = fixtureDisplay.id
        if fixtureLayout == "naturalSize" {
            configuration.workspaces.applicationLayouts = ["com.holdsnow.stage-engine-fixture-a": .naturalSize,
                                                            "com.holdsnow.stage-engine-fixture-b": .naturalSize]
        }
        configuration.candidateTrayConnected = false
        if let pressureEdge { configuration.edge = pressureEdge }
        configuration.modules = BuiltinCatalog.productManifests.map { .init(id: $0.id, enabled:
            $0.id == BuiltinCatalog.desktop || (pressureEdge != nil && $0.id == BuiltinCatalog.files) ||
            (companionRequested && IndependentStageModuleAcceptance.moduleIDs.contains($0.id))) }
        let store: any ConfigurationStore
        if (cohort != nil || [.full, .mixedSelection, .nativeSplitHost, .physicalGestures].contains(productScenario)) && [nil, "product", "hostCrash", "restartLifecycle"].contains(config.purpose) {
            let file = support.appendingPathComponent("host-configuration.json")
            let persisted = FileConfigurationStore(url: file)
            do {
                try ProfileLease.checkPath(file)
                if config.purpose == "hostCrash" || config.purpose == "restartLifecycle" {
                    guard FileManager.default.fileExists(atPath: file.path) else { throw CocoaError(.fileReadNoSuchFile) }
                    _ = try await persisted.load()
                } else {
                    guard !FileManager.default.fileExists(atPath: file.path) else { throw CocoaError(.fileWriteFileExists) }
                    try await persisted.save(configuration)
                }
            } catch {
                report["reason"] = "originalHostConfigurationUnavailable"; save(); return 2
            }
            store = persisted
        } else { store = MemoryConfigurationStore(configuration) }
        let host = modules.makeHost(store: store, provider: NativeDesktopProvider.packaged(), cohort: cohort)
        let companion = companionRequested ? IndependentStageModuleAcceptance(modules: modules, host: host,
            support: support, nonce: config.nonce, purpose: config.purpose) : nil
        report["companionModules"] = companion?.report ?? ["status": "NOT_RUN", "reason":
            cohort != nil ? "signedCohortScopeUnchanged" : (productScenario != .full ? "focusedR4Scenario" :
                (IndependentStageModuleAcceptance.completeBuild ? "disposableHostedFullLaneRequired" : "foundationBuild"))]
        modules.workRect?.restrictOrdinaryAcceptance(to: fixtureDisplay.id)
        let previousNavigation = IndependentStageTrace.acceptanceNavigation
        if measurement {
            capturesSelectionNavigation = true
            report["selectionNavigationSource"] = "existingLifecycleEventsInMemory"
            report["selectionNavigationOverflow"] = false
            report["selectionRejectionsSource"] = "existingFailureEventsInMemory"
            report["selectionRejectionsOverflow"] = false
            IndependentStageTrace.acceptanceNavigation = { event in
                if event["rejection"] as? Bool == true {
                    guard selectionRejections.count < 16 else { report["selectionRejectionsOverflow"] = true; return }
                    selectionRejections.append(event)
                    return
                }
                guard selectionNavigation.count < 4096 else { report["selectionNavigationOverflow"] = true; return }
                selectionNavigation.append(event)
            }
        }
        defer { if measurement { IndependentStageTrace.acceptanceNavigation = previousNavigation } }
        await host.start()
        await host.setSurfaceHidden(false)
        modules.domainSelection.selectManually(BuiltinCatalog.desktop,
            favoriteIDs: Set(DualSurfacePolicy.favorites(host.configuration.modules).map(\.id)))
        let controller = EdgeWindowController(host: host, modules: modules)
        let panels = DisplayPanels(host: host, primary: controller, domains: modules)
        modules.workRect?.independentStageSnapshot = { [weak modules] in modules?.windowPreviews.currentDesktop?.managementSnapshot }
        panels.refresh = { [weak panels] in panels?.update(screens: SystemScreens.geometry()) }
        panels.managementChanged = { [weak modules] id, state, deadline in
            modules?.workRect?.ordinaryPresentation(state, display: id, deadline: deadline)
        }
        panels.update(screens: SystemScreens.geometry())
        var actualInputs = 0
        var externalR4ClientConfirmed = false
        var switchLatenciesMS = [Double]()
        var groupUsableLatenciesMS = [Double]()
        var productPassed = false
        var lastVisibleReturned = false
        var naturalSiblingReturned = false
        var siblingCleanupProbe: NaturalYellowSibling?
        var failedFixtureYellow: FailedFixtureYellow?
        var splitHostReturned = false
        var mixedReturned = false
        var geometryReturned = false, pressureReturned = false
        var switchingMeasured = false
        var rapidSelectionMeasured = false
        var gestureSessionReleased = false
        var stopMetrics: (@MainActor () -> Void)?
        defer { stopMetrics?() }
        var startedWrites = false
        var lifecycleCreated: Target?
        var lifecycleCreationUnresolved = false
        var restorePictures: Bool?
        scenario: do {
            try await companion?.start()
            if let companion { report["companionModules"] = companion.report }
            guard let feed = modules.windowPreviews.currentDesktop else { throw Failure(reason: "packagedOverviewReaderUnavailable") }
            // Let the existing focus request settle before proving the live R4
            // panel ready. Its acknowledgement is not a verified foreground claim.
            if productScenario != .physicalGestures {
                guard await ownerCommand(targets[0], action: "focus", nonce: config.nonce) else { throw Failure(reason: "fixtureStartingFocusUnavailable") }
            }
            let readyDeadline = ContinuousClock.now.advanced(by: .seconds(10))
            var groupIDs = [UInt32: UUID]()
            var candidateReady = false
            var r4RequestedDisplay: String?
            while ContinuousClock.now < readyDeadline {
                // Use the same explicit opening path as the real overview command.
                // Observation and panel visibility remain owned by DisplayPanels.
                if r4RequestedDisplay == nil, host.isRunning, panels.windowDispatchEligible,
                   let screen = SystemScreens.geometry().first(where: { UUID(uuidString: $0.id) == fixtureScope.display }),
                   await panels.confirmWindowDispatch(), panels.windowDispatchEligible,
                   SystemScreens.geometry().contains(where: { $0.id == screen.id }) {
                    await host.setSurfaceHidden(false)
                    panels.request(screen.id)
                    panels.update(screens: SystemScreens.geometry())
                    r4RequestedDisplay = screen.id
                    report["r4OpenRequested"] = true
                    report["r4OpenDisplay"] = screen.id
                    record("R4OverviewOpenRequested", ["display": screen.id, "route": "productionOverviewCommand"])
                }
                feed.changed()
                groupIDs.removeAll(keepingCapacity: true)
                var readiness: [String: Any] = ["snapshotAvailable": feed.snapshot != nil,
                    "accessibilityTrusted": AXIsProcessTrusted(),
                    "r4OpenRequested": r4RequestedDisplay != nil,
                    "windowDispatchEligible": panels.windowDispatchEligible,
                    "missionControlState": panels.missionControlDispatchState,
                    "missionControlEvidence": panels.missionControlDispatchEvidence,
                    "panelVisible": controller.window?.isVisible == true,
                    "previewVisibleDisplays": modules.windowPreviews.visibleDisplays.sorted(),
                    "observedCapability": feed.stageEngine.observedCapability.map { String(describing: $0) } ?? "unavailable"]
                if let sample = feed.snapshot {
                    readiness["revision"] = sample.revision
                    readiness["fresh"] = sample.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime)
                    readiness["catalogComplete"] = sample.native?.catalogComplete ?? false
                    readiness["catalogCompletenessObserved"] = sample.native?.catalogComplete != nil
                    readiness["nativeStageManager"] = sample.native?.stageManagerEnabled.map { $0 ? "on" : "off" } ?? "unknown"
                    readiness["accessibilityRead"] = sample.native.map { String(describing: $0.accessibility) } ?? "unavailable"
                    readiness["spacesRead"] = sample.native.map { String(describing: $0.spaces) } ?? "unavailable"
                    readiness["windowCount"] = sample.windows.count
                    if let issues = sample.native?.catalogIssues,
                       let data = try? JSONEncoder().encode(issues),
                       let json = try? JSONSerialization.jsonObject(with: data) {
                        readiness["catalogIssues"] = json
                    }
                    readiness["roster"] = sample.windows.prefix(32).map { window -> [String: Any] in
                        var row: [String: Any] = ["membership": String(describing: window.membership),
                            "display": window.displayID]
                        if let metadata = window.metadata {
                            row["pid"] = metadata.pid; row["number"] = metadata.number
                            row["ordinaryRole"] = metadata.overviewOrdinaryRole.map { $0 ? "ordinary" : "nonordinary" } ?? "unknown"
                            row["onActiveDesktop"] = metadata.onActiveDesktop ?? false
                            row["isOnscreen"] = metadata.isOnscreen ?? false
                        }
                        return row
                    }
                    readiness["currentScopes"] = sample.scopes.flatMap { scope in
                        scope.records.filter(\.isCurrent).map { record in
                            ["display": scope.displayID, "record": record.id,
                             "ordinaryUUID": record.ordinaryUUID?.uuidString ?? "unavailable"]
                        }
                    }
                    readiness["targets"] = targets.map { target -> [String: Any] in
                        let observation = sample.windows.first {
                            $0.metadata?.pid == target.fixture.pid && $0.metadata?.number == target.window.number &&
                            $0.metadata?.launchMicroseconds == target.fixture.birth
                        }
                        var entry: [String: Any] = ["pid": target.fixture.pid, "number": target.window.number,
                            "included": observation != nil]
                        if let observation {
                            entry["display"] = observation.displayID
                            entry["membership"] = String(describing: observation.membership)
                            entry["onActiveDesktop"] = observation.metadata?.onActiveDesktop ?? false
                            entry["isOnscreen"] = observation.metadata?.isOnscreen ?? false
                        }
                        return entry
                    }
                }
                if let sample = feed.snapshot, sample.native?.stageManagerEnabled == false,
                   sample.native?.catalogComplete == true, sample.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime),
                   let screen = sample.displays.first(where: { UUID(uuidString: $0.id) == fixtureScope.display }),
                   let display = UUID(uuidString: screen.id),
                   let nativeSpace = sample.scopes.first(where: { $0.displayID == screen.id })?.records.first(where: \.isCurrent)?.ordinaryUUID,
                   nativeSpace == fixtureScope.nativeSpace {
                    let groups = feed.groups.groups(in: .init(display: display, nativeSpace: nativeSpace))
                    for target in targets {
                        if let group = groups.first(where: { $0.members.contains(where: { $0.windowHint == target.key }) }) {
                            groupIDs[target.window.number] = group.id
                        }
                    }
                    readiness["permitsStageEngine"] = modules.workRect?.permitsStageEngine(on: screen.id) == true
                    if groupIDs.count == 3, Set(groupIDs.values).count == 3, feed.stageEngine.observedCapability == .spaces,
                       r4RequestedDisplay == screen.id, controller.window?.isVisible == true,
                       modules.windowPreviews.visibleDisplays.contains(screen.id),
                       modules.workRect?.permitsStageEngine(on: screen.id) == true { candidateReady = true }
                }
                readiness["fixtureGroupCount"] = groupIDs.count
                readiness["distinctFixtureGroupCount"] = Set(groupIDs.values).count
                report["lastReadiness"] = readiness
                // A later transient absence must not erase the last real catalog
                // and its concrete rejection reasons from the terminal evidence.
                if feed.snapshot != nil { report["lastObservedReadiness"] = readiness }
                if candidateReady { break }
                try await Task.sleep(for: .milliseconds(100))
                panels.update(screens: SystemScreens.geometry())
            }
            guard groupIDs.count == 3, Set(groupIDs.values).count == 3 else { throw Failure(reason: "fixtureGroupsNotReady") }
            guard candidateReady, let r4Display = r4RequestedDisplay else { throw Failure(reason: "candidateDispatchUnavailable") }
            if productScenario == .physicalGestures {
                guard let cohort, let metrics, !feed.stageEngine.holdsDispatch,
                      let before = await waitForState(targets, visible: Set(targets.map { $0.window.number }), focus: nil,
                                                      seconds: 4, allAtHome: true) else {
                    throw Failure(reason: "gestureOpeningRequiresOriginalThreeAtHomeAndIdle")
                }
                stopMetrics = metrics(host, modules, panels)
                let session = try SignedStageGestureSession(cohort)
                try session.publish("physical-gesture-session.json", status: "READY", fields: [
                    "windows": targets.map { $0.window.number }, "groups": targets.compactMap { groupIDs[$0.window.number]?.uuidString },
                    "home": cohort.grant.request.home, "openingObservations": before, "programmaticR4Inputs": 0])
                record("physicalGestureHostReady", ["windows": targets.map { $0.window.number }]); save()
                try await session.wait(for: .release)
                let released = await modules.prepareStageWindowShutdown()
                let after = await waitForState(targets, visible: Set(targets.map { $0.window.number }), focus: nil,
                                               seconds: 6, allAtHome: true)
                let clean = released && !feed.stageEngine.holdsDispatch && after != nil
                try session.publish("physical-gesture-released.json", status: clean ? "RETURNED" : "UNKNOWN", fields: [
                    "stageReleased": released, "holdsDispatch": feed.stageEngine.holdsDispatch, "observations": after ?? []])
                guard clean else { throw Failure(reason: "physicalGestureOriginalReturnUnconfirmed") }
                // The original Host and panel remain observable while the supervisor
                // independently reads the three windows, WAL and original worker terminal.
                try await session.wait(for: .stop)
                gestureSessionReleased = true
                break scenario
            }
            let burst = [.rapidSelection, .rapidTakeover].contains(productScenario) ? RapidStageSelectionEvidence() : nil
            @MainActor func selectR4(_ index: Int, group: UUID, visible: Set<UInt32>, phase: String,
                                    exactMember: Bool = false, groupButtonOnly: Bool = false, requireSettlement: Bool = false, heldMember: UUID? = nil,
                                    buttonDeadline: Double? = nil, readinessReportKey: String = "afterFullScreenR4Readiness") async throws {
                guard scopedInventory() != nil,
                      productScenario != .rapidTakeover || config.operatorRapid?.permits(config) != false else {
                    throw Failure(reason: "operatorInputOrOriginalDesktopChanged")
                }
                let target = targets[index]
                var ids = Self.r4ButtonIdentifiers(pid: target.fixture.pid, number: target.window.number,
                    verifiedDisplay: r4Display, verifiedHome: target.home, group: group, exactMember: exactMember)
                if groupButtonOnly {
                    ids = ["native-held-group:" + group.uuidString, "stage-group-select:" + group.uuidString]
                }
                if let heldMember {
                    guard geometry, let card = feed.stageEngine.heldGroups.first(where: { $0.id == group }),
                          feed.groups.groups(in: card.scope).contains(where: { $0.id == group && $0.members.contains(where: {
                              $0.id == heldMember && $0.windowHint == target.key
                          }) }) else { throw Failure(reason: "heldMemberBindingLost") }
                    ids = ["held-window:" + heldMember.uuidString]
                }
                controller.window?.contentView?.layoutSubtreeIfNeeded()
                controller.window?.contentView?.displayIfNeeded()
                CATransaction.flush()
                if actualInputs == 0 { savePanel(controller.window, to: output.appendingPathComponent("r4-baseline.png")) }
                let button: (any NSAccessibilityProtocol)?
                if config.r4Controller != nil {
                    if !externalR4ClientConfirmed, let panel = controller.window {
                        // The exported SwiftUI AX tree is served out of process.
                        // Preserve one local diagnostic without delaying real input.
                        let search = Self.button(ids, panel: panel)
                        if let diagnostic = search.diagnostic { report["lastR4ButtonSearch"] = diagnostic }
                    }
                    button = nil
                } else {
                    let search = await waitButton(ids, panel: controller.window, deadline: buttonDeadline)
                    button = search.button
                    if let diagnostic = search.diagnostic { report["lastR4ButtonSearch"] = diagnostic }
                }
                let navigation = NativeSidebarNavigation.shared
                let priorGeneration = navigation.generation
                var pressedAt = ProcessInfo.processInfo.systemUptime
                var route = "inProcessAccessibilityButton"
                var selectedIdentifier: String?
                if let button {
                    if let buttonDeadline, ProcessInfo.processInfo.systemUptime >= buttonDeadline { throw Failure(reason: "returnedButtonDeadlineExpired") }
                    startedWrites = true
                    guard button.accessibilityPerformPress() else { throw Failure(reason: "realR4ButtonRefused") }
                    actualInputs += 1
                } else {
                    if !externalR4ClientConfirmed { savePanel(controller.window, to: output.appendingPathComponent("r4-before-external-input.png")) }
                    guard let helper = config.r4Controller, let panel = controller.window else { throw Failure(reason: "realR4ButtonUnavailable") }
                    let priorWrites = startedWrites
                    startedWrites = true
                    guard cohort?.permitsHelper(helper) != false else { throw Failure(reason: "signedControllerChanged") }
                    let external = await readOrPressR4Externally(ids, panel: panel, helper: helper, configuration: url,
                                                          config: config, targets: targets, output: output, cohort: cohort, buttonDeadline: buttonDeadline)
                    report["lastExternalR4Press"] = external
                    if let buttonDeadline {
                        var proof = report[readinessReportKey] as? [String: Any] ?? [:]
                        proof["externalControl"] = external
                        if let ready = external["controlReadyUptime"] as? Double, let original = proof["physicalReturnUptime"] as? Double {
                            proof["physicalReturnToControlReadyMS"] = (ready - original) * 1000
                            proof["controlReadyBeforeDeadline"] = ready >= original && ready < buttonDeadline
                        }
                        report[readinessReportKey] = proof
                    }
                    if external["issued"] as? Bool == false { startedWrites = priorWrites }
                    if external["issued"] as? Bool == true { actualInputs += 1 }
                    guard external["status"] as? String == "ISSUED", external["issued"] as? Bool == true,
                          external["axError"] as? Int == 0 else { throw Failure(reason: "realExternalR4ButtonNotAccepted") }
                    selectedIdentifier = external["selectedIdentifier"] as? String
                    externalR4ClientConfirmed = true
                    if let inputUptime = external["inputUptime"] as? Double, inputUptime.isFinite,
                       inputUptime >= pressedAt, inputUptime <= ProcessInfo.processInfo.systemUptime { pressedAt = inputUptime }
                    route = "externalAXPress"
                }
                // The external helper may spend time discovering the real AX
                // button before it presses. A system transition during that
                // discovery belongs to the period before the user's input.
                // Bind settlement to the job actually admitted by the button;
                // never renew an epoch after that job itself was revoked.
                guard let acceptedInput = Self.acceptedR4Input(navigation, after: priorGeneration) else {
                    throw Failure(reason: "R4InputAdmissionUnconfirmed")
                }
                let selectionGeneration = acceptedInput.job, inputEpoch = acceptedInput.epoch
                // The action acknowledgement consumes this same physical-readback
                // allowance. Do not start another eight seconds after its receipt.
                let physicalDeadline = pressedAt + 8
                record("R4AccessibilityButton", ["group": group.uuidString, "window": target.window.number,
                    "step": phase, "exactMember": exactMember, "route": route, "selectedIdentifier": selectedIdentifier as Any? ?? NSNull(),
                    "selection": selectionGeneration.uuidString, "newSelection": selectionGeneration != priorGeneration,
                    "inputUptime": pressedAt, "physicalDeadlineUptime": physicalDeadline])
                if let burst {
                    guard navigation.ownershipEpoch == inputEpoch, selectionGeneration != priorGeneration,
                          burst.bindPress(index: index, group: group, token: selectionGeneration,
                                          epoch: inputEpoch, input: pressedAt) else { throw Failure(reason: "rapidSelectionInputUnconfirmed") }
                    // Issue the next normal AX press immediately. Only C waits
                    // for physical proof and transaction settlement.
                    if index < 2 { return }
                }
                let remaining = max(0, physicalDeadline - ProcessInfo.processInfo.systemUptime)
                let readings = await waitForState(targets, visible: visible, focus: target, seconds: remaining,
                    preservingFrames: !measuresCurrentLayout,
                    diagnostic: {
                        report["lastR4SwitchReadback"] = $0
                        // Reuse the existing physical reads. Poll completion is an
                        // observation bound, never a first presented frame or an
                        // extra permission to dispatch.
                        record("R4PhysicalPoll", ["step": phase, "selection": selectionGeneration.uuidString,
                            "observation": $0])
                    })
                guard let readings, ProcessInfo.processInfo.systemUptime < physicalDeadline else {
                    savePanel(controller.window, to: output.appendingPathComponent("r4-readback-failed.png"))
                    throw Failure(reason: "R4SwitchReadbackFailed")
                }
                let latencyMS = (ProcessInfo.processInfo.systemUptime - pressedAt) * 1000
                switchLatenciesMS.append(latencyMS)
                record(measuresCurrentLayout ? "R4VisibilityAndFocusConfirmed" : "R4SwitchConfirmed", ["window": target.window.number, "step": phase, "observations": readings,
                    "selection": selectionGeneration.uuidString,
                    "pressToDoubleReadMS": latencyMS])
                if !measuresCurrentLayout {
                    savePanel(controller.window, to: output.appendingPathComponent("r4-\(actualInputs).png"))
                    feed.changed()
                    try await Task.sleep(for: .milliseconds(120))
                }
                if requireSettlement || measuresCurrentLayout {
                    // A standalone measurement or directory consumer needs the original
                    // job and its retained release work to finish before the next input.
                    // Its deadline still starts at this same physical input.
                    let until = pressedAt + 8
                    while !navigation.finishedActivity(for: selectionGeneration), navigation.ownershipEpoch == inputEpoch,
                          navigation.generation == selectionGeneration, selectionGeneration != priorGeneration,
                          navigation.issue == nil, !Task.isCancelled, ProcessInfo.processInfo.systemUptime < until {
                        try await Task.sleep(for: .milliseconds(20))
                    }
                    let settledAt = ProcessInfo.processInfo.systemUptime
                    let committed = feed.groups.directory.displays.flatMap(\.groups).first { $0.id == group }
                    let selected = committed?.members.first { $0.id == committed?.selectedMember }
                    let settled = !Task.isCancelled && settledAt < until && navigation.ownershipEpoch == inputEpoch &&
                        selectionGeneration != priorGeneration && navigation.finishedActivity(for: selectionGeneration) &&
                        navigation.issue == nil && committed?.verifiedActive == true &&
                        committed?.needsReorganization != true && selected?.windowHint == target.key
                    record(settled ? "R4SelectionSettled" : "R4SelectionUnsettled", [
                        "window": target.window.number, "group": group.uuidString, "step": phase,
                        "selection": selectionGeneration.uuidString, "sameOwnershipEpoch": navigation.ownershipEpoch == inputEpoch,
                        "newSelection": selectionGeneration != priorGeneration, "sameSelection": navigation.generation == selectionGeneration,
                        "navigationIdle": navigation.idleGeneration == selectionGeneration,
                        "activityFinished": navigation.finishedActivity(for: selectionGeneration), "navigationIssue": navigation.issue ?? "none",
                        "verifiedActive": committed?.verifiedActive == true, "selectedMember": selected?.id.uuidString ?? "none",
                        "exactMember": selected?.windowHint == target.key, "pressToSettlementMS": (settledAt - pressedAt) * 1000,
                        "originalDeadlineUptime": until])
                    guard settled else { throw Failure(reason: "R4SelectionNotSettled") }
                    if measuresCurrentLayout {
                        guard let committed,
                              let display = feed.snapshot?.displays.first(where: { $0.id == r4Display }),
                              let expected = targetsForCommittedLayout(targets, group: committed, scope: fixtureScope,
                                                                       display: display, visible: visible),
                              let layout = await waitForState(expected, visible: visible, focus: target,
                                seconds: max(0, until - ProcessInfo.processInfo.systemUptime), requiringStableFrames: true,
                                additionalProof: {
                                    let same = navigation.ownershipEpoch == inputEpoch && navigation.generation == selectionGeneration &&
                                        navigation.finishedActivity(for: selectionGeneration) && navigation.issue == nil &&
                                        feed.groups.directory.displays.flatMap(\.groups).first(where: { $0.id == group }) == committed
                                    return (same, ["sameSelectionAndCommittedGroup": same])
                                }, diagnostic: { observation in
                                    report["lastR4LayoutReadback"] = observation
                                    record("R4PhysicalPoll", ["step": phase, "selection": selectionGeneration.uuidString,
                                        "observation": observation])
                                }),
                              let actual = targetsAtReadback(expected, observations: layout),
                              ProcessInfo.processInfo.systemUptime < until
                        else { throw Failure(reason: "R4CurrentLayoutUnconfirmed") }
                        targets = actual
                        let usableMS = (ProcessInfo.processInfo.systemUptime - pressedAt) * 1000
                        groupUsableLatenciesMS.append(usableMS)
                        record("R4SwitchConfirmed", ["window": target.window.number, "step": phase, "observations": layout,
                            "selection": selectionGeneration.uuidString, "pressToDoubleReadMS": usableMS,
                            "requiresCommittedLayoutAndTwoStablePhysicalReads": true, "timing": "observationUpperBound"])
                        record("R4GroupUsable", ["window": target.window.number, "group": group.uuidString, "step": phase,
                            "selection": selectionGeneration.uuidString, "observations": layout,
                            "pressToGroupUsableMS": usableMS, "requiresCommittedLayoutAndTwoStablePhysicalReads": true,
                            "timing": "observationUpperBound"])
                        // Capture and request any presentation refresh only after
                        // the measured proof; no fixture delay belongs in usableMS.
                        savePanel(controller.window, to: output.appendingPathComponent("r4-\(actualInputs).png"))
                        feed.changed()
                    }
                }
                if let companion {
                    try companion.observeR4(phase)
                    if actualInputs == 1, companion.requiresNativeTaskResponse {
                        guard let helper = config.r4Controller, let panel = controller.window else {
                            throw Failure(reason: "companionVisibleControllerRequired")
                        }
                        // The shared domain displays one module at a time. Keep
                        // the live R4 session while exposing the real task control,
                        // then restore its cards before the next R4 input.
                        let domainSelection = controller.domainSelection
                        let favorites = Set(DualSurfacePolicy.favorites(host.registry.preferences).map(\.id))
                        domainSelection.selectManually(BuiltinCatalog.tasks, favoriteIDs: favorites)
                        domainSelection.collapseOverflow()
                        panels.update(screens: SystemScreens.geometry())
                        record("companionDomainSelected", ["module": BuiltinCatalog.tasks,
                            "heldGroups": feed.stageEngine.heldGroups.count])
                        defer {
                            domainSelection.selectManually(BuiltinCatalog.desktop, favoriteIDs: favorites)
                            domainSelection.collapseOverflow()
                            panels.update(screens: SystemScreens.geometry())
                            record("R4DomainRestored", ["module": BuiltinCatalog.desktop,
                                "heldGroups": feed.stageEngine.heldGroups.count])
                        }
                        try await companion.exerciseTask(heldGroups: feed.stageEngine.heldGroups.count) { identifier in
                            await readOrPressR4Externally([identifier], panel: panel, helper: helper,
                                configuration: url, config: config, targets: targets, output: output, cohort: nil)
                        }
                    }
                    report["companionModules"] = companion.report
                }
            }
            if productScenario == .nativeSplitHost {
                let first = targets[0]
                guard let group = groupIDs[first.window.number], config.r4Controller != nil,
                      let panel = controller.window, let helper = config.systemHelper,
                      cohort?.permitsHelper(helper) != false else { throw Failure(reason: "originalSplitHostControlsUnavailable") }
                try await selectR4(0, group: group, visible: [first.window.number], phase: "beforeNativeSplitView", requireSettlement: true)
                report["foreignWindowReadback"] = true
                let companions = feed.stageEngine.heldGroups
                guard companions.count == 2, let anchor = companions.first,
                      companions.allSatisfy({ $0.owner == anchor.owner && $0.scope == anchor.scope }),
                      originalOrdinaryHome(scopedInventory(), scope: anchor.scope, home: first.home)
                else { throw Failure(reason: "originalSplitHostScopeUnavailable") }
                let split = await exerciseSplitView(targets, nonce: config.nonce, helper: helper, output: output,
                    feed: feed, panels: panels, panel: panel, host: host, display: r4Display, scope: anchor.scope,
                    cohort: cohort, requireHeldCompanions: true)
                report["fullScreenSplitView"] = split["status"]
                record("fullScreenSplitView", split)
                guard split["status"] as? String == "PASS" else {
                    throw Failure(reason: split["reason"] as? String ?? "nativeSplitPairOrOriginalReturnUnconfirmed")
                }
                splitHostReturned = true
                report["status"] = "NATIVE_SPLIT_PENDING_RETURN"
                report["reason"] = "nativeSplitAwaitingHostShutdown"
                break scenario
            }
            if let edge = pressureEdge {
                guard let cohort, let first = groupIDs[targets[0].window.number] else { throw Failure(reason:"pressureOriginalCohortRequired") }
                #if NEARPANE_LEGACY_FILES && canImport(NearpaneTray)
                let checkpoint = SignedSidebarGeometry(cohort)
                let dir = cohort.grant.request.root.appendingPathComponent("file-board-inputs", isDirectory:true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories:false, attributes:[.posixPermissions:0o700])
                let originals = try (0..<4).map { index in
                    let file = dir.appendingPathComponent("fixture-\(index).txt")
                    try Data((cohort.grant.request.nonce.uuidString + "/\(index)").utf8).write(to:file,options:.withoutOverwriting)
                    return file
                }
                await modules.fileTray.importFiles(originals)
                try await selectR4(0, group:first, visible:[targets[0].window.number], phase:"pressure/liveFileBoard",requireSettlement:true)
                guard let owner = feed.stageEngine.heldGroups.first?.owner else { throw Failure(reason:"pressureOriginalWorkerMissing") }
                let binding: [String: Any] = ["originalGeneration":owner.generation.uuidString,"edge":edge.rawValue]
                try await checkpoint.checkpoint("pressure-files",fields:binding,seconds:65)
                guard await modules.prepareStageWindowShutdown(), !feed.stageEngine.holdsDispatch,
                      let returned = await waitForState(targets,visible:Set(targets.map { $0.window.number }),focus:nil,seconds:6,allAtHome:true)
                else { throw Failure(reason:"pressureOriginalWindowsStillHeld") }
                try await checkpoint.checkpoint("pressure-returned",fields:binding.merging(["observations":returned]) { a,_ in a },seconds:50)
                for (index,count) in [0,3,8,0].enumerated() {
                    let docs = try feed.stageEngine.observePressureDocuments(count:count)
                    let until = ContinuousClock.now.advanced(by:.seconds(8))
                    var mapping: [[String:Any]]?
                    repeat {
                        if let live = await feed.readNow(), let display = live.displays.first(where: { UUID(uuidString: $0.id) == fixtureScope.display }),
                           UUID(uuidString:display.id) == cohort.grant.request.scope.display {
                            let projected = feed.visibleGroups(in:live,on:display)
                            if Set(projected.keys) == docs, projected.values.allSatisfy({ $0.members.count == 1 }),
                               Set(projected.values.map(\.id)).count == count {
                                mapping = projected.map { key, group in ["pid":key.pid,"birth":key.birth,"number":key.number,"group":group.id.uuidString] }
                                break
                            }
                        }
                        try await Task.sleep(for:.milliseconds(100))
                    } while !Task.isCancelled && ContinuousClock.now < until
                    guard let mapping else { throw Failure(reason:"pressurePhysicalGroupDirectoryChanged") }
                    try await checkpoint.checkpoint("pressure-stage-\(index)",fields:binding.merging(["groups":mapping,"count":count]){ a,_ in a },seconds:60)
                }
                guard try feed.stageEngine.observePressureDocuments(count:3).count == 3,
                      await waitForState(targets,visible:Set(targets.map { $0.window.number }),focus:nil,seconds:6,allAtHome:true) != nil
                else { throw Failure(reason:"pressureFixtureReturnIncomplete") }
                pressureReturned = true
                break scenario
                #else
                throw Failure(reason:"signedFileTrayUnavailable")
                #endif
            }
            if geometry {
                guard let cohort, let firstGroup = groupIDs[targets[0].window.number],
                      let other = groupIDs[targets[1].window.number], let third = groupIDs[targets[2].window.number] else {
                    throw Failure(reason: "geometryOriginalGroupsMissing")
                }
                let observer = SignedSidebarGeometry(cohort)
                let target = targets[0], partner = targets[2]
                func measure(_ label: String, group: UUID, chosen: Target, index: Int, visible: Set<UInt32>) async throws {
                    guard let owner = feed.stageEngine.heldGroups.first?.owner,
                          let member = feed.groups.groups(in: cohort.grant.request.scope).first(where: { $0.id == group })?
                              .members.first(where: { $0.windowHint == chosen.key }) else { throw Failure(reason: "geometryMemberUnavailable") }
                    func sample(_ step: String) async throws {
                        guard feed.stageEngine.heldGroups.allSatisfy({ $0.owner == owner }), !feed.stageEngine.heldGroups.isEmpty else {
                            throw Failure(reason: "geometryOwnerChanged")
                        }
                        try await observer.read(label: label, step: step, group: group, selected: member.id, generation: owner.generation)
                    }
                    try await sample("visible")
                    try await selectR4(1, group: other, visible: [targets[1].window.number], phase: label + "/hide", requireSettlement: true)
                    try await sample("held")
                    try await selectR4(index, group: group, visible: visible, phase: label + "/memberTile", requireSettlement: true, heldMember: member.id)
                    try await sample("restored1")
                    try await sample("restored2")
                }
                try await selectR4(0, group: firstGroup, visible: [target.window.number], phase: "geometry/start", requireSettlement: true)
                try await measure("singleton", group: firstGroup, chosen: target, index: 0, visible: [target.window.number])
                guard let held = feed.stageEngine.heldGroups.first(where: { $0.id == third }) else { throw Failure(reason: "geometryPartnerNotHeld") }
                try await IndependentStageGroupEditing.enqueue(.joinCurrent, held: held, in: feed, current: admitted).value()
                guard let pair = feed.groups.groups(in: cohort.grant.request.scope).first(where: {
                    Set($0.members.map(\.windowHint)) == [target.key, partner.key]
                }), await waitForState(targets, visible: [target.window.number, partner.window.number], focus: target, seconds: 8) != nil else {
                    throw Failure(reason: "geometryOriginalPairNotJoined")
                }
                try await measure(productScenario == .sidebarPairGeometry ? "pair" : "overlap", group: pair.id, chosen: partner,
                                  index: 2, visible: [target.window.number, partner.window.number])
                geometryReturned = true
                break scenario
            }
            let cycles = min(50, max(1, config.iterations))
            if config.purpose == "hostCrash" {
                guard let firstGroup = groupIDs[targets[0].window.number] else { throw Failure(reason: "crashTargetGroupMissing") }
                try await selectR4(0, group: firstGroup, visible: [targets[0].window.number], phase: "beforeHostCrash")
                guard let readings = await waitForState(targets, visible: [targets[0].window.number], focus: targets[0], seconds: 3),
                      let image = try? NearpaneCore.OrdinaryProcessImage.read(getpid()) else {
                    throw Failure(reason: "crashCheckpointNotConfirmed")
                }
                let checkpoint: [String: Any] = ["schema": 1, "nonce": config.nonce.uuidString.lowercased(),
                    "hostPID": getpid(), "hostBirth": image.launch, "actualR4Inputs": actualInputs,
                    "visibleWindow": targets[0].window.number, "observations": readings,
                    "companionModules": report["companionModules"] ?? NSNull(),
                    "qualificationGranted": false]
                let data = try JSONSerialization.data(withJSONObject: checkpoint, options: [.prettyPrinted, .sortedKeys])
                try data.write(to: output.appendingPathComponent("host-crash-ready.json"), options: .atomic)
                // Only the harness's exact child Process is eligible for SIGKILL.
                // If it does not act, take the normal release path after this bound.
                try await Task.sleep(for: .seconds(40))
                throw Failure(reason: "hostCrashInputNotReceived")
            }
            if config.purpose == "hostRestart" || config.purpose == "restartLifecycle" {
                guard let group = groupIDs[targets[1].window.number],
                      let image = try? NearpaneCore.OrdinaryProcessImage.read(getpid()) else {
                    throw Failure(reason: "restartTargetIdentityUnavailable")
                }
                // The runner retains the crashed Host's original profile and ledger.
                // Only the normal startup path may reconcile that old owner. This
                // selection uses the same real R4 input and physical proof as above.
                try await selectR4(1, group: group, visible: [targets[1].window.number], phase: "afterSameProfileRestart")
                report["status"] = "HOST_RESTART_R4_PASS"
                report["reason"] = "sameProfileRestartDispatchedRealR4AndReadBack"
                report["foreignWindowReadback"] = true
                report["hostPID"] = getpid(); report["hostBirth"] = image.launch
                report["profile"] = URL(fileURLWithPath: config.profile).resolvingSymlinksInPath().path
                report["sameProfileSelection"] = ["status": "PASS", "hostPID": getpid(), "hostBirth": image.launch,
                    "inputs": actualInputs, "target": targets[1].window.number, "group": group.uuidString]
                if config.purpose == "hostRestart" { productPassed = true; break scenario }
            }
            if config.purpose == "lifecycle" || config.purpose == "restartLifecycle" {
                // The full runner continues here in the same restarted process
                // after the original worker returned all three windows.
                let originals = targets
                guard originals[0].fixture.pid == originals[1].fixture.pid,
                      originals[0].fixture.pid != originals[2].fixture.pid,
                      let firstGroup = groupIDs[originals[0].window.number],
                      let siblingGroup = groupIDs[originals[1].window.number],
                      originals.allSatisfy({ $0.home == originals[0].home }),
                      let sample = feed.snapshot,
                      let scope = lifecycleScope(displayID: r4Display, home: originals[0].home, scopes: sample.scopes)
                else { throw Failure(reason: "lifecycleOriginalGroupsUnavailable") }
                // The restarted Host just selected A1. A0 can be absent from
                // the ordinary roster while it is parked in a hidden Space.
                let groups = feed.groups.groups(in: scope)
                guard originals.allSatisfy({ target in
                    guard let expected = groupIDs[target.window.number],
                          let group = groups.first(where: { $0.id == expected }), group.members.count == 1,
                          let member = group.members.first, member.windowHint == target.key,
                          let lifetime = feed.groups.boundWindows(of: target.fixture.pid)[target.key]
                    else { return false }
                    return feed.groups.isBound(member, to: lifetime)
                }) else { throw Failure(reason: "lifecycleOriginalGroupBindingsUnavailable") }
                let gallery = modules.windowPreviews.gallery
                let originalPictures = host.configuration.showsWindowThumbnails
                restorePictures = originalPictures
                try await selectR4(0, group: firstGroup, visible: [originals[0].window.number], phase: "lifecycleBeforeCreate")
                report["foreignWindowReadback"] = true
                // Use the same image preference and clear operation as Settings.
                // The ordinary directory and real R4 buttons remain enabled.
                await host.setWindowThumbnails(false)
                gallery.clear()
                let drainDeadline = ContinuousClock.now.advanced(by: .seconds(3))
                while (gallery.activeStreamCount != 0 || gallery.capturesInFlight != 0 ||
                       gallery.activeCaptureLoops != 0 || gallery.cacheCount != 0), ContinuousClock.now < drainDeadline {
                    try await Task.sleep(for: .milliseconds(60))
                }
                let coldEmpty = gallery.activeStreamCount == 0 && gallery.capturesInFlight == 0 &&
                    gallery.activeCaptureLoops == 0 && gallery.cacheCount == 0
                let coldRequests = gallery.captureRequests, coldDelivered = gallery.deliveredFrameCount
                record("lifecycleColdCaptureBaseline", ["empty": coldEmpty, "captureRequests": coldRequests,
                    "deliveredFrames": coldDelivered, "activeStreams": gallery.activeStreamCount,
                    "capturesInFlight": gallery.capturesInFlight, "captureLoops": gallery.activeCaptureLoops,
                    "cacheEntries": gallery.cacheCount, "picturePreference": host.configuration.showsWindowThumbnails])
                if !coldEmpty {
                    report["coldHiddenPreview"] = "UNKNOWN"
                }
                let idleUntil = ContinuousClock.now.advanced(by: .seconds(3))
                while NativeSidebarNavigation.shared.idleGeneration == nil, ContinuousClock.now < idleUntil {
                    try await Task.sleep(for: .milliseconds(80))
                }
                guard NativeSidebarNavigation.shared.idleGeneration != nil,
                      let before = ownerState(originals[0], nonce: config.nonce),
                      let priorSequence = before["commandSequence"] as? Int,
                      (before["windows"] as? [[String: Any]])?.count == 2,
                      before["lastCreatedIndex"] as? Int == -1 else { throw Failure(reason: "lifecycleCreationPreconditionUnavailable") }
                try cohort?.grant.armArrival(after: priorSequence)
                lifecycleCreationUnresolved = true
                let createAcknowledged = await ownerCommand(originals[0], action: "create", nonce: config.nonce)
                guard let created = await waitForCreatedWindow(originals[0], nonce: config.nonce, after: priorSequence,
                                                               excluding: Set(originals.map { $0.window.number })) else {
                    report["newWindowLifecycle"] = "FAIL"
                    record("lifecycleCreateUnconfirmed", ["commandAcknowledged": createAcknowledged])
                    throw Failure(reason: "lifecycleCreatedWindowIdentityUnconfirmed")
                }
                lifecycleCreationUnresolved = false; lifecycleCreated = created; targets.append(created)
                if let cohort {
                    guard createAcknowledged else { throw Failure(reason: "signedArrivalCommandNotAcknowledged") }
                    let rect = created.frame
                    try await cohort.registerArrival(created.key, frame: .init(x: rect.minX, y: rect.minY,
                        width: rect.width, height: rect.height), sequence: priorSequence + 1)
                }
                // Observe automatic scheduling before sending any subsequent R4
                // input. A later explicit card press cannot erase this failure.
                var automatic = await waitForState(targets, visible: [created.window.number], focus: created, seconds: 8,
                    preservingFrames: !measuresCurrentLayout, diagnostic: { report["lastLifecycleArrivalReadback"] = $0 })
                report["lifecycleAutomaticArrival"] = "FAIL"
                record("lifecycleArrivalVisibilityAndFocus", ["window": created.window.number, "commandAcknowledged": createAcknowledged,
                    "confirmed": automatic != nil, "observations": automatic ?? [], "laterR4InputsIssued": false])
                guard createAcknowledged, automatic != nil else {
                    report["newWindowLifecycle"] = "FAIL"
                    throw Failure(reason: "automaticArrivalNotConfirmedBeforeNextInput")
                }
                let createdGroupDeadline = ProcessInfo.processInfo.systemUptime + 3
                var createdGroup: UUID?
                while createdGroup == nil, ProcessInfo.processInfo.systemUptime < createdGroupDeadline {
                    feed.changed()
                    createdGroup = feed.groups.groups(in: scope).first {
                        $0.members.count == 1 && $0.members.first?.windowHint == created.key &&
                        $0.verifiedActive == true && $0.selectedMember == $0.members.first?.id &&
                        $0.needsAutomaticLayout != true && $0.needsReorganization != true &&
                        feed.groups.activeGroup(in: scope) == $0.id
                    }?.id
                    if createdGroup == nil { try await Task.sleep(for: .milliseconds(60)) }
                }
                guard let createdGroup else {
                    report["coldHiddenPreview"] = "UNKNOWN"
                    throw Failure(reason: "coldCreatedGroupUnavailable")
                }
                if measuresCurrentLayout {
                    guard let committed = feed.groups.groups(in: scope).first(where: { $0.id == createdGroup }),
                          let display = feed.snapshot?.displays.first(where: { $0.id == r4Display }),
                          let expected = targetsForCommittedLayout(targets, group: committed, scope: scope,
                                                                   display: display, visible: [created.window.number]),
                          let layout = await waitForState(expected, visible: [created.window.number], focus: created,
                            seconds: max(0, createdGroupDeadline - ProcessInfo.processInfo.systemUptime), requiringStableFrames: true,
                            additionalProof: {
                                let same = feed.groups.activeGroup(in: scope) == createdGroup &&
                                    feed.groups.groups(in: scope).first(where: { $0.id == createdGroup }) == committed
                                return (same, ["sameCommittedGroup": same])
                            }, diagnostic: { report["lastLifecycleArrivalReadback"] = $0 }),
                          let actual = targetsAtReadback(expected, observations: layout),
                          ProcessInfo.processInfo.systemUptime < createdGroupDeadline
                    else { throw Failure(reason: "lifecycleArrivalLayoutUnconfirmed") }
                    targets = actual
                    automatic = layout
                }
                report["lifecycleAutomaticArrival"] = "PASS"
                record("lifecycleAutomaticArrival", ["window": created.window.number, "commandAcknowledged": createAcknowledged,
                    "status": "PASS", "observations": automatic ?? [], "laterR4InputsIssued": false,
                    "requiresCommittedLayoutAndTwoStablePhysicalReads": measuresCurrentLayout])
                record("lifecycleArrivalBoundBeforeNextInput", ["pid": created.fixture.pid, "birth": created.fixture.birth,
                    "window": created.window.number, "group": createdGroup.uuidString, "actualR4Inputs": actualInputs])
                // This timestamp precedes the actual input, including external
                // discovery. It is a conservative lower bound for pending age.
                let coldSelectionStart = ProcessInfo.processInfo.systemUptime
                try await selectR4(0, group: firstGroup, visible: [originals[0].window.number], phase: "lifecycleColdDeparture")
                let coldBefore = events.last { $0["phase"] as? String == "R4SwitchConfirmed" &&
                    $0["step"] as? String == "lifecycleColdDeparture" }?["observations"] as? [[String: Any]] ?? []
                let coldSpace = hiddenSpace(in: coldBefore, for: created)
                let requestsAtHidden = gallery.captureRequests, deliveredAtHidden = gallery.deliveredFrameCount
                let entriesAtHidden = gallery.cacheCount
                let noEarlierCapture = coldEmpty && !host.configuration.showsWindowThumbnails && requestsAtHidden == coldRequests &&
                    deliveredAtHidden == coldDelivered && gallery.activeStreamCount == 0 &&
                    gallery.capturesInFlight == 0 && gallery.activeCaptureLoops == 0 && gallery.cacheCount == 0
                let enabledAt = ProcessInfo.processInfo.systemUptime
                let timely = enabledAt >= coldSelectionStart && enabledAt - coldSelectionStart < 5
                await host.setWindowThumbnails(true)
                let coldImage = noEarlierCapture && timely && coldSpace != nil ?
                    await waitForColdHeldPicture(created, in: feed, scope: scope, gallery: gallery, seconds: 6) : nil
                let coldAfter = coldImage != nil ? await waitForState(targets, visible: [originals[0].window.number],
                    focus: originals[0], seconds: 2) : nil
                let stayedHidden = coldAfter.flatMap { hiddenSpace(in: $0, for: created) } == coldSpace && coldSpace != nil
                var imageSaved = false
                if let image = coldImage?.image,
                   let bytes = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                    do {
                        try bytes.write(to: output.appendingPathComponent("r4-lifecycle-cold-held.png"), options: .atomic)
                        imageSaved = true
                    } catch { }
                }
                let capturedAfterHiding = gallery.captureRequests > coldRequests && gallery.deliveredFrameCount > coldDelivered
                report["coldHiddenPreview"] = !noEarlierCapture || !timely || coldSpace == nil ? "UNKNOWN" :
                    (coldImage != nil && stayedHidden && capturedAfterHiding && imageSaved ? "PASS" : "FAIL")
                let coldReason = !coldEmpty ? "coldCaptureStopUnconfirmed" : !noEarlierCapture ? "captureOccurredBeforeHiding" : !timely ? "coldCaptureEnableDeadlineExceeded" :
                    coldSpace == nil ? "coldHiddenMembershipUnconfirmed" : coldImage == nil ? "firstHeldFrameUnavailable" :
                    !stayedHidden ? "sameHiddenMembershipNotConfirmed" : !capturedAfterHiding ? "captureDeliveryUnconfirmed" :
                    !imageSaved ? "captureEvidenceWriteFailed" : "realFirstHeldFrameWhileHidden"
                record("lifecycleColdHiddenPreview", ["status": report["coldHiddenPreview"] ?? "UNKNOWN",
                    "reason": coldReason,
                    "window": created.window.number, "pid": created.fixture.pid, "birth": created.fixture.birth,
                    "group": createdGroup.uuidString, "selectionStarted": coldSelectionStart, "picturesEnabledAt": enabledAt,
                    "timelyWithinOriginalFiveSeconds": timely, "noEarlierCapture": noEarlierCapture,
                    "captureRequestsBefore": coldRequests, "captureRequestsAfter": gallery.captureRequests,
                    "captureRequestsAtHiddenBeforeEnable": requestsAtHidden, "cacheEntriesAtHiddenBeforeEnable": entriesAtHidden,
                    "deliveredFramesBefore": coldDelivered, "deliveredFramesAfter": gallery.deliveredFrameCount,
                    "deliveredFramesAtHiddenBeforeEnable": deliveredAtHidden,
                    "hiddenSpace": coldSpace ?? 0, "beforeObservations": coldBefore, "afterObservations": coldAfter ?? [],
                    "sameHiddenSpaceAfterFirstFrame": stayedHidden, "heldImageWidth": coldImage?.image.width ?? 0,
                    "heldImageHeight": coldImage?.image.height ?? 0, "departure": coldImage?.departure.uuidString ?? "unavailable",
                    "member": coldImage?.member.uuidString ?? "unavailable", "imageSaved": imageSaved,
                    "imageFile": imageSaved ? "r4-lifecycle-cold-held.png" : "unavailable",
                    "restoredCreatedWindowToObtainThisImage": false, "evidenceFrozenBeforeLaterRestore": true])
                savePanel(controller.window, to: output.appendingPathComponent("r4-lifecycle-cold-sidebar.png"))
                // Subsequent ordinary lifecycle checks cannot change the frozen
                // cold result. Restore A2 only through its real R4 card now.
                var cardSwitch = false
                do {
                    try await selectR4(3, group: createdGroup, visible: [created.window.number], phase: "lifecycleSelectNewCard")
                    cardSwitch = true
                } catch { record("lifecycleNewCardFailure", ["reason": (error as? Failure)?.reason ?? String(describing: error)]) }
                let picture = cardSwitch ? await waitForLifecyclePicture(created, in: feed, scope: scope, gallery: gallery, seconds: 8) : nil
                if let picture {
                    savePanel(controller.window, to: output.appendingPathComponent("r4-lifecycle-created.png"))
                    record("lifecycleNewThumbnail", ["window": created.window.number, "group": picture.group.uuidString,
                        "frameSequence": picture.sequence, "width": picture.width, "height": picture.height])
                }
                report["lifecycleNewCardSwitch"] = cardSwitch ? "PASS" : "FAIL"
                report["newWindowLifecycle"] = createAcknowledged && automatic != nil && picture != nil && cardSwitch ? "PASS" : "FAIL"
                // Close an inactive real window so the original A0 focus remains
                // independently testable through retirement and app termination.
                try await selectR4(0, group: firstGroup, visible: [originals[0].window.number], phase: "lifecycleBeforeClose")
                let closeAcknowledged = await ownerCommand(created, action: "close", nonce: config.nonce)
                let closed = await waitForLifecycleAbsence(created, processExit: false, seconds: 6)
                record("lifecycleWindowClosed", ["window": created.window.number, "commandAcknowledged": closeAcknowledged,
                    "observations": closed ?? []])
                guard closed != nil else {
                    report["windowCloseLifecycle"] = "FAIL"
                    throw Failure(reason: "lifecycleClosedWindowAbsenceUnconfirmed")
                }
                targets.removeAll { $0.key == created.key }; lifecycleCreated = nil
                let retired = await waitForLifecycleRetirement(created, picture: picture?.target, in: feed, scope: scope,
                                                               gallery: gallery, seconds: 6)
                let retained = await waitForState(targets, visible: [originals[0].window.number], focus: originals[0], seconds: 6)
                report["windowCloseLifecycle"] = closeAcknowledged && retired != nil && retained != nil && picture != nil ? "PASS" : "FAIL"
                record("lifecycleWindowRetired", ["window": created.window.number, "retirement": retired ?? [],
                    "originalThreePreserved": retained ?? [], "thumbnailWasObserved": picture != nil])
                savePanel(controller.window, to: output.appendingPathComponent("r4-lifecycle-closed.png"))
                // B is quit last, after every earlier phase depending on its real
                // original window. Only its own fixture command closes this app.
                guard closeAcknowledged, retired != nil, retained != nil else { throw Failure(reason: "lifecycleOriginalThreeAfterCloseUnconfirmed") }
                guard let exitGroup = feed.groups.groups(in: scope).first(where: {
                    $0.members.count == 1 && $0.members.first?.windowHint == originals[2].key
                })?.id else { throw Failure(reason: "lifecycleExitGroupUnavailable") }
                try await selectR4(2, group: exitGroup, visible: [originals[2].window.number], phase: "lifecycleRefreshBPicture")
                let exitPicture = await waitForLifecyclePicture(originals[2], in: feed, scope: scope, gallery: gallery, seconds: 4)
                try await selectR4(0, group: firstGroup, visible: [originals[0].window.number], phase: "lifecycleBeforeQuit")
                let quitAcknowledged = await ownerCommand(originals[2], action: "quit", nonce: config.nonce)
                let exited = await waitForLifecycleAbsence(originals[2], processExit: true, seconds: 6)
                record("lifecycleApplicationExited", ["pid": originals[2].fixture.pid, "birth": originals[2].fixture.birth,
                    "commandAcknowledged": quitAcknowledged, "observations": exited ?? []])
                guard exited != nil else {
                    report["applicationExitLifecycle"] = "FAIL"
                    throw Failure(reason: "lifecycleExitedOwnerGenerationUnconfirmed")
                }
                targets.removeAll { $0.fixture.pid == originals[2].fixture.pid && $0.fixture.birth == originals[2].fixture.birth }
                let exitRetired = await waitForLifecycleRetirement(originals[2], picture: exitPicture?.target, in: feed,
                    scope: scope, gallery: gallery, seconds: 6)
                var survivors = false
                if exitRetired != nil {
                    do {
                        try await selectR4(1, group: siblingGroup, visible: [originals[1].window.number], phase: "lifecycleSurvivingA1")
                        try await selectR4(0, group: firstGroup, visible: [originals[0].window.number], phase: "lifecycleSurvivingA0")
                        survivors = true
                    } catch { record("lifecycleSurvivingCardFailure", ["reason": (error as? Failure)?.reason ?? String(describing: error)]) }
                }
                report["applicationExitLifecycle"] = quitAcknowledged && exitRetired != nil && exitPicture != nil && survivors ? "PASS" : "FAIL"
                record("lifecycleExitedGroupRetired", ["retirement": exitRetired ?? [], "survivingR4Switches": survivors,
                    "thumbnailWasObserved": exitPicture != nil])
                savePanel(controller.window, to: output.appendingPathComponent("r4-lifecycle-exited.png"))
                productPassed = ["newWindowLifecycle", "windowCloseLifecycle", "applicationExitLifecycle", "coldHiddenPreview"].allSatisfy { report[$0] as? String == "PASS" }
                report["status"] = productPassed ? "PRODUCT_LIFECYCLE_PASS" : "FAIL"
                report["reason"] = productPassed ? "realCreationClosureExitAndR4SurvivorsConfirmed" : "lifecycleEvidenceIncomplete"
                report["foreignWindowReadback"] = true
                break scenario
            }
            if let burst {
                let navigation = NativeSidebarNavigation.shared
                let epoch = navigation.ownershipEpoch
                guard navigation.idleGeneration != nil, RapidStageSelectionEvidence.active == nil,
                      let display = UUID(uuidString: r4Display),
                      let nativeSpace = feed.snapshot?.scopes.first(where: { $0.displayID == r4Display })?
                        .records.first(where: \.isCurrent)?.ordinaryUUID else { throw Failure(reason: "rapidSelectionBaselineUnavailable") }
                let scope = StageGroupScope(display: display, nativeSpace: nativeSpace)
                func binding(_ target: Target) -> (group: UUID, member: UUID)? {
                    guard let expected = groupIDs[target.window.number],
                          let group = feed.groups.groups(in: scope).first(where: { $0.id == expected }),
                          group.members.count == 1, group.members[0].windowHint == target.key,
                          group.needsReorganization != true else { return nil }
                    return (expected, group.members[0].id)
                }
                let originals = targets.compactMap(binding)
                guard originals.count == targets.count else { throw Failure(reason: "rapidSelectionOriginalBindingsUnavailable") }
                func unchanged(_ index: Int) -> Bool {
                    guard let current = binding(targets[index]) else { return false }
                    return current == originals[index]
                }
                RapidStageSelectionEvidence.active = burst
                defer {
                    RapidStageSelectionEvidence.active = nil
                    report["rapidSelection"] = ["epoch": epoch.uuidString, "complete": burst.complete,
                        "issue": burst.issue as Any? ?? NSNull(), "choices": burst.choices.map(\.receipt),
                        "originalBindings": targets.indices.map { index in
                            ["group": originals[index].group.uuidString, "member": originals[index].member.uuidString,
                             "pid": targets[index].fixture.pid, "birth": targets[index].fixture.birth,
                             "window": targets[index].window.number] as [String: Any]
                        }] as [String: Any]
                }
                for (index, target) in targets.enumerated() {
                    guard navigation.ownershipEpoch == epoch, unchanged(index) else {
                        throw Failure(reason: "rapidSelectionOwnershipOrGroupChanged")
                    }
                    try await selectR4(index, group: originals[index].group, visible: [target.window.number],
                                       phase: "rapidSelection/\(index)", requireSettlement: index == 2)
                }
                guard let pressed = burst.choices.last?.pressed else { throw Failure(reason: "rapidSelectionFinalInputUnavailable") }
                while burst.choices.contains(where: { $0.activityEnded == nil }), navigation.ownershipEpoch == epoch,
                      !Task.isCancelled, ProcessInfo.processInfo.systemUptime < pressed + 8 {
                    try await Task.sleep(for: .milliseconds(20))
                }
                guard navigation.ownershipEpoch == epoch, !Task.isCancelled, ProcessInfo.processInfo.systemUptime < pressed + 8,
                      navigation.idleGeneration?.uuidString == burst.choices.last?.token,
                      targets.indices.allSatisfy(unchanged), burst.complete else {
                    throw Failure(reason: "rapidSelectionHandoffUnconfirmed")
                }
                // The first double read can precede the completion of retained
                // work. Verify C still owns focus after every old job returned.
                let final = targets[2]
                let remaining = max(0, pressed + 8 - ProcessInfo.processInfo.systemUptime)
                guard let afterHandoff = await waitForState(targets, visible: [final.window.number], focus: final,
                    seconds: remaining, diagnostic: { record("rapidSelectionFinalPhysicalPoll", $0) }),
                    ProcessInfo.processInfo.systemUptime < pressed + 8, navigation.ownershipEpoch == epoch,
                    navigation.idleGeneration?.uuidString == burst.choices.last?.token, navigation.issue == nil,
                    targets.indices.allSatisfy(unchanged), burst.complete else {
                    throw Failure(reason: "rapidSelectionFinalFocusUnconfirmed")
                }
                record("rapidSelectionFinalFocus", ["window": final.window.number, "observations": afterHandoff])
                if productScenario == .rapidTakeover {
                    RapidStageSelectionEvidence.active = nil
                    let held = feed.stageEngine.heldGroups
                    guard held.count == 2, let owner = held.first?.owner, held.allSatisfy({ $0.owner == owner }),
                          owner.backend == .spaces, let panel = controller.window,
                          (0..<2).allSatisfy({ i in held.contains { card in
                              card.scope == scope && card.id == originals[i].group && card.member == originals[i].member &&
                              card.state.window == targets[i].key && card.state.visibility == .stageSpace
                          } }) else { throw Failure(reason: "rapidTakeoverOriginalOwnerUnavailable") }
                    let proof = await exerciseRapidTakeover(final: final, companions: Array(targets.prefix(2)),
                        nonce: config.nonce, panel: panel, panels: panels, owner: owner.generation, operatorInput: config.operatorRapid?.input,
                        allowEntry: { config.operatorRapid?.permits(config, expectedFront: final.fixture.pid) != false })
                    report["rapidTakeover"] = proof
                    guard proof["returnedFromFullscreen"] as? Bool == true, proof["yielded"] as? Bool == true else {
                        throw Failure(reason: "rapidTakeoverYieldOrOriginalContextUnconfirmed")
                    }
                }
                rapidSelectionMeasured = true
                report["foreignWindowReadback"] = true
                report["status"] = "RAPID_SELECTION_PENDING_RETURN"
                report["reason"] = "rapidSelectionAwaitingProductionReturn"
                break scenario
            }
            // The full and final-window lanes use the same original owner command,
            // retirement observation and real R4 restoration.
            @MainActor func exerciseYellow(group: UUID, probe: NaturalYellowSibling? = nil) async throws {
                let first = targets[0]
                let clicked = ProcessInfo.processInfo.systemUptime
                func update(_ fields: [String: Any]) {
                    var proof = report["lastVisibleYellow"] as? [String: Any] ?? [:]
                    proof.merge(fields) { _, new in new }; report["lastVisibleYellow"] = proof; save()
                }
                if probe != nil { update(["yellowRequested": clicked]) }
                let observer = probe.map { reader in
                    Task { await reader.observeTransition(after: clicked, seconds: 5, ownerFocus: true) }
                }
                var originalYellow: FailedFixtureYellow?
                if productScenario == .full, let held = feed.stageEngine.heldGroups.first,
                   feed.stageEngine.heldGroups.allSatisfy({ $0.owner == held.owner && $0.scope == held.scope }),
                   let receiver = fixtureReceiver(first, root: AXUIElementCreateApplication(first.fixture.pid)),
                   let previous = ownerState(first, nonce: config.nonce)?["commandSequence"] as? Int {
                    originalYellow = .init(receiver: receiver, target: first.key, owner: held.owner, scope: held.scope,
                                           input: NativeSelectionPermit.inputCounters(), epoch: NativeSidebarNavigation.shared.ownershipEpoch, command: previous + 1)
                }
                let ack = await ownerCommand(first, action: "minimize", nonce: config.nonce, yellowCleanup: originalYellow)
                var retired: StageWindowEngineHost.HeldGroup?
                if ack {
                    let until = ContinuousClock.now.advanced(by: .seconds(5))
                    while ContinuousClock.now < until {
                        if let held = feed.stageEngine.heldGroups.first(where: { $0.id == group && $0.state.window == first.key }),
                           held.state.visibility == .stageSpace, let hidden = held.state.hiddenSpaceID, hidden != first.home,
                           NPReadWindowSpacesIncludingHidden(first.window.number) as? [UInt64] == [hidden], cg(first.window.number)?.visible == false {
                            retired = held; break
                        }
                        feed.changed(); try await Task.sleep(for: .milliseconds(80))
                    }
                }
                if let observer { update(["yellowAcknowledged": ack, "samples": await observer.value.rows]) }
                guard let retired else {
                    if ack { failedFixtureYellow = originalYellow }
                    report["yellowButtonRouting"] = ack ? "FAIL" : "BLOCKED"
                    throw Failure(reason: "yellowRetirementOrRestoreUnconfirmed")
                }
                if let probe {
                    let hidden = feed.stageEngine.heldGroups
                    guard hidden.count == 3, hidden.allSatisfy({ $0.owner == retired.owner && $0.scope == retired.scope && $0.count == 1 }),
                          let readings = await waitForState(targets, visible: [], focus: nil, seconds: 2),
                          let ids = readings.last?["windows"] as? [[String: Any]],
                          targets.allSatisfy({ target in
                              guard let held = hidden.first(where: { $0.state.window == target.key && $0.id == groupIDs[target.window.number] }),
                                    held.state.visibility == .stageSpace, let space = held.state.hiddenSpaceID,
                                    let directory = feed.groups.groups(in: held.scope).first(where: { $0.id == held.id }),
                                    directory.members.count == 1, let member = directory.members.first,
                                    member.id == held.member, member.windowHint == target.key, feed.groups.isBound(member, to: held.state.lifetime)
                              else { return false }
                              return ids.contains { $0["number"] as? UInt32 == target.window.number && $0["space"] as? UInt64 == space }
                          }) else { throw Failure(reason: "lastVisibleOriginalHeldLeasesOrDoubleReadMissing") }
                    let last = probe.sample(ownerFocus: true)
                    update(["beforeRestore": last, "heldPhysical": readings])
                    let original = report["lastVisibleYellow"] as? [String: Any]
                    guard let retiredSpace = retired.state.hiddenSpaceID, original?["ownerGeneration"] as? String == retired.owner.generation.uuidString,
                          original?["originalMember"] as? String == retired.member.uuidString,
                          original?["lifetime"] as? String == retired.state.lifetime.uuidString,
                          last["originalReceivers"] as? Bool == true, last["homeCurrent"] as? Bool == true,
                          last["a0AXMin"] as? Bool == false, last["a0HomeListed"] as? Bool == false,
                          last["originalDockTileCount"] as? Int == 0,
                          (last["fixture"] as? [String: Any])?["a0Mini"] as? Bool == false else {
                        throw Failure(reason: "lastVisibleOriginalMemberOrNativeMinimizedReturnUnconfirmed")
                    }
                    update(["hiddenSpace": retiredSpace,
                            "heldGroup": retired.id.uuidString, "heldMember": retired.member.uuidString,
                            "held": hidden.map { ["window": $0.state.window.number, "member": $0.member.uuidString,
                                "lifetime": $0.state.lifetime.uuidString, "group": $0.id.uuidString, "hiddenSpace": $0.state.hiddenSpaceID as Any? ?? NSNull()] as [String: Any] },
                            "restoreRequested": ProcessInfo.processInfo.systemUptime])
                }
                try await selectR4(0, group: group, visible: [first.window.number], phase: "yellowButtonRestore",
                                   groupButtonOnly: probe != nil, requireSettlement: true)
                report["yellowButtonRouting"] = "PASS"
                record("yellowButtonRouting", ["retiredIntoHiddenSpace": true, "restored": true])
            }
            if productScenario == .lastVisibleYellow {
                let first = targets[0], sibling = targets[1]
                guard first.fixture.pid == sibling.fixture.pid, first.fixture.birth == sibling.fixture.birth,
                      let group = groupIDs[first.window.number], let probe = NaturalYellowSibling(pid: first.fixture.pid, birth: first.fixture.birth,
                          first: first.window.number, second: sibling.window.number, index: first.window.index, executable: first.fixture.executable,
                          home: first.home, firstFrame: first.frame, secondFrame: sibling.frame, directory: first.fixture.directory, nonce: config.nonce)
                else { throw Failure(reason: "lastVisibleOriginalAXReceiversUnavailable") }
                siblingCleanupProbe = probe
                try await selectR4(0, group: group, visible: [first.window.number], phase: "lastVisiblePrepare", requireSettlement: true)
                let held = feed.stageEngine.heldGroups
                guard held.count == 2, let owner = held.first?.owner, let scope = held.first?.scope,
                      held.allSatisfy({ $0.owner == owner && $0.scope == scope && $0.count == 1 && $0.state.visibility == .stageSpace }),
                      let pair = await waitForState(targets, visible: [first.window.number], focus: first, seconds: 2),
                      let registered = pair.last?["windows"] as? [[String: Any]],
                      let original = feed.groups.groups(in: scope).first(where: { $0.id == group }),
                      original.members.count == 1, let member = original.members.first, member.windowHint == first.key,
                      let lifetime = feed.groups.boundWindows(of: first.fixture.pid)[first.key]
                else { throw Failure(reason: "lastVisibleOriginalOwnershipUnconfirmed") }
                var enrolled = [[String: Any]]()
                for target in targets {
                    guard let id = groupIDs[target.window.number], let dg = feed.groups.groups(in: scope).first(where: { $0.id == id }),
                          dg.members.count == 1, let m = dg.members.first, m.windowHint == target.key,
                          let life = feed.groups.boundWindows(of: target.fixture.pid)[target.key] else { throw Failure(reason: "originalSingletonBindingMissing") }
                    var item: [String: Any] = ["window": target.window.number, "pid": target.fixture.pid, "birth": target.fixture.birth,
                        "home": target.home, "group": id.uuidString, "member": m.id.uuidString, "lifetime": life.uuidString]
                    if target.key != first.key {
                        guard let peer = held.first(where: { $0.id == id && $0.state.window == target.key && $0.member == m.id &&
                            $0.state.lifetime == life }), let space = peer.state.hiddenSpaceID else { throw Failure(reason: "originalHeldPeerMissing") }
                        item["hiddenSpace"] = space
                    }
                    enrolled.append(item)
                }
                let before = probe.sample(ownerFocus: true)
                report["lastVisibleYellow"] = ["originalGroup": group.uuidString, "originalMember": member.id.uuidString, "lifetime": lifetime.uuidString,
                    "ownerGeneration": owner.generation.uuidString, "beforeYellow": before, "originalPhysical": pair,
                    "enrolled": enrolled, "originalVisibleAlternates": registered.filter { $0["onScreen"] as? Bool == true && $0["number"] as? UInt32 != first.window.number }, "keyboardInputs": 0]
                save()
                guard before["frontOpen"] as? UInt32 == first.window.number, before["frontClose"] as? UInt32 == first.window.number,
                      before["originalDockTileCount"] as? Int == 0, before["a0AXMin"] as? Bool == false,
                      (before["fixture"] as? [String: Any])?["a0Key"] as? Bool == true else { throw Failure(reason: "lastVisibleInitialFocusOrDockUnavailable") }
                try await exerciseYellow(group: group, probe: probe)
                lastVisibleReturned = true
                report["foreignWindowReadback"] = true
                break scenario
            }
            if productScenario == .naturalSibling {
                let first = targets[0], sibling = targets[1]
                guard first.fixture.pid == sibling.fixture.pid, first.fixture.birth == sibling.fixture.birth,
                      first.home == sibling.home, first.frame.intersection(sibling.frame).isEmpty,
                      let initial = groupIDs[first.window.number], let siblingID = groupIDs[sibling.window.number] else {
                    throw Failure(reason: "naturalSiblingInitialPairUnavailable")
                }
                try await selectR4(0, group: initial, visible: [first.window.number], phase: "naturalSiblingPrepare", requireSettlement: true)
                guard let held = feed.stageEngine.heldGroups.first(where: { $0.id == siblingID && $0.state.window == sibling.key }) else {
                    throw Failure(reason: "naturalSiblingHeldPartnerUnavailable")
                }
                let scope = held.scope
                let live: @MainActor () -> Bool = admitted
                try await IndependentStageGroupEditing.enqueue(.joinCurrent, held: held, in: feed, current: live).value()
                let pair = [first, sibling].map(\.window.number)
                guard let combined = feed.groups.groups(in: scope).first(where: { Set($0.members.map(\.windowHint)) == [first.key, sibling.key] }),
                      let originalMember = combined.members.first(where: { $0.windowHint == first.key }),
                      let partnerMember = combined.members.first(where: { $0.windowHint == sibling.key }),
                      let originalOwner = feed.stageEngine.heldGroups.first(where: { $0.state.window == targets[2].key && $0.scope == scope })?.owner,
                      let baseline = await waitForState(targets, visible: Set(pair), focus: first, seconds: 6),
                      let probe = NaturalYellowSibling(pid: first.fixture.pid, birth: first.fixture.birth, first: first.window.number,
                          second: sibling.window.number, index: first.window.index, executable: first.fixture.executable, home: first.home, firstFrame: first.frame, secondFrame: sibling.frame,
                          directory: first.fixture.directory, nonce: config.nonce)
                else { throw Failure(reason: "naturalSiblingOriginalPairUnconfirmed") }
                siblingCleanupProbe = probe
                let before = probe.sample()
                var proof: [String: Any] = ["originalGroup": combined.id.uuidString, "a0": first.window.number, "a1": sibling.window.number,
                    "originalMember": originalMember.id.uuidString, "siblingMember": partnerMember.id.uuidString, "startPhysical": baseline,
                    "nonoverlapping": true, "beforeYellow": before, "priorR4Inputs": actualInputs, "ownerGeneration": originalOwner.generation.uuidString,
                    "fixtureActionsDuringObservation": ["minimize"]]
                func persistProof() { report["naturalSibling"] = proof; save() }
                persistProof()
                guard before["originalDockTileCount"] as? Int == 0, before["frontOpen"] as? UInt32 == first.window.number,
                      before["frontClose"] as? UInt32 == first.window.number, let startOwner = before["fixture"] as? [String: Any],
                      startOwner["a0Key"] as? Bool == true, startOwner["a0Main"] as? Bool == true, startOwner["a1Mini"] as? Bool == false,
                      let startCommand = startOwner["command"] as? Int else { throw Failure(reason: "naturalSiblingInitialFocusOrDockUnavailable") }
                let clicked = ProcessInfo.processInfo.systemUptime
                async let observations = probe.observeTransition(after: clicked, seconds: 7)
                let acknowledged = await ownerCommand(first, action: "minimize", nonce: config.nonce)
                let readings = await observations.rows
                proof["yellowRequested"] = clicked; proof["yellowAcknowledged"] = acknowledged; proof["samples"] = readings; persistProof()
                let publishedBy = ContinuousClock.now.advanced(by: .seconds(4))
                while !feed.stageEngine.heldGroups.contains(where: { $0.state.window == first.key && $0.member == originalMember.id }),
                      ContinuousClock.now < publishedBy {
                    try await Task.sleep(for: .milliseconds(50))
                }
                // The standalone tile and the user's explicit application-icon mode are
                // distinct observations. Only the first can prove a standalone tile disappeared.
                let standalone = readings.contains { $0["originalDockTileCount"] as? Int == 1 && $0["a0AXMin"] as? Bool == true }
                let dockBirth = before["dockBirth"] as? UInt64
                func originalAppTile(_ row: [String: Any]) -> Bool {
                    dockBirth != nil && row["dockBirth"] as? UInt64 == dockBirth &&
                        row["dockApplicationMode"] as? Bool == true && row["originalApplicationDockItems"] as? Int == 1 &&
                        row["originalDockTileCount"] as? Int == 0
                }
                let applicationMode = !readings.isEmpty && originalAppTile(before) && readings.allSatisfy(originalAppTile)
                proof["nativeDockPresentation"] = standalone ? "standaloneWindowTile" :
                    (applicationMode ? "originalApplicationIcon" : "unconfirmed")
                persistProof()
                guard acknowledged, let natural = readings.first(where: {
                          $0["naturalNative"] as? Bool == true && ($0["fixture"] as? [String: Any])?["command"] as? Int == startCommand + 1 }),
                      standalone || applicationMode,
                      readings.suffix(2).count == 2, readings.suffix(2).allSatisfy({ $0["removedFromDock"] as? Bool == true }),
                      let retired = feed.stageEngine.heldGroups.first(where: { $0.state.window == first.key && $0.member == originalMember.id }),
                      retired.count == 1, retired.id != combined.id, retired.scope == scope, retired.owner == originalOwner, retired.state.visibility == .stageSpace,
                      let remaining = feed.groups.groups(in: scope).first(where: { $0.id == combined.id }), remaining.members.count == 1,
                      remaining.members[0].id == partnerMember.id, remaining.members[0].windowHint == sibling.key,
                      let after = await waitForState(targets, visible: [sibling.window.number], focus: sibling, seconds: 4) else {
                    throw Failure(reason: "naturalSiblingNativeHandoffOrRetirementUnconfirmed")
                }
                proof["naturalReadEnd"] = natural["end"]; proof["heldGroup"] = retired.id.uuidString
                proof["heldMember"] = retired.member.uuidString; proof["remainingGroup"] = remaining.id.uuidString
                proof["ownerGeneration"] = retired.owner.generation.uuidString; proof["lifetime"] = retired.state.lifetime.uuidString
                proof["hiddenSpace"] = retired.state.hiddenSpaceID
                proof["remainingMember"] = remaining.members[0].id.uuidString; proof["heldPhysical"] = after
                let bystander = targets[2]
                func bystanderCount() -> (Int, Double)? {
                    let file = URL(fileURLWithPath: bystander.fixture.directory).appendingPathComponent("state.json")
                    guard let data = try? Data(contentsOf: file), let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          row["pid"] as? Int32 == bystander.fixture.pid, row["birth"] as? UInt64 == bystander.fixture.birth,
                          (row["nonce"] as? String).flatMap(UUID.init(uuidString:)) == config.nonce,
                          (try? OrdinaryProcessImage.read(bystander.fixture.pid))?.launch == bystander.fixture.birth,
                          let count = row["probeAppKeyDownCount"] as? Int, let time = row["uptime"] as? Double else { return nil }
                    return (count, time)
                }
                let countBefore = bystanderCount()
                var input = await probe.testSiblingInput(cohort: cohort)
                let countAfter = bystanderCount()
                let bystanderUnaffected = countBefore != nil && countAfter != nil && countBefore?.0 == countAfter?.0 &&
                    (countAfter?.1 ?? 0) > (input["posted"] as? Double ?? .infinity)
                input["bystanderUnaffected"] = bystanderUnaffected
                input["confirmed"] = bystanderUnaffected && input["confirmed"] as? Bool == true
                proof["siblingInput"] = input; persistProof()
                guard input["confirmed"] as? Bool == true else { throw Failure(reason: "naturalSiblingInputDeliveryUnconfirmed") }
                try await selectR4(0, group: retired.id, visible: [first.window.number], phase: "naturalSiblingRestore", groupButtonOnly: true,
                                   requireSettlement: true)
                proof["restoredByHeldGroupPress"] = true; proof["afterRestore"] = probe.sample(); persistProof()
                guard let final = proof["afterRestore"] as? [String: Any], final["originalDockTileCount"] as? Int == 0,
                      standalone || originalAppTile(final),
                      final["a0AXMin"] as? Bool == false, final["frontOpen"] as? UInt32 == first.window.number,
                      final["frontClose"] as? UInt32 == first.window.number else { throw Failure(reason: "naturalSiblingOriginalRestoreUnconfirmed") }
                naturalSiblingReturned = true; report["foreignWindowReadback"] = true
                break scenario
            }
            let cyclePath = productScenario == .mixedSelection ? [0] : [0] + (0..<cycles).flatMap { _ in [1, 2, 0] }
            for (step, index) in cyclePath.enumerated() {
                guard let group = groupIDs[targets[index].window.number] else { throw Failure(reason: "groupIdentityLost") }
                try await selectR4(index, group: group, visible: [targets[index].window.number], phase: "singletonCycle/\(step)",
                                   requireSettlement: step == cyclePath.count - 1)
            }
            report["foreignWindowReadback"] = true
            if productScenario == .switching {
                // The original cycle and final settlement are unchanged. Leave
                // through the common shutdown and double physical return below.
                // This deliberately grants no full R4 or lifecycle qualification.
                switchingMeasured = true
                report["status"] = "MEASUREMENT_PENDING_RETURN"
                report["reason"] = "switchingReadBackAwaitingProductionReturn"
                break scenario
            }

            // Invoke the same production handlers as the held-card context menu.
            // These edits are explicitly recorded as handler inputs; the subsequent
            // group/member selections are actual R4 accessibility button presses.
            guard let heldB = feed.stageEngine.heldGroups.first(where: { $0.id == groupIDs[targets[2].window.number] }) else {
                throw Failure(reason: "crossAppSourceNotHeld")
            }
            let scope = heldB.scope
            let live: @MainActor () -> Bool = admitted
            report["groupMergeSplit"] = "FAIL"
            let join = IndependentStageGroupEditing.enqueue(.joinCurrent, held: heldB, in: feed, current: live)
            try await join.value()
            let combinedKeys: Set<NativeSpaceWindow> = [targets[0].key, targets[2].key]
            guard let combined = feed.groups.groups(in: scope).first(where: { Set($0.members.map(\.windowHint)) == combinedKeys })
            else { throw Failure(reason: "crossAppJoinReadbackFailed") }
            let pairVisible: Set<UInt32> = [targets[0].window.number, targets[2].window.number]
            let pairTargets: [Target]? = measuresCurrentLayout ? feed.snapshot?.displays.first(where: { $0.id == r4Display }).flatMap {
                targetsForCommittedLayout(targets, group: combined, scope: scope, display: $0, visible: pairVisible)
            } : targets
            guard let pairTargets,
                  let paired = await waitForState(pairTargets, visible: pairVisible,
                                                  focus: targets[0], seconds: 8, requiringStableFrames: measuresCurrentLayout,
                    additionalProof: {
                        let same = !measuresCurrentLayout || feed.groups.groups(in: scope).first(where: { $0.id == combined.id }) == combined
                        return (same, ["sameCommittedGroup": same])
                    }),
                  let siblingGroup = groupIDs[targets[1].window.number] else {
                throw Failure(reason: "crossAppJoinReadbackFailed")
            }
            if measuresCurrentLayout {
                guard let actual = targetsAtReadback(pairTargets, observations: paired) else { throw Failure(reason: "crossAppJoinLayoutMissing") }
                targets = actual
            }
            record("crossAppJoin", ["entry": "IndependentStageGroupEditing.enqueue: production context-menu handler and navigation queue",
                "group": combined.id.uuidString, "observations": paired, "pointerGestureClaimed": false])
            if productScenario == .mixedSelection {
                guard let baseline = paired.last?["windows"] as? [[String: Any]], baseline.count == 3 else {
                    throw Failure(reason: "mixedJoinedPhysicalBaselineMissing")
                }
                record("R4PhysicalBaseline", ["windows": baseline, "scope": "afterVerifiedCrossAppJoin"])
                report["mixedGroupFixture"] = ["cycles": cycles, "pairGroup": combined.id.uuidString,
                    "pairWindows": [targets[0].window.number, targets[2].window.number], "singletonGroup": siblingGroup.uuidString,
                    "singletonWindow": targets[1].window.number, "threeOrMoreMemberGroup": "NOT_RUN"]
                let pairNumbers: Set<UInt32> = [targets[0].window.number, targets[2].window.number]
                recordMixedInventory("beforeMeasuredSelections")
                for cycle in 0..<cycles {
                    let step = "mixedSelection/\(cycle)/"
                    try await selectR4(1, group: siblingGroup, visible: [targets[1].window.number],
                                       phase: step + "singleton", groupButtonOnly: true, requireSettlement: true)
                    guard let held = feed.stageEngine.heldGroups.first(where: { $0.id == combined.id }),
                          held.count == 2, held.scope == scope,
                          let primary = [0, 2].first(where: { targets[$0].key == held.state.window }),
                          let directory = feed.groups.groups(in: scope).first(where: { $0.id == held.id }),
                          directory.members.count == 2, Set(directory.members.map(\.windowHint)) == combinedKeys else {
                        throw Failure(reason: "mixedHeldPairMembershipChanged")
                    }
                    let other = primary == 0 ? 2 : 0
                    try await selectR4(primary, group: held.id, visible: pairNumbers, phase: step + "pair", groupButtonOnly: true, requireSettlement: true)
                    try await selectR4(other, group: held.id, visible: pairNumbers, phase: step + "otherMember", exactMember: true, requireSettlement: true)
                    try await selectR4(primary, group: held.id, visible: pairNumbers, phase: step + "firstMember", exactMember: true, requireSettlement: true)
                }
                recordMixedInventory("afterMeasuredSelections")
            } else {
                try await selectR4(1, group: siblingGroup, visible: [targets[1].window.number], phase: "leaveCombinedGroup")
                try await selectR4(0, group: combined.id, visible: [targets[0].window.number, targets[2].window.number], phase: "restoreCombinedGroup")
                try await selectR4(2, group: combined.id, visible: [targets[0].window.number, targets[2].window.number],
                                   phase: "exactMemberWithinCombinedGroup", exactMember: true)
            }
            if [.mixedSelection, .full].contains(productScenario) {
                // Observe after the last designated member input, before the next selection.
                // Keep the geometry and hit-test reads out of all measured input intervals.
                let latest = events.last { $0["phase"] as? String == "R4SwitchConfirmed" }
                let selected = [targets[0], targets[2]].first { $0.window.number == latest?["window"] as? UInt32 }
                let navigation = NativeSidebarNavigation.shared
                if productScenario == .full, let selection = latest?["selection"] as? String,
                   let token = UUID(uuidString: selection),
                   let input = events.last(where: { $0["phase"] as? String == "R4AccessibilityButton" && $0["selection"] as? String == selection }),
                   let deadline = input["physicalDeadlineUptime"] as? Double {
                    while navigation.generation == token, !navigation.finishedActivity(for: token), navigation.issue == nil,
                          !Task.isCancelled, ProcessInfo.processInfo.systemUptime < deadline {
                        try? await Task.sleep(for: .milliseconds(20))
                    }
                }
                let groups = feed.groups.groups(in: scope)
                if let selected, let selection = latest?["selection"] as? String, let generation = UUID(uuidString: selection),
                   navigation.finishedActivity(for: generation), let step = latest?["step"] as? String,
                   let panel = controller.window, let helper = config.r4Controller,
                   let pair = groups.first(where: { $0.id == combined.id }), pair.members.count == 2,
                   Set(pair.members.map(\.windowHint)) == combinedKeys,
                   let singleton = groups.first(where: { $0.id == siblingGroup }), singleton.members.count == 1,
                   let held = feed.stageEngine.heldGroups.first(where: { $0.id == siblingGroup && $0.scope == scope }),
                   held.count == 1, held.state.window == targets[1].key,
                   singleton.members[0].id == held.member, singleton.members[0].windowHint == targets[1].key {
                    func memberID(_ t: Target) -> String { "native-space-window:\(r4Display):\(t.home):\(t.fixture.pid):\(t.window.number)" }
                    let visibleID = "stage-group-select:" + combined.id.uuidString
                    let heldID = "native-held-group:" + siblingGroup.uuidString
                    let heldMemberID = "held-window:" + held.member.uuidString
                    let ids: Set<String> = [visibleID, heldID, memberID(targets[0]), memberID(targets[2]), heldMemberID]
                    let scopeFields: [String: Any] = ["selected": memberID(selected), "visible": visibleID, "held": heldID,
                        "heldMember": heldMemberID, "selection": selection, "step": step, "ownerGeneration": held.owner.generation.uuidString]
                    var evidence = await readOrPressR4Externally(ids, panel: panel, helper: helper, configuration: url,
                        config: config, targets: targets, output: output, cohort: cohort, sidebarObservation: scopeFields)
                    if let display = feed.snapshot?.displays.first(where: { $0.id == r4Display }) {
                        let frame = display.frame
                        evidence["display"] = ["id": display.id, "bounds": [frame.x, frame.y, frame.width, frame.height]]
                    }
                    evidence["sourceReadUptime"] = ProcessInfo.processInfo.systemUptime
                    var numbers = targets.map(\.window.number)
                    let visibleRows = NPReadVisibleWindowDescriptions(&numbers, Int32(numbers.count)) as? [[String: Any]]
                    evidence["visibleOriginalsFrontToBack"] = visibleRows?.compactMap { row -> [String: Any]? in
                        guard let n = row[kCGWindowNumber as String] as? UInt32, let pid = row[kCGWindowOwnerPID as String] as? Int32,
                              let t = targets.first(where: { $0.window.number == n && $0.fixture.pid == pid }),
                              let rect = row[kCGWindowBounds as String] as? [String: Any] else { return nil }
                        let image = try? NearpaneCore.OrdinaryProcessImage.read(pid)
                        return ["number": n, "pid": pid, "observedBirth": image?.launch as Any? ?? NSNull(), "bounds": rect,
                            "sameOriginalProcess": image?.launch == t.fixture.birth &&
                                image?.executable == URL(fileURLWithPath: t.fixture.executable).resolvingSymlinksInPath()]
                    } as Any? ?? NSNull()
                    evidence["members"] = targets.map { t -> [String: Any] in
                        let group = t.key == held.state.window ? singleton : pair
                        return ["number": t.window.number, "pid": t.fixture.pid, "birth": t.fixture.birth, "home": t.home,
                            "group": group.id.uuidString, "member": group.members.first { $0.windowHint == t.key }?.id.uuidString as Any? ?? NSNull()]
                    }
                    evidence["physicalSelection"] = latest
                    report["mixedSidebarGroups"] = evidence
                } else {
                    report["mixedSidebarGroups"] = ["status": "UNKNOWN", "reason": "originalGroupBindingOrFinishedSelectionUnavailable"]
                }
            }
            try await selectR4(1, group: siblingGroup, visible: [targets[1].window.number], phase: "holdCombinedForSplit",
                               requireSettlement: true)
            guard let heldCombined = feed.stageEngine.heldGroups.first(where: { $0.id == combined.id }),
                  let detached = feed.groups.groups(in: scope).first(where: { $0.id == combined.id })?.members
                    .first(where: { $0.windowHint == targets[2].key }) else {
                throw Failure(reason: "combinedGroupNotHeldForSplit")
            }
            let detach = IndependentStageGroupEditing.enqueue(.detach(detached.id), held: heldCombined, in: feed, current: live)
            try await detach.value()
            let singles = feed.groups.groups(in: scope)
            guard singles.count == 3, singles.allSatisfy({ $0.members.count == 1 }) else { throw Failure(reason: "splitDirectoryMismatch") }
            let splitVisible: Set<UInt32> = [targets[2].window.number]
            let splitGroup = singles.first { $0.members.first?.windowHint == targets[2].key && $0.selectedMember == detached.id }
            let splitTargets: [Target]? = measuresCurrentLayout ? splitGroup.flatMap { group in
                feed.snapshot?.displays.first(where: { $0.id == r4Display }).flatMap { display in
                    targetsForCommittedLayout(targets, group: group, scope: scope, display: display, visible: splitVisible)
                }
            } : targets
            // Detaching an automatic member creates a single-window workspace;
            // its committed full frame replaces the former pair's half frame.
            // Independently confirm the original windows, focus and stable real
            // layout while this same edit and complete directory remain current.
            let navigation = NativeSidebarNavigation.shared
            guard let splitTargets,
                  let split = await waitForState(splitTargets, visible: splitVisible, focus: targets[2], seconds: 8,
                    requiringStableFrames: measuresCurrentLayout, additionalProof: {
                        let same = !measuresCurrentLayout || (detach.job.map {
                            navigation.generation == $0 && navigation.finishedActivity(for: $0)
                        } == true && navigation.issue == nil && feed.groups.groups(in: scope) == singles)
                        return (same, ["sameSplitEditAndCommittedGroups": same])
                    }, diagnostic: { report["lastGroupSplitReadback"] = $0 }) else {
                throw Failure(reason: "groupSplitReadbackFailed")
            }
            if measuresCurrentLayout {
                guard let actual = targetsAtReadback(splitTargets, observations: split) else { throw Failure(reason: "groupSplitLayoutMissing") }
                targets = actual
            }
            for target in targets {
                guard let group = singles.first(where: { $0.members.first?.windowHint == target.key }) else {
                    throw Failure(reason: "splitMemberIdentityLost")
                }
                groupIDs[target.window.number] = group.id
            }
            record("groupSplit", ["entry": "IndependentStageGroupEditing.enqueue: production context-menu handler and navigation queue",
                "member": detached.id.uuidString, "observations": split, "pointerGestureClaimed": false])
            guard let firstGroup = groupIDs[targets[0].window.number] else { throw Failure(reason: "splitFirstGroupMissing") }
            let observesIdleResources = productScenario == .mixedSelection && cohort == nil &&
                ProcessInfo.processInfo.environment["NEARPANE_R4_OBSERVED_IDLE"] == "1"
            try await selectR4(0, group: firstGroup, visible: [targets[0].window.number], phase: "returnAfterSplit",
                               requireSettlement: observesIdleResources)
            report["groupMergeSplit"] = "PASS"
            if productScenario == .mixedSelection {
                if observesIdleResources {
                    // The final selection above has settled. Keep the normal Host
                    // observers and fixture apps alive while the external runner
                    // takes 61 kernel-only samples; this is observed, not pure idle.
                    let navigation = NativeSidebarNavigation.shared
                    let selection = navigation.generation, epoch = navigation.ownershipEpoch
                    let userRequest = navigation.lastAcceptedUserRequest
                    let inputs = actualInputs, started = ProcessInfo.processInfo.systemUptime
                    var idle: [String: Any] = ["status": "READY", "nonce": config.nonce.uuidString.lowercased(),
                        "hostPID": getpid(), "hostBirth": hostImage.launch,
                        "selection": selection.uuidString, "ownershipEpoch": epoch.uuidString,
                        "actualR4Inputs": inputs, "startedUptime": started, "reservedSeconds": 65,
                        "pureIdle": false, "qualificationGranted": false]
                    let data = try JSONSerialization.data(withJSONObject: idle, options: [.prettyPrinted, .sortedKeys])
                    try data.write(to: output.appendingPathComponent("resource-idle-ready.json"), options: .atomic)
                    // Five seconds only accommodate the external sampler's start
                    // and completion; its measured interval remains at least 60s.
                    try await Task.sleep(for: .seconds(65))
                    idle["endedUptime"] = ProcessInfo.processInfo.systemUptime
                    idle["sameAcceptedInput"] = navigation.lastAcceptedUserRequest == userRequest && actualInputs == inputs
                    idle["endingSelection"] = navigation.generation.uuidString
                    idle["endingOwnershipEpoch"] = navigation.ownershipEpoch.uuidString
                    idle["status"] = "INTERVAL_COMPLETE"
                    report["observedIdle"] = idle
                    record("observedIdle", idle)
                }
                mixedReturned = true
                report["status"] = "MIXED_SELECTION_PENDING_RETURN"
                report["reason"] = "measuredRealPairAndSingletonAwaitingReturn"
                break scenario
            }

            let first = targets[0]
            try await exerciseYellow(group: firstGroup)
            productPassed = true
            report["status"] = "PRODUCT_R4_PASS"
            report["reason"] = "realR4ButtonsDispatchedAndReadBack"
            try await selectR4(0, group: firstGroup, visible: [first.window.number], phase: "beforeDesktopReveal", requireSettlement: true)
            let reveal = await exerciseDesktopReveal(targets, nonce: config.nonce, feed: feed, panels: panels,
                helper: config.systemHelper, output: output, cohort: cohort)
            report["nativeDesktopReveal"] = reveal["status"]
            record("nativeDesktopReveal", reveal)
            if reveal["status"] as? String == "PASS", let sibling = groupIDs[targets[1].window.number] {
                try await selectR4(1, group: sibling, visible: [targets[1].window.number], phase: "afterDesktopRevealHeldCard")
                try await selectR4(0, group: firstGroup, visible: [first.window.number], phase: "returnAfterDesktopReveal")
            }
            if reveal["inputMayHaveBeenIssued"] as? Bool == true, reveal["ordinaryGroupReturned"] as? Bool != true {
                throw Failure(reason: "ordinaryGroupUnconfirmedAfterDesktopReveal")
            }
            // The ordinary system overview must receive restored real windows, never corner proxies.
            if CGPreflightPostEventAccess() {
                try await selectR4(0, group: firstGroup, visible: [first.window.number], phase: "beforeMissionControl")
                let opened = Process(); opened.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                opened.arguments = ["-a", "Mission Control"]
                do {
                    try opened.run()
                    let until = ContinuousClock.now.advanced(by: .seconds(5))
                    var exposed = false, overviewReading = [String: Any]()
                    while ContinuousClock.now < until {
                        if let read = await panels.observeMissionControl() {
                            overviewReading = ["mode": read.mode, "evidence": read.evidence, "start": read.start, "end": read.end]
                            if read.mode == 1 { exposed = true; break }
                        }
                        try await Task.sleep(for: .milliseconds(80))
                    }
                    var lastEntryFailure = [String: Any]()
                    // Mission Control may transform presentation geometry; ordinary frames are checked after exit.
                    let restored = exposed ? await waitForState(targets, visible: Set(targets.map { $0.window.number }),
                        focus: nil, seconds: 4, preservingFrames: false, diagnostic: { observation in
                            if observation["verified"] as? Bool == false { lastEntryFailure = observation }
                        }) : nil
                    let overviewTree = exposed ? readOverviewTree(targets) : ["status": "NOT_RUN"]
                    let source = CGEventSource(stateID: .privateState)
                    CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)?.post(tap: .cghidEventTap)
                    CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)?.post(tap: .cghidEventTap)
                    var ordinary = false
                    let closeDeadline = ContinuousClock.now.advanced(by: .seconds(4))
                    while ContinuousClock.now < closeDeadline {
                        if let read = await panels.observeMissionControl(), read.mode == 0 { ordinary = true; break }
                        try await Task.sleep(for: .milliseconds(80))
                    }
                    let resumed = ordinary ? await waitForFocusedGroup(targets, in: feed, scope: scope, seconds: 8) : nil
                    report["missionControl"] = exposed && restored != nil && resumed != nil ? "PASS" : "FAIL"
                    record("missionControl", ["exposed": exposed, "realWindowsReturned": restored != nil,
                        "overviewReading": overviewReading, "dockOverviewTree": overviewTree, "entryObservations": restored ?? [],
                        "lastEntryFailure": lastEntryFailure,
                        "ordinaryReturned": ordinary, "focusedGroupAutomaticallyResumed": resumed != nil,
                        "focusedWindow": resumed?.window ?? 0, "resumeObservations": resumed?.observations ?? []])
                } catch { report["missionControl"] = "BLOCKED" }
            } else { report["missionControl"] = "BLOCKED" }
            // Real full-screen entry belongs to the fixture AppKit window. The test
            // observes the product yielding its sidebar and returning to the same desktop.
            if currentDesktop()?.id == first.home {
                try await selectR4(0, group: firstGroup, visible: [first.window.number], phase: "beforeFullScreen")
            }
            let originalPanel = controller.window
            let originalPanelNumber = originalPanel.flatMap { UInt32(exactly: $0.windowNumber) }
            var fullScreenReturnedAt: Double?
            var enteredFullScreen = false
            if currentDesktop()?.id == first.home, await ownerCommand(first, action: "fullscreen", nonce: config.nonce) {
                var entered = false
                let enterDeadline = ContinuousClock.now.advanced(by: .seconds(6))
                while ContinuousClock.now < enterDeadline {
                    panels.update(screens: SystemScreens.geometry())
                    if ownerFlag(first, "fullScreen"), let current = currentDesktop(), current.kind == 4,
                       cg(first.window.number)?.visible == true, controller.window?.isVisible == false {
                        entered = true; break
                    }
                    try await Task.sleep(for: .milliseconds(80))
                }
                let companions = targets.filter { $0.key != first.key }
                // A positively observed native cycle can change AppKit's ordinary
                // geometry. Require stable actual frames and both home maps here;
                // an old pre-full-screen size is not the native handoff contract.
                let yielded = entered ? await waitForState(companions, visible: [], focus: nil, seconds: 5,
                    allAtHome: true, preservingFrames: false, requiringStableFrames: true, additionalProof: {
                        let native = ownerFlag(first, "fullScreen") && currentDesktop()?.kind == 4
                        return (native, ["originalNativeFullScreenStillActive": native])
                    }) : nil
                // Always unwind the owned window even when the sidebar observation failed.
                if ownerFlag(first, "fullScreen") { _ = await ownerCommand(first, action: "fullscreen", nonce: config.nonce) }
                var resumeTimeout: [String: Any]?
                var returned = await waitForFocusedGroup(targets, in: feed, scope: scope, seconds: 10,
                    nativeFullScreenLayout: entered) { resumeTimeout = $0 }
                if entered, let resumed = returned {
                    if let actual = targetsAtReadback(targets, observations: resumed.observations) { targets = actual }
                    else { returned = nil }
                }
                enteredFullScreen = entered
                fullScreenReturnedAt = returned?.observations.last?["received"] as? Double
                report["nativeFullScreen"] = entered && yielded != nil && returned != nil ? "PASS" : "FAIL"
                var evidence: [String: Any] = ["realFullScreenSpace": entered, "inactiveWindowsReturnedToOriginalDesktop": yielded != nil,
                    "entryObservations": yielded ?? [], "stableNativeReturnLayoutRequired": entered,
                    "focusedGroupAutomaticallyResumed": returned != nil, "focusedWindow": returned?.window ?? 0,
                    "resumeObservations": returned?.observations ?? []]
                if let resumeTimeout { evidence["resumeTimeout"] = resumeTimeout }
                record("nativeFullScreen", evidence)
            } else { report["nativeFullScreen"] = "BLOCKED" }

            var afterSplitButtonDeadline: Double?
            if let helper = config.systemHelper, enteredFullScreen || currentDesktop()?.id == first.home {
                guard cohort?.permitsHelper(helper) != false else { throw Failure(reason: "signedSystemHelperChanged") }
                var buttonDeadline: Double?
                if enteredFullScreen {
                    guard let returnedAt = fullScreenReturnedAt, let panel = originalPanel, let number = originalPanelNumber, number > 0 else {
                        throw Failure(reason: "originalFullScreenReturnOrOrdinaryPanelUnavailable")
                    }
                    let deadline = returnedAt + 8
                    let readiness = try await observeReturnedPanel(panel, number: number, controller: controller, panels: panels,
                        modules: modules, feed: feed, display: r4Display, home: first.home, scope: scope,
                        returnedAt: returnedAt, deadline: deadline)
                    report["afterFullScreenR4Readiness"] = readiness
                    guard readiness["panelReady"] as? Bool == true else {
                        throw Failure(reason: "originalOrdinaryPanelDidNotReturnAfterFullScreen")
                    }
                    buttonDeadline = deadline
                }
                try await selectR4(0, group: firstGroup, visible: [first.window.number], phase: "beforeNativeSplitView",
                                   buttonDeadline: buttonDeadline)
                let split = await exerciseSplitView(targets, nonce: config.nonce, helper: helper, output: output,
                                                  feed: feed, panels: panels, panel: originalPanel, host: host, display: r4Display,
                                                  scope: scope, cohort: cohort)
                report["fullScreenSplitView"] = split["status"]
                record("fullScreenSplitView", split)
                if (split["tile"] as? [String: Any])?["issued"] as? Bool == true, split["status"] as? String != "PASS" {
                    throw Failure(reason: "nativeSplitPairOrOriginalReturnUnconfirmed")
                }
                if split["status"] as? String == "PASS" {
                    guard let returnedAt = (split["returnObservations"] as? [[String: Any]])?.last?["received"] as? Double,
                          let panel = originalPanel, let number = originalPanelNumber, number > 0 else {
                        throw Failure(reason: "originalSplitReturnOrOrdinaryPanelUnavailable")
                    }
                    // Physical focus can return before its navigation job republishes the
                    // ordinary panel. Keep the next real press on this same return budget.
                    let deadline = returnedAt + 8
                    let readiness = try await observeReturnedPanel(panel, number: number, controller: controller, panels: panels,
                        modules: modules, feed: feed, display: r4Display, home: first.home, scope: scope,
                        returnedAt: returnedAt, deadline: deadline)
                    report["afterSplitViewR4Readiness"] = readiness
                    guard readiness["panelReady"] as? Bool == true else {
                        throw Failure(reason: "originalOrdinaryPanelDidNotReturnAfterSplitView")
                    }
                    afterSplitButtonDeadline = deadline
                }
            } else {
                report["fullScreenSplitView"] = "BLOCKED"
                record("fullScreenSplitView", ["reason": "systemSplitHelperOrOriginalDesktopUnavailable"])
            }

            if CGPreflightPostEventAccess(), let before = currentDesktop(), before.kind == 0,
               before.id == first.home, let adjacent = adjacentOrdinary(to: before.id) {
                try await selectR4(0, group: firstGroup, visible: [first.window.number], phase: "beforeDesktopSwitch",
                                   buttonDeadline: afterSplitButtonDeadline, readinessReportKey: "afterSplitViewR4Readiness")
                afterSplitButtonDeadline = nil
                let outbound: CGKeyCode = adjacent.forward ? 124 : 123
                let outboundIssued = sendControlArrow(outbound)
                let arrived = outboundIssued ? await waitDesktop(adjacent.id, seconds: 5) : false
                let yielded = arrived ? await waitForState(targets, visible: [], focus: nil, seconds: 5, allAtHome: true) : nil
                // Return only from the exact adjacent desktop we just selected.
                // A different desktop is preserved if external activity changed it.
                var inboundIssued = false
                if currentDesktop()?.id == adjacent.id { inboundIssued = sendControlArrow(adjacent.forward ? 123 : 124) }
                let back = await waitDesktop(before.id, seconds: 5)
                let returned = back ? await waitForFocusedGroup(targets, in: feed, scope: scope, seconds: 8) : nil
                report["nativeDesktopSwitch"] = !outboundIssued ? "BLOCKED" : (yielded != nil && returned != nil ? "PASS" : "FAIL")
                record("nativeDesktopSwitch", ["source": before.id, "destination": adjacent.id,
                    "outboundInputIssued": outboundIssued, "arrivedAtDestination": arrived,
                    "inboundInputIssued": inboundIssued, "returnedToSource": back,
                    "reason": !outboundIssued ? "nativeDesktopShortcutUnavailable" : (!arrived ? "nativeDesktopEntryUnconfirmed" :
                        (yielded == nil ? "originalWindowReturnUnconfirmed" :
                            (returned == nil ? "focusedGroupResumeUnconfirmed" : "nativeDesktopRoundTripConfirmed"))),
                    "sourceWindowMembershipPreserved": yielded != nil, "entryObservations": yielded ?? [], "focusedGroupAutomaticallyResumed": returned != nil,
                    "focusedWindow": returned?.window ?? 0, "resumeObservations": returned?.observations ?? [],
                    "input": "existing Control-arrow system shortcut; physical trackpad gesture not asserted"])
            } else { report["nativeDesktopSwitch"] = "BLOCKED" }

            if CGPreflightPostEventAccess(), currentDesktop()?.id == first.home {
                try await selectR4(0, group: firstGroup, visible: [first.window.number], phase: "beforeAppExpose",
                                   buttonDeadline: afterSplitButtonDeadline, readinessReportKey: "afterSplitViewR4Readiness")
                let issued = sendControlArrow(125) // Existing system App Exposé action.
                let until = ContinuousClock.now.advanced(by: .seconds(4))
                var exposed = false, subtypeConfirmed = false, overviewReading = [String: Any]()
                while issued && ContinuousClock.now < until {
                    if let read = await panels.observeMissionControl() {
                        overviewReading = ["mode": read.mode, "evidence": read.evidence, "start": read.start, "end": read.end]
                        if read.mode == 1 {
                            exposed = true
                            subtypeConfirmed = read.evidence == "signedDockAppExposeIdentifier"
                            break
                        }
                    }
                    try await Task.sleep(for: .milliseconds(80))
                }
                var lastEntryFailure = [String: Any]()
                // App Exposé owns presentation geometry until it exits, just
                // like Mission Control. Ordinary frames remain a resume proof.
                let yielded = exposed ? await waitForState(targets, visible: nil, focus: nil, seconds: 5,
                    allAtHome: true, preservingFrames: false, diagnostic: { observation in
                        if observation["verified"] as? Bool == false { lastEntryFailure = observation }
                    }) : nil
                let overviewTree = exposed ? readOverviewTree(targets) : ["status": "NOT_RUN"]
                if exposed { sendEscape() }
                let returned = await waitForFocusedGroup(targets, in: feed, scope: scope, seconds: 8)
                // The signed Dock identifier distinguishes App Exposé from a
                // generic overview. Both original-window return and focused
                // group resumption still require their own two physical reads.
                let roundTrip = exposed && yielded != nil && returned != nil
                report["appExpose"] = !issued ? "BLOCKED" : (roundTrip ? (subtypeConfirmed ? "PASS" : "UNKNOWN") : "FAIL")
                record("appExpose", ["inputIssued": issued, "nativeOverviewObserved": exposed, "realWindowsReturned": yielded != nil,
                    "reason": !issued ? "appExposeShortcutUnavailable" : (!exposed ? "appExposeEntryUnconfirmed" :
                        (!subtypeConfirmed ? "appExposeSubtypeUnconfirmed" :
                            (yielded == nil ? "originalWindowReturnUnconfirmed" :
                                (returned == nil ? "focusedGroupResumeUnconfirmed" : "nativeAppExposeRoundTripConfirmed")))),
                    "appExposeSubtypeConfirmed": subtypeConfirmed,
                    "overviewReading": overviewReading, "dockOverviewTree": overviewTree, "entryObservations": yielded ?? [],
                    "lastEntryFailure": lastEntryFailure,
                    "focusedGroupAutomaticallyResumed": returned != nil, "focusedWindow": returned?.window ?? 0,
                    "resumeObservations": returned?.observations ?? []])
            } else { report["appExpose"] = "BLOCKED" }
        } catch {
            report["status"] = startedWrites ? "FAIL" : "BLOCKED"
            report["reason"] = (error as? Failure)?.reason ?? String(describing: error)
            if let feed = modules.windowPreviews.currentDesktop {
                report["r4DispatchStateAtFailure"] = dispatchState(targets, in: feed)
            }
        }
        report["dispatchAttempted"] = startedWrites
        if let restorePictures {
            await host.setWindowThumbnails(restorePictures)
            if !restorePictures { modules.windowPreviews.gallery.clear() }
        }
        report["statusBeforeCleanup"] = report["status"]
        report["reasonBeforeCleanup"] = report["reason"]
        report["windowPreviewMetrics"] = modules.windowPreviewMetrics
        if let created = lifecycleCreated {
            _ = await ownerCommand(created, action: "close", nonce: config.nonce)
            let gone = await waitForLifecycleAbsence(created, processExit: false, seconds: 3)
            record("lifecycleExtraWindowCleanup", ["number": created.window.number, "observations": gone ?? []])
            if gone != nil { targets.removeAll { $0.key == created.key }; lifecycleCreated = nil }
        }
        if lifecycleCreationUnresolved, let first = targets.first {
            // Cancel the bounded create command even when no authoritative new
            // window identity was obtained. Unknown cleanup stays unknown.
            _ = await ownerCommand(first, action: "close", nonce: config.nonce, index: 2)
        }
        recordMixedInventory("beforeWorkerReturn")
        // Automatic layout deliberately changes the launch geometry. Preserve
        // the last independently measured layout through shutdown, including a
        // failed selection; its original failure remains recorded above.
        let shutdownTargets: [Target]? = measuresCurrentLayout ? await captureCurrentLayout(targets, minimizedReturn: failedFixtureYellow) : targets
        report["shutdownLayoutBaseline"] = ["source": measuresCurrentLayout ? "twoCurrentPhysicalReads" : "originalFixtureFrames",
            "confirmed": shutdownTargets != nil, "windows": (shutdownTargets ?? []).map {
                ["number": $0.window.number, "pid": $0.fixture.pid, "birth": $0.fixture.birth, "home": $0.home,
                 "executable": URL(fileURLWithPath: $0.fixture.executable).resolvingSymlinksInPath().path,
                 "frame": [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height]] as [String: Any]
            }]
        let shutdownStarted = ProcessInfo.processInfo.systemUptime
        record("stageWindowShutdownEnter", ["targets": targets.count])
        IndependentStageTrace.record("shutdown-enter", ["targets": targets.count])
        save()
        let released = await modules.prepareStageWindowShutdown()
        let shutdownEnded = ProcessInfo.processInfo.systemUptime
        let shutdown: [String: Any] = ["released": released, "start": shutdownStarted, "end": shutdownEnded,
            "milliseconds": (shutdownEnded - shutdownStarted) * 1000]
        recordMixedInventory("afterWorkerReturn")
        report["stageWindowShutdown"] = shutdown
        record("stageWindowShutdownExit", shutdown)
        IndependentStageTrace.record("shutdown-exit", shutdown)
        save()
        if [.naturalSibling, .lastVisibleYellow].contains(productScenario), !naturalSiblingReturned, !lastVisibleReturned, released, let probe = siblingCleanupProbe, let first = targets.first {
            let prior = probe.sample()
            if prior["originalReceivers"] as? Bool == true, prior["a0AXMin"] as? Bool == true,
               prior["a0Spaces"] as? [UInt64] == [first.home], prior["a0HomeListed"] as? Bool == true,
               ownerFlag(first, "miniaturized") {
                let recovered = await ownerCommand(first, action: "restore", nonce: config.nonce)
                report["assistedOriginalNativeReturn"] = ["attempted": true, "acknowledged": recovered, "before": prior]
            }
        }
        let returnObservations = await waitForState(shutdownTargets ?? targets, visible: Set(targets.map { $0.window.number }), focus: nil, seconds: 4,
            allAtHome: true, requiringStableFrames: measuresCurrentLayout, minimizedReturn: failedFixtureYellow,
            diagnostic: { report["lastShutdownReturnReadback"] = $0 })
        let returned = shutdownTargets == nil ? nil : returnObservations
        let physicalReturn: [String: Any] = ["confirmed": returned != nil, "observations": returned ?? []]
        if returned == nil {
            report["shutdownReturnDiagnostics"] = targets.map { shutdownDiagnostic($0, cohort: cohort) }
        }
        report["shutdownReturnReadback"] = physicalReturn
        record("stageWindowReturnedHome", physicalReturn)
        IndependentStageTrace.record("shutdown-return-readback", ["confirmed": returned != nil, "observations": returned?.count ?? 0])
        save()
        let clean = released && returned != nil && lifecycleCreated == nil && !lifecycleCreationUnresolved
        if let arm = failedFixtureYellow, returned == nil, released, let feed = modules.windowPreviews.currentDesktop,
           lifecycleCreated == nil, !lifecycleCreationUnresolved, admitted() {
            report["failedYellowFixtureCleanup"] = await cleanFailedFixtureYellow(arm, targets: targets, config: config,
                store: feed.groups, support: support, cohort: cohort, panels: panels)
            save()
        }
        companion?.prepareToStop()
        panels.stop(); controller.close(); host.stop(); await modules.finishStopping()
        let companionsStopped = companion?.finish() ?? true
        if let companion { report["companionModules"] = companion.report }
        recordMixedInventory("afterPanelsAndModulesStopped")
        report["actualR4Inputs"] = actualInputs
        let orderedLatencies = switchLatenciesMS.sorted()
        if let maximum = orderedLatencies.last {
            func percentile(_ value: Double) -> Double {
                orderedLatencies[min(orderedLatencies.count - 1, max(0, Int((Double(orderedLatencies.count) * value).rounded(.up)) - 1))]
            }
            let summary: [String: Any] = ["samples": orderedLatencies.count, "p50": percentile(0.5),
                "p95": percentile(0.95), "max": maximum, "measurement": "R4 press to two visibility and exact-focus physical readbacks"]
            report["switchLatencyMS"] = summary
            if measuresCurrentLayout { report["visibilityAndFocusLatencyMS"] = summary }
        }
        if !groupUsableLatenciesMS.isEmpty {
            report["groupUsableLatencyMS"] = ["samples": groupUsableLatenciesMS,
                "measurement": "R4 press through committed group and two stable physical layout readbacks",
                "timing": "observationUpperBound"]
        }
        report["cleanup"] = clean
        if switchingMeasured && clean {
            report["status"] = "MEASUREMENT_COMPLETE"
            report["reason"] = "switchingReadBackAndProductionReturnConfirmed"
        }
        if lastVisibleReturned && clean {
            report["status"] = "LAST_VISIBLE_HOST_RETURNED"; report["reason"] = "awaitingOriginalNoticeTicketAndIndependentHome"
        }
        if naturalSiblingReturned && clean {
            report["status"] = "NATURAL_SIBLING_HOST_RETURNED"; report["reason"] = "awaitingOriginalTicketAndIndependentHome"
        }
        if splitHostReturned && clean {
            report["status"] = "NATIVE_SPLIT_HOST_RETURNED"
            report["reason"] = "nativeSplitObservedAwaitingIndependentWorkersAndDesktopReturn"
        }
        if mixedReturned && clean {
            report["status"] = "MIXED_SELECTION_HOST_RETURNED"
            report["reason"] = "productReadbackReturnedAwaitingIndependentInventoryAndFixtureExit"
        }
        if rapidSelectionMeasured && clean {
            report["status"] = productScenario == .rapidTakeover ? "RAPID_TAKEOVER_HOST_RETURNED" : "RAPID_SELECTION_COMPLETE"
            report["reason"] = "rapidSelectionHandoffAndProductionReturnConfirmed"
        }
        if pressureReturned && clean {
            report["status"] = "SIDEBAR_PRESSURE_HOST_RETURNED"
            report["reason"] = "originalWorkerReturnedAndFourNativeGroupCountsRead"
        }
        if geometryReturned && clean {
            report["status"] = "SIDEBAR_GEOMETRY_HOST_RETURNED"
            report["reason"] = "originalMemberSelectionsReturnedAwaitingIndependentGeometry"
        }
        if gestureSessionReleased && clean {
            report["status"] = "PHYSICAL_GESTURE_HOST_RETURNED"
            report["reason"] = "originalHostReturnedAwaitingIndependentGestureAndWorkerEvidence"
        }
        if !clean && failedFixtureYellow == nil { report["status"] = "UNKNOWN"; report["reason"] = "productionRestoreIncomplete" }
        if !companionsStopped, clean {
            // An aborted first switch prevents the companion actions from
            // running. Preserve that primary error alongside their own receipt.
            if report["statusBeforeCleanup"] as? String != "FAIL" {
                report["reason"] = "companionModuleLifecycleUnconfirmed"
            }
            report["status"] = "FAIL"
        }
        if cohort == nil, config.operatorRapid == nil, let original, let originalImage,
           pids.contains(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1) || NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid(),
           (try? NearpaneCore.OrdinaryProcessImage.read(original.processIdentifier)) == originalImage {
            let acknowledged = original.activate(options: [])
            if productScenario == .mixedSelection {
                record("originalApplicationActivation", ["pid": original.processIdentifier, "acknowledged": acknowledged])
                recordMixedInventory("afterOriginalApplicationActivation")
            }
        }
        save()
        return (productPassed || switchingMeasured || rapidSelectionMeasured || splitHostReturned || mixedReturned || naturalSiblingReturned || lastVisibleReturned || gestureSessionReleased || geometryReturned || pressureReturned) && clean && companionsStopped ? 0 : (startedWrites ? 1 : 2)
    }

    nonisolated private static func cg(_ number: UInt32) -> (pid: Int32, frame: CGRect, visible: Bool)? {
        guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]], rows.count == 1,
              let row = rows.first, row[kCGWindowNumber as String] as? UInt32 == number,
              let pid = row[kCGWindowOwnerPID as String] as? Int32, row[kCGWindowLayer as String] as? Int == 0,
              let bounds = row[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        var enrolled = number
        guard let visible = NPReadVisibleWindowDescriptions(&enrolled, 1) as? [[String: Any]], visible.count <= 1 else { return nil }
        return (pid, frame, visible.count == 1)
    }

    /// Compensation is confined to the failed full-lane yellow command. None of these
    /// reads can settle the product's retirement, shutdown, or crash-handoff receipt.
    private static func cleanFailedFixtureYellow(_ arm: FailedFixtureYellow, targets: [Target], config: Configuration,
                                                 store: StageGroupStore, support: URL, cohort: SignedStageProductCohort?, panels: DisplayPanels) async -> [String: Any] {
        guard let first = targets.first else { return ["status": "BLOCKED", "reason": "missingOriginalTarget"] }
        var receipt: [String: Any] = ["status": "BLOCKED", "attempted": false, "window": first.window.number,
            "pid": first.fixture.pid, "birth": first.fixture.birth, "home": first.home,
            "yellowCommand": arm.command, "workerGeneration": arm.owner.generation.uuidString]
        guard let front = NSWorkspace.shared.frontmostApplication, let image = try? OrdinaryProcessImage.read(front.processIdentifier),
              targets.contains(where: { $0.fixture.pid == image.pid && $0.fixture.birth == image.launch &&
                  URL(fileURLWithPath: $0.fixture.executable).resolvingSymlinksInPath() == image.executable }) ||
              (front.bundleIdentifier == "com.apple.finder" && image.executable.path == "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder") else {
            receipt["reason"] = "foregroundOutsideOriginalFixturesOrSystemFinder"; return receipt
        }
        receipt["frontPID"] = image.pid
        receipt["frontBirth"] = image.launch
        func ready() -> Bool {
            guard panels.stageDisposition == .ordinary, NativeSidebarNavigation.shared.ownershipEpoch == arm.epoch,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == image.pid,
                  (try? OrdinaryProcessImage.read(image.pid)) == image,
                  let ledger = try? StageGroupCoordinator(store: store, profile: support),
                  !ledger.hasWindowAuthority, FileManager.default.fileExists(atPath: support.appendingPathComponent("stage-visibility-v1.json").path),
                  SpacesWorkerLifecycle.liveHostWorkerReturned(owner: arm.owner, profile: support, schema: cohort == nil ? 1 : 2),
                  originalOrdinaryHome(scopedInventory(), scope: arm.scope, home: first.home),
                  NativeSelectionPermit.inputCounters() == arm.input,
                  ownerState(first, nonce: config.nonce)?["commandSequence"] as? Int == arm.command else { return false }
            return true
        }
        guard ready() else { receipt["reason"] = "originalReleasedOwnerOrInputUnconfirmed"; return receipt }
        let others = Array(targets.dropFirst())
        guard let peers = await waitForState(others, visible: Set(others.map { $0.window.number }), focus: nil,
                                             seconds: 1, allAtHome: true) else {
            receipt["reason"] = "companionReturnUnconfirmed"; return receipt
        }
        receipt["companions"] = peers
        let before = shutdownDiagnostic(first, cohort: cohort, original: arm.receiver)
        receipt["before"] = before
        guard permitsFailedYellowRestore(before, target: first.key, home: first.home), ready() else {
            receipt["reason"] = "originalMinimizationOrAuthorityChanged"; return receipt
        }
        var returning = arm
        returning.cleanupFront = image
        let acknowledged = await ownerCommand(first, action: "restore", nonce: config.nonce, yellowCleanup: returning) {
            receipt["attempted"] = true
        }
        receipt["acknowledged"] = acknowledged
        guard acknowledged else { receipt["reason"] = "originalRestoreNotAcknowledged"; return receipt }
        let restored = await waitForState(targets, visible: Set(targets.map { $0.window.number }), focus: nil,
            seconds: 4, allAtHome: true, additionalProof: {
                let sameHome = originalOrdinaryHome(scopedInventory(), scope: arm.scope, home: first.home)
                let inputHeld = NativeSelectionPermit.inputCounters() == arm.input
                return (sameHome && inputHeld, ["originalCurrentHome": sameHome, "unchangedInput": inputHeld])
            })
        receipt["status"] = restored == nil ? "UNKNOWN" : "PASS"
        receipt["observations"] = restored ?? []
        return receipt
    }

    static func permitsFailedYellowRestore(_ read: [String: Any], target: NativeSpaceWindow, home: UInt64) -> Bool {
        read["number"] as? UInt32 == target.number && read["pid"] as? Int32 == target.pid &&
            read["observedBirth"] as? UInt64 == target.birth && read["executableMatches"] as? Bool == true &&
            read["ownerUnchangedAfterAX"] as? Bool == true && read["ownerHidden"] as? Bool == false &&
            read["axMatchCount"] as? Int == 1 && read["axOwnerPID"] as? Int32 == target.pid &&
            read["sameRetainedReceiver"] as? Bool == true && read["minimized"] as? Bool == true &&
            read["forward"] as? [UInt64] == [home] && read["homeReverseMatches"] as? Int == 1 &&
            read["visibleCount"] as? Int == 0
    }

    /// Read-only fixture state. Without the pre-yellow receiver and its original
    /// scope this remains diagnostic; only that explicit pair can supply a
    /// minimized-window sample to the two-read shutdown proof.
    private static func shutdownDiagnostic(_ target: Target, cohort: SignedStageProductCohort?, original: AXUIElement? = nil,
                                           scope: StageGroupScope? = nil) -> [String: Any] {
        let number = target.window.number, pid = target.fixture.pid
        let inventoryBefore = scope == nil ? nil : NPReadAllSpaceNumbers() as? [UInt64]
        let homeBefore = scope.map { fixtureScope(home: target.home, inventory: scopedInventory()) == $0 }
        let image = try? NearpaneCore.OrdinaryProcessImage.read(pid)
        let expected = URL(fileURLWithPath: target.fixture.executable).resolvingSymlinksInPath()
        let forward = NPReadWindowSpacesIncludingHidden(number) as? [UInt64]
        let home = NPReadCatalogSpaceWindowNumbers(target.home) as? [UInt32]
        let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]]
        var enrolled = number
        let visible = NPReadVisibleWindowDescriptions(&enrolled, 1) as? [[String: Any]]
        var read: [String: Any] = [
            "number": number, "pid": pid, "expectedBirth": target.fixture.birth, "home": target.home,
            "observedBirth": image?.launch as Any? ?? NSNull(), "executableMatches": image?.executable == expected,
            "forward": forward as Any? ?? NSNull(), "homeReverse": home as Any? ?? NSNull(),
            "observedExecutable": image?.executable.path as Any? ?? NSNull(),
            "homeReverseMatches": home?.filter { $0 == number }.count as Any? ?? NSNull(),
            "numberPresence": NPReadWindowNumberPresence(number), "descriptionCount": rows?.count as Any? ?? NSNull(),
            "visibleCount": visible?.count as Any? ?? NSNull()
        ]
        if let rows, rows.count == 1, let row = rows.first {
            read["descriptionNumberMatches"] = row[kCGWindowNumber as String] as? UInt32 == number
            read["descriptionPID"] = row[kCGWindowOwnerPID as String] as? Int32
            read["layer"] = row[kCGWindowLayer as String] as? Int
            if row[kCGWindowNumber as String] as? UInt32 == number, row[kCGWindowOwnerPID as String] as? Int32 == pid,
               let bounds = row[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) {
                read["frame"] = [frame.minX, frame.minY, frame.width, frame.height]
            }
        }
        guard let image, image.launch == target.fixture.birth, image.executable == expected else { return read }
        read["ownerHidden"] = NSRunningApplication(processIdentifier: pid)?.isHidden
        let app = AXUIElementCreateApplication(pid)
        let timeout = AXUIElementSetMessagingTimeout(app, 0.1)
        read["axRootTimeoutStatus"] = timeout.rawValue
        guard timeout == .success else { return read }
        var raw: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw)
        read["axWindowsStatus"] = status.rawValue
        guard status == .success, let windows = raw as? [AXUIElement], windows.count <= 16 else { return read }
        let matches = windows.filter { NPReadAXWindowNumber($0) == number }
        read["axMatchCount"] = matches.count
        guard matches.count == 1, let window = matches.first else { return read }
        var owner: pid_t = 0
        let ownerStatus = AXUIElementGetPid(window, &owner)
        read["axOwnerStatus"] = ownerStatus.rawValue
        read["axOwnerPID"] = ownerStatus == .success ? owner : nil
        guard ownerStatus == .success, owner == pid else { return read }
        if let original = original ?? cohort?.original(target.key) { read["sameRetainedReceiver"] = CFEqual(original, window) }
        let receiver = original ?? window
        let windowTimeout = AXUIElementSetMessagingTimeout(receiver, 0.1)
        read["axWindowTimeoutStatus"] = windowTimeout.rawValue
        guard windowTimeout == .success else { return read }
        var minimized: CFTypeRef?
        let minStatus = AXUIElementCopyAttributeValue(receiver, kAXMinimizedAttribute as CFString, &minimized)
        read["axMinimizedStatus"] = minStatus.rawValue
        if minStatus == .success { read["minimized"] = minimized as? Bool }
        if let original, let scope {
            read["retainedNumberBefore"] = NPReadAXWindowNumber(original)
            var originalPID: pid_t = 0
            if AXUIElementGetPid(original, &originalPID) == .success { read["retainedPID"] = originalPID }
            var position: CFTypeRef?, size: CFTypeRef?
            if AXUIElementCopyAttributeValue(original, kAXPositionAttribute as CFString, &position) == .success,
               AXUIElementCopyAttributeValue(original, kAXSizeAttribute as CFString, &size) == .success,
               let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() {
                var point = CGPoint.zero, extent = CGSize.zero
                if AXValueGetValue(position as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &extent) {
                    read["axFrame"] = [point.x, point.y, extent.width, extent.height]
                }
            }
            read["retainedNumberAfter"] = NPReadAXWindowNumber(original)
            read["completeSpacesBefore"] = inventoryBefore
            read["completeSpacesAfter"] = NPReadAllSpaceNumbers() as? [UInt64]
            read["ordinaryHomeBefore"] = homeBefore
            read["ordinaryHomeAfter"] = fixtureScope(home: target.home, inventory: scopedInventory()) == scope
        }
        read["ownerUnchangedAfterAX"] = (try? NearpaneCore.OrdinaryProcessImage.read(pid)) == image
        return read
    }

    private static func currentDesktop() -> (id: UInt64, kind: Int)? {
        guard let targetDisplay, let current = splitDesktop(scopedInventory(), display: targetDisplay.id) else { return nil }
        return (current.id, current.kind)
    }

    private static func dispatchState(_ targets: [Target], in feed: CurrentDesktopWindows) -> [String: Any] {
        var result: [String: Any] = ["navigationIssue": NativeSidebarNavigation.shared.issue ?? "none",
            "navigationDispatchAvailable": NativeSidebarNavigation.shared.dispatchAvailable,
            "groupIssue": feed.groupIssue ?? "none", "groupLoadIssue": feed.groups.loadIssue ?? "none",
            "consentRequestPresent": feed.stageEngine.consentRequest != nil,
            "routesGroupChoice": feed.stageEngine.routesGroupChoice, "holdsDispatch": feed.stageEngine.holdsDispatch,
            "snapshotAvailable": feed.snapshot != nil]
        if let sample = feed.snapshot {
            result["revision"] = sample.revision
            result["fresh"] = sample.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime)
            result["catalogComplete"] = sample.native?.catalogComplete ?? false
            if let native = sample.native {
                result["sampleAgeSeconds"] = ProcessInfo.processInfo.systemUptime - native.beganUptime
                result["sampleDurationSeconds"] = native.endedUptime - native.beganUptime
            }
        }
        var rows = [[String: Any]]()
        for target in targets {
            let key = DesktopWindowKey(pid: target.fixture.pid, birth: target.fixture.birth, number: target.window.number)
            var row: [String: Any] = ["pid": target.fixture.pid, "number": target.window.number,
                "ordinaryLifetime": feed.lifetime(of: key)?.uuidString ?? "none",
                "groupLifetime": feed.groupLifetime(of: key)?.uuidString ?? "none", "visibleGroupBound": false]
            if let sample = feed.snapshot,
               let observed = sample.windows.first(where: { DesktopWindowKey($0) == key }),
               let screen = sample.displays.first(where: { $0.id == observed.displayID }) {
                let group = feed.visibleGroups(in: sample, on: screen)[target.key]
                row["visibleGroupBound"] = group != nil
                row["visibleGroup"] = group?.id.uuidString ?? "none"
                row["visibleGroupMembers"] = group?.members.count ?? 0
            }
            rows.append(row)
        }
        result["targets"] = rows
        return result
    }

    /// Bounded metadata only. An AX node's backing window can be the Dock's own
    /// surface; numbers/identifiers are recorded, never guessed to be fixture tiles.
    private static func readOverviewTree(_ targets: [Target]) -> [String: Any] {
        let started = ProcessInfo.processInfo.systemUptime
        let docks = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
        guard docks.count == 1, let pid = docks.first?.processIdentifier,
              let image = try? NearpaneCore.OrdinaryProcessImage.read(pid),
              image.executable.path == "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock" else {
            return ["status": "UNKNOWN", "reason": "uniqueSystemDockUnavailable"]
        }
        var code: SecCode?, requirement: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple and identifier \"com.apple.dock\"" as CFString, [], &requirement) == errSecSuccess,
              let requirement, SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &code) == errSecSuccess,
              let code, SecCodeCheckValidity(code, [], requirement) == errSecSuccess else {
            return ["status": "UNKNOWN", "reason": "signedDockUnavailable"]
        }
        let root = AXUIElementCreateApplication(pid), deadline = started + 0.8
        var rows = [[String: Any]](), truncated = false
        func attribute(_ element: AXUIElement, _ key: String) -> (CFTypeRef?, AXError) {
            var value: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(element, key as CFString, &value)
            return (value, error)
        }
        func list(_ element: AXUIElement, _ key: String) -> ([AXUIElement], [String: Any]) {
            var count = 0, raw: CFArray?
            let countError = AXUIElementGetAttributeValueCount(element, key as CFString, &count)
            var evidence: [String: Any] = ["countError": countError.rawValue, "reportedCount": count]
            guard countError == .success, count >= 0 else { return ([], evidence) }
            let limit = min(count, 96)
            if count > limit { truncated = true }
            let error = AXUIElementCopyAttributeValues(element, key as CFString, 0, limit, &raw)
            evidence["valuesError"] = error.rawValue
            guard error == .success, let elements = raw as? [AXUIElement], elements.count == limit else { return ([], evidence) }
            evidence["returnedCount"] = elements.count
            return (elements, evidence)
        }
        let cgRows = CGWindowListCopyWindowInfo(.optionAll, 0) as? [[String: Any]]
        var cgOwners = [UInt32: Int32]()
        if let cgRows, cgRows.count <= 8192 {
            for row in cgRows {
                if let number = row[kCGWindowNumber as String] as? UInt32, let owner = row[kCGWindowOwnerPID as String] as? Int32 {
                    cgOwners[number] = owner
                }
            }
        }
        func numberEvidence(_ element: AXUIElement) -> [String: Any] {
            let number = NPReadAXWindowNumber(element)
            var value: [String: Any] = ["canonicalAXWindowNumber": number]
            let (raw, error) = attribute(element, "AXWindowNumber")
            value["publicWindowNumberError"] = error.rawValue
            if let n = raw as? NSNumber { value["publicAXWindowNumber"] = n }
            if number > 0 { value["cgOwnerPID"] = cgOwners[number] ?? -1 }
            if let target = targets.first(where: { $0.window.number == number && cgOwners[number] == $0.fixture.pid }),
               let live = try? NearpaneCore.OrdinaryProcessImage.read(target.fixture.pid), live.launch == target.fixture.birth {
                value["fixtureWindow"] = ["pid": target.fixture.pid, "birth": target.fixture.birth, "number": number]
            }
            return value
        }
        guard AXUIElementSetMessagingTimeout(root, 0.025) == .success else { return ["status": "UNKNOWN", "reason": "dockReadTimeoutUnavailable"] }
        let (children, rootEvidence) = list(root, kAXChildrenAttribute)
        var roots = [AXUIElement]()
        for element in children {
            guard ProcessInfo.processInfo.systemUptime < deadline else { truncated = true; break }
            guard AXUIElementSetMessagingTimeout(element, 0.025) == .success else { truncated = true; continue }
            if attribute(element, kAXIdentifierAttribute).0 as? String == "mc" { roots.append(element) }
        }
        let (windows, windowsEvidence) = list(root, kAXWindowsAttribute)
        var pending = roots.map { ($0, 0, -1) }, seen = Set<AXUIElement>()
        while let (element, depth, parent) = pending.popLast() {
            guard rows.count < 96, ProcessInfo.processInfo.systemUptime < deadline else { truncated = true; break }
            guard seen.insert(element).inserted else { continue }
            var owner: pid_t = 0
            guard AXUIElementGetPid(element, &owner) == .success, owner == pid,
                  AXUIElementSetMessagingTimeout(element, 0.025) == .success else { truncated = true; continue }
            var row = numberEvidence(element)
            let index = rows.count
            row["index"] = index; row["parent"] = parent; row["depth"] = depth
            for (name, key) in [("role", kAXRoleAttribute), ("subrole", kAXSubroleAttribute), ("identifier", kAXIdentifierAttribute)] {
                let (raw, error) = attribute(element, key)
                row[name + "Error"] = error.rawValue
                if let text = raw as? String { row[name] = String(text.prefix(160)) }
            }
            if ProcessInfo.processInfo.systemUptime < deadline {
                var names: CFArray?
                let error = AXUIElementCopyAttributeNames(element, &names)
                row["attributeNamesError"] = error.rawValue
                if error == .success, let values = names as? [String] {
                    let constants = values.filter { $0.hasPrefix("AX") && $0.count <= 128 &&
                        $0.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95 } }
                    row["attributeNames"] = Array(constants.prefix(64)); row["attributeNamesCount"] = values.count
                    row["attributeNamesTruncated"] = constants.count > 64 || constants.count != values.count
                }
            } else { truncated = true; row["attributeNamesRead"] = "NOT_RUN_DEADLINE" }
            if ProcessInfo.processInfo.systemUptime < deadline {
                let (raw, error) = attribute(element, "AXWindowsIDs")
                row["AXWindowsIDsError"] = error.rawValue
                if error == .success, let numbers = raw as? [NSNumber] {
                    let bounded = numbers.prefix(64)
                    let ids = bounded.compactMap { number -> UInt32? in
                        guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
                        return UInt32(exactly: number.doubleValue)
                    }
                    row["AXWindowsIDsCount"] = numbers.count; row["AXWindowsIDsTruncated"] = numbers.count > 64
                    if ids.count == bounded.count { row["AXWindowsIDs"] = ids }
                    else { row["AXWindowsIDsValue"] = "unexpectedNonWindowNumber" }
                } else if error == .success { row["AXWindowsIDsValue"] = "unexpectedNonNumericArray" }
            } else { truncated = true; row["AXWindowsIDsRead"] = "NOT_RUN_DEADLINE" }
            let (descendants, evidence) = list(element, kAXChildrenAttribute)
            row["children"] = evidence; rows.append(row)
            if depth < 6 { pending += descendants.map { ($0, depth + 1, index) } }
            else if !descendants.isEmpty { truncated = true }
        }
        var windowNumbers = [[String: Any]]()
        for window in windows.prefix(32) {
            guard ProcessInfo.processInfo.systemUptime < deadline else { truncated = true; break }
            guard AXUIElementSetMessagingTimeout(window, 0.025) == .success else { truncated = true; continue }
            windowNumbers.append(numberEvidence(window))
        }
        if windows.count > 32 { truncated = true }
        let sameOwner = (try? NearpaneCore.OrdinaryProcessImage.read(pid)) == image
        return ["status": sameOwner ? "OBSERVED" : "UNKNOWN", "subtype": "UNKNOWN", "subtypeClassificationAttempted": false,
            "dockPID": pid, "dockBirth": image.launch, "ownerUnchanged": sameOwner,
            "rootChildren": rootEvidence, "overviewRoots": roots.count, "nodes": rows, "truncated": truncated,
            "axWindows": windowNumbers, "axWindowsRead": windowsEvidence,
            "cgCatalogAvailable": cgRows != nil, "start": started, "end": ProcessInfo.processInfo.systemUptime]
    }

    private static func physicalWindow(at point: CGPoint) -> Int {
        let appKit = CGPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).maxY - point.y)
        return NSWindow.windowNumber(at: appKit, belowWindowWithWindowNumber: 0)
    }

    private static func blankDesktopPoint(beside frame: CGRect) -> CGPoint? {
        guard let bounds = targetBounds() else { return nil }
        return blankDesktopPoint(beside: frame, on: bounds) { point in
            WallpaperRevealMonitor.isBlankDesktop(at: point, windowNumber: physicalWindow(at: point))
        }
    }

    static func blankDesktopPoint(beside frame: CGRect, on bounds: CGRect,
                                  confirmed: (CGPoint) -> Bool) -> CGPoint? {
        guard !bounds.isEmpty, !frame.isEmpty, bounds.intersects(frame) else { return nil }
        func usable(_ point: CGPoint) -> Bool {
            bounds.contains(point) && !frame.contains(point) && confirmed(point)
        }
        for y in [0.25, 0.5, 0.75, 0.15, 0.85] {
            for x in [0.25, 0.5, 0.75, 0.15, 0.85] {
                // Cursor readback uses a representable logical screen point;
                // a fractional grid candidate must not fail its own exact hover.
                let point = CGPoint(x: (bounds.minX + bounds.width * x).rounded(),
                                    y: (bounds.minY + bounds.height * y).rounded())
                if usable(point) { return point }
            }
        }
        // An automatically laid-out window can cover every interior grid point.
        // Try the actual margins without moving any window or assuming they are blank.
        let bottom = (frame.maxY + bounds.maxY) / 2
        for candidate in [
            CGPoint(x: frame.minX + frame.width / 4, y: bottom),
            CGPoint(x: frame.maxX - frame.width / 4, y: bottom),
            CGPoint(x: (bounds.minX + frame.minX) / 2, y: frame.midY),
            CGPoint(x: (frame.maxX + bounds.maxX) / 2, y: frame.midY)
        ] {
            let point = CGPoint(x: candidate.x.rounded(), y: candidate.y.rounded())
            if usable(point) { return point }
        }
        // The workbench can cover that whole side margin while leaving a narrow
        // gap at the display edge. Its middle is still a candidate only: the
        // same physical-window and AX proof must confirm actual blank desktop.
        for x in [bounds.minX + 2, bounds.maxX - 2] {
            for fraction in [0.25, 0.5, 0.75] {
                let point = CGPoint(x: x.rounded(), y: (bounds.minY + bounds.height * fraction).rounded())
                if usable(point) { return point }
            }
        }
        // A full-height panel and a centered Dock can cover the entire grid
        // and both margin midpoints. Probe the actual window gutter, then the
        // ends of the Dock strip. Geometry alone never authorizes a click.
        for x in [frame.minX - 4, frame.maxX + 4, frame.minX - 2, frame.maxX + 2] {
            let point = CGPoint(x: x.rounded(), y: frame.midY.rounded())
            if usable(point) { return point }
        }
        let stripY = (frame.maxY + min(12, (bounds.maxY - frame.maxY) / 2)).rounded()
        for fraction in [0.05, 0.95, 0.10, 0.90, 0.15, 0.85] {
            let point = CGPoint(x: (bounds.minX + bounds.width * fraction).rounded(), y: stripY)
            if usable(point) { return point }
        }
        return nil
    }

    private static func exerciseDesktopReveal(_ targets: [Target], nonce: UUID, feed: CurrentDesktopWindows,
                                              panels: DisplayPanels, helper: String?, output: URL,
                                              cohort: SignedStageProductCohort?) async -> [String: Any] {
        guard let active = targets.first else {
            return ["status": "BLOCKED", "reason": "nativeDesktopOriginalWindowUnavailable", "inputIssued": false]
        }
        guard let helper else {
            return ["status": "BLOCKED", "reason": "nativeDesktopHelperUnavailable", "inputIssued": false]
        }
        let desktop = currentDesktop()
        guard desktop?.id == active.home else {
            return ["status": "BLOCKED", "reason": "nativeDesktopHomeUnavailable", "inputIssued": false,
                "expectedHome": active.home, "observedHome": desktop?.id as Any? ?? NSNull()]
        }
        guard let point = blankDesktopPoint(beside: active.frame) else {
            return ["status": "BLOCKED", "reason": "nativeBlankDesktopClickUnavailable", "inputIssued": false]
        }
        let activePoint = CGPoint(x: active.frame.midX, y: active.frame.midY)
        guard physicalWindow(at: activePoint) == Int(active.window.number) else {
            return ["status": "BLOCKED", "reason": "activeWindowPhysicalWitnessUnavailable"]
        }
        var hidden = [UInt32: UInt64]()
        for target in targets.dropFirst() {
            guard let spaces = NPReadWindowSpacesIncludingHidden(target.window.number) as? [UInt64], spaces.count == 1,
                  let space = spaces.first, space != target.home else {
                return ["status": "FAIL", "reason": "inactiveGroupNotHeldBeforeDesktopReveal"]
            }
            hidden[target.window.number] = space
        }
        let mouse = CGEvent(source: nil)?.location
        var lastIssuedPoint: CGPoint?
        func issue(_ operation: String, at inputPoint: CGPoint) async -> [String: Any] {
            let marker = Int64.random(in: 1...Int64.max)
            panels.armWallpaperTestClick(marker)
            let response = await splitInput(operation, targets: targets, nonce: nonce, helper: helper, output: output, cohort: cohort,
                wallpaper: (marker, inputPoint, activePoint))
            if response["issued"] as? Bool == true { lastIssuedPoint = inputPoint }
            return response
        }
        defer { panels.armWallpaperTestClick(nil) }
        let sent = await issue("wallpaperEnter", at: point)
        if sent["issued"] as? Bool == false {
            return ["status": "BLOCKED", "reason": sent["reason"] ?? "blankDesktopChangedBeforeClick", "inputIssued": false, "entryInput": sent]
        }
        var entered = false, heldContinuously = true, samples = 0
        var raw = [[String: Any]](), stablePhysical = 0, observedPhysical = false
        func stillHeld() -> Bool {
            targets.dropFirst().allSatisfy { target in
                let number = target.window.number
                guard let space = hidden[number],
                      (NPReadWindowSpacesIncludingHidden(number) as? [UInt64]) == [space],
                      (NPReadCatalogSpaceWindowNumbers(space) as? [UInt32])?.filter({ $0 == number }).count == 1,
                      let state = cg(number), state.pid == target.fixture.pid, !state.visible,
                      let image = try? NearpaneCore.OrdinaryProcessImage.read(target.fixture.pid) else { return false }
                return image.launch == target.fixture.birth && image.executable == URL(fileURLWithPath: target.fixture.executable).resolvingSymlinksInPath()
            }
        }
        func sampleReveal() -> Bool {
            let hit = physicalWindow(at: activePoint)
            let isDesktop = WallpaperRevealMonitor.isBlankDesktop(at: activePoint, windowNumber: hit)
            let state = cg(active.window.number)
            let atHome = currentDesktop()?.id == active.home &&
                (NPReadWindowSpacesIncludingHidden(active.window.number) as? [UInt64]) == [active.home]
            let sameOwner = state?.pid == active.fixture.pid &&
                (try? NearpaneCore.OrdinaryProcessImage.read(active.fixture.pid))?.launch == active.fixture.birth
            let physical = isDesktop && hit != Int(active.window.number) && sameOwner && atHome
            raw.append(["uptime": ProcessInfo.processInfo.systemUptime, "originalWindow": active.window.number,
                        "originalAtHome": atHome, "originalOwner": sameOwner, "blankAtOriginalCenter": isDesktop,
                        "centerStillHitsOriginal": hit == Int(active.window.number),
                        "originalFrame": state.map { [$0.frame.minX,$0.frame.minY,$0.frame.width,$0.frame.height] } as Any? ?? NSNull(),
                        "originalOnscreen": state?.visible as Any? ?? NSNull(),
                        "disposition": String(describing: panels.stageDisposition), "wallpaperPaused": feed.stageEngine.wallpaperPaused])
            return physical
        }
        let enterDeadline = ContinuousClock.now.advanced(by: .seconds(4))
        while ContinuousClock.now < enterDeadline {
            heldContinuously = stillHeld() && heldContinuously
            samples += 1
            stablePhysical = sampleReveal() ? stablePhysical + 1 : 0
            observedPhysical = observedPhysical || stablePhysical >= 2
            if stablePhysical >= 2, panels.stageDisposition == .wallpaper, feed.stageEngine.wallpaperPaused,
               matchesWallpaperInput(sent, panels.wallpaperTestClick) { entered = true; break }
            try? await Task.sleep(for: .milliseconds(80))
        }
        if entered {
            for _ in 0..<8 {
                try? await Task.sleep(for: .milliseconds(100))
                heldContinuously = stillHeld() && heldContinuously
                heldContinuously = heldContinuously && feed.stageEngine.wallpaperPaused
                samples += 1
            }
        }
        // A second confirmed background click asks the OS to restore its own view.
        // If this preference is disabled, the original active window remains in place.
        let entryReceipt = panels.wallpaperTestClick
        let stillRevealed = stablePhysical >= 2 && sampleReveal()
        // Native reveal can cover the entry edge with WindowManager surfaces.
        // sampleReveal just confirmed the original center is now blank desktop;
        // the helper independently binds and checks that actual return point.
        let returning = stillRevealed ? await issue("wallpaperReturn", at: activePoint) : nil
        var returned = false
        let returnDeadline = ContinuousClock.now.advanced(by: .seconds(8))
        while ContinuousClock.now < returnDeadline {
            _ = await panels.observeMissionControl()
            feed.changed()
            if !feed.stageEngine.wallpaperPaused, panels.stageDisposition == .ordinary,
               physicalWindow(at: activePoint) == Int(active.window.number),
               await waitForState(targets, visible: [active.window.number], focus: nil, seconds: 0.3) != nil {
                returned = true; break
            }
            try? await Task.sleep(for: .milliseconds(80))
        }
        if !returned { _ = await ownerCommand(active, action: "focus", nonce: nonce) }
        if let mouse, let lastIssuedPoint, let present = CGEvent(source: nil)?.location,
           abs(present.x - lastIssuedPoint.x) <= 1, abs(present.y - lastIssuedPoint.y) <= 1 {
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: mouse, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        let returnReceipt = returning == nil ? nil : panels.wallpaperTestClick
        let returnDelivered = returning.map { matchesWallpaperInput($0, returnReceipt) } == true
        return ["status": !entered ? "BLOCKED" : (heldContinuously && returnDelivered && returned ? "PASS" : "FAIL"),
            "reason": entered ? "nativeDesktopRevealMeasured" : (observedPhysical ? "nativeDesktopMovedWithoutConfirmedHostPause" : "nativeDesktopRevealUnconfirmed"),
            "input": "external synthetic click on AX/WindowServer-confirmed blank desktop",
            "entryInput": sent, "entryMonitor": entryReceipt as Any? ?? NSNull(),
            "returnInput": returning as Any? ?? NSNull(), "returnMonitor": returnReceipt as Any? ?? NSNull(),
            "physicalDesktopMoved": observedPhysical, "revealedBeforeReturnRequest": stillRevealed,
            "entryDelivered": matchesWallpaperInput(sent, entryReceipt),
            "hostPauseObserved": entered, "returnDelivered": returnDelivered,
            "inputIssued": sent["issued"] ?? NSNull(), "inputMayHaveBeenIssued": sent["issued"] as? Bool != false,
            "nativeRevealObserved": observedPhysical, "originalHiddenSpacesPreserved": heldContinuously,
            "membershipSamples": samples, "physicalObservations": raw, "returnClickIssued": returning.map { $0["issued"] ?? NSNull() } ?? false, "ordinaryGroupReturned": returned,
            "physicalTrackpadGestureClaimed": false]
    }

    static func matchesWallpaperInput(_ sent: [String: Any], _ seen: [String: Any]?) -> Bool {
        guard sent["issued"] as? Bool == true, let marker = sent["marker"] as? Int64, marker > 0,
              let sender = sent["senderPID"] as? Int64, sender > 1,
              let start = sent["began"] as? Double, let end = sent["ended"] as? Double,
              let delivered = seen?["uptime"] as? Double, start.isFinite, end.isFinite, delivered.isFinite,
              end >= start, delivered >= start, delivered <= end + 4 else { return false }
        return seen?["marker"] as? Int64 == marker && seen?["senderPID"] as? Int64 == sender &&
            seen?["result"] as? String == "verifiedBlankDesktop" && seen?["heldAfterEvent"] as? Bool == true
    }

    private struct SplitVisitReceipt: Decodable {
        let operation: String, nonce: String, fixturePID: Int32, fixtureBirth: UInt64
        let numbers: [UInt32], home: UInt64, nativeSpace: UInt64, route: String
        let issued: Bool, axError: Int, arrived: Bool, verifiedInputAfter: [UInt32]
    }

    static func matchesSplitVisit(_ receipt: [String: Any], nonce: UUID, pid: Int32, birth: UInt64,
                                 numbers: [UInt32], home: UInt64, native: UInt64, input: [UInt32]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: receipt),
              let result = try? JSONDecoder().decode(SplitVisitReceipt.self, from: data) else { return false }
        return result.operation == "visitOriginalSplitSibling" && result.nonce == nonce.uuidString.lowercased() &&
            result.fixturePID == pid && result.fixtureBirth == birth && result.numbers == numbers &&
            result.home == home && result.nativeSpace == native && result.route == "systemMissionControlOriginalFullscreenTileAXPress" &&
            result.issued && result.axError == 0 && result.arrived && input.count == 5 && result.verifiedInputAfter == input
    }

    private static func splitInput(_ operation: String, targets: [Target], nonce: UUID,
                                   helper: String, output: URL, cohort: SignedStageProductCohort?,
                                   wallpaper: (Int64, CGPoint, CGPoint)? = nil, originalSpaces: [UInt64]? = nil,
                                   originalPicker: (native: UInt64, tile: [String: Any])? = nil,
                                   visit: (native: UInt64, input: [UInt32])? = nil) async -> [String: Any] {
        guard targets.count == 3, targets[0].fixture.pid == targets[1].fixture.pid else {
            return ["status": "BLOCKED", "issued": false, "reason": "sameApplicationPairRequired"]
        }
        var kit = URL(fileURLWithPath: targets[0].fixture.executable).resolvingSymlinksInPath()
        for _ in 0..<4 { kit.deleteLastPathComponent() }
        let binary = URL(fileURLWithPath: helper).resolvingSymlinksInPath()
        guard cohort.map({ $0.permitsHelper(helper) }) ?? (binary == kit.appendingPathComponent("SplitViewHelper")) else {
            return ["status": "BLOCKED", "issued": false, "reason": "fixtureScopedSplitHelperRequired"]
        }
        var input: [String: Any] = ["operation": operation, "fixturePID": targets[0].fixture.pid,
            "fixtureBirth": targets[0].fixture.birth, "fixtureExecutable": targets[0].fixture.executable,
            "nonce": nonce.uuidString.lowercased(), "numbers": [targets[0].window.number, targets[1].window.number],
            "home": targets[0].home]
        if let originalSpaces { input["originalSpaces"] = originalSpaces }
        if let originalPicker {
            input["nativeSpace"] = originalPicker.native
            input["originalTile"] = originalPicker.tile
            input["fixtureDirectory"] = targets[0].fixture.directory
        }
        if let visit { input["nativeSpace"] = visit.native; input["originalInput"] = visit.input }
        if cohort != nil { input["hostPhase"] = output.path }
        if let (marker, point, center) = wallpaper {
            input["marker"] = marker; input["desktopPoint"] = [point.x, point.y]; input["sourceCenter"] = [center.x, center.y]
        }
        let child = Process(), request = Pipe(), response = Pipe()
        child.executableURL = binary; child.standardInput = request; child.standardOutput = response
        let errorURL = output.appendingPathComponent("split-\(operation).stderr.log")
        _ = FileManager.default.createFile(atPath: errorURL.path, contents: Data())
        let errorFile = try? FileHandle(forWritingTo: errorURL)
        child.standardError = errorFile ?? FileHandle.nullDevice
        defer { try? errorFile?.close() }
        var launched = false
        do {
            let data = try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])
            try data.write(to: output.appendingPathComponent("split-\(operation)-request.json"), options: .atomic)
            guard cohort?.permitsHelper(helper) != false, scopedInventory() != nil else {
                throw Failure(reason: "signedSystemHelperOrOriginalDisplayChanged")
            }
            try child.run()
            launched = true
            try request.fileHandleForWriting.write(contentsOf: data)
            try request.fileHandleForWriting.close()
            let until = ContinuousClock.now.advanced(by: .seconds(12))
            while child.isRunning, ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(50)) }
            guard !child.isRunning else {
                child.terminate()
                return ["status": "UNKNOWN", "reason": "systemSplitHelperTimedOut"]
            }
            let result = response.fileHandleForReading.readDataToEndOfFile()
            try result.write(to: output.appendingPathComponent("split-\(operation)-receipt.json"), options: .atomic)
            guard child.terminationReason == .exit, child.terminationStatus == 0,
                  let decoded = try JSONSerialization.jsonObject(with: result) as? [String: Any],
                  scopedInventory() != nil else {
                return ["status": "UNKNOWN", "reason": "systemSplitHelperReceiptUnavailable"]
            }
            if let (marker, _, _) = wallpaper, decoded["issued"] as? Bool == true,
               decoded["marker"] as? Int64 != marker || decoded["senderPID"] as? pid_t != child.processIdentifier ||
                decoded["operation"] as? String != operation {
                return ["status": "UNKNOWN", "reason": "wallpaperHelperIdentityMismatch"]
            }
            return decoded
        } catch {
            if child.isRunning { child.terminate() }
            return ["status": launched ? "UNKNOWN" : "BLOCKED", "issued": launched ? NSNull() as Any : false,
                    "reason": "systemSplitHelperFailed", "detail": String(describing: error)]
        }
    }

    private static func fixtureReceiver(_ target: Target, root: AXUIElement) -> AXUIElement? {
        var raw: CFTypeRef?, pid: pid_t = 0
        guard AXUIElementSetMessagingTimeout(root, 0.12) == .success,
              AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &raw) == .success,
              let windows = raw as? [AXUIElement], windows.count <= 16 else { return nil }
        let matches = windows.filter { NPReadAXWindowNumber($0) == target.window.number }
        guard matches.count == 1, let result = matches.first, AXUIElementGetPid(result, &pid) == .success,
              pid == target.fixture.pid else { return nil }
        return result
    }

    struct SplitDesktop: Equatable {
        let id: UInt64
        let kind: Int
    }

    /// The native fullscreen current record can contain only its ID. Its type
    /// comes from the unique row on that same display, as in the product reader.
    /// A contradictory header, duplicate ID, or changed display remains unknown.
    static func splitDesktop(_ raw: [[String: Any]]?, display: UUID) -> SplitDesktop? {
        func integer(_ raw: Any?) -> NSNumber? {
            guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                  ["c", "s", "i", "l", "q", "C", "S", "I", "L", "Q"].contains(String(cString: value.objCType)) else { return nil }
            return value
        }
        func identifier(_ row: [String: Any]) -> UInt64? {
            let values = ["id64", "ManagedSpaceID"].compactMap { row[$0] }
            guard !values.isEmpty else { return nil }
            let numbers = values.compactMap { integer($0).flatMap { UInt64($0.stringValue) } }
            guard numbers.count == values.count, let id = numbers.first, id > 0,
                  numbers.allSatisfy({ $0 == id }) else { return nil }
            return id
        }
        guard let raw, let row = displayRow(raw, display: display),
              let current = row["Current Space"] as? [String: Any], let id = identifier(current),
              let spaces = row["Spaces"] as? [[String: Any]], !spaces.isEmpty, spaces.count <= 256 else { return nil }
        var kinds = [UInt64: Int]()
        for space in spaces {
            guard let number = identifier(space), let value = integer(space["type"]),
                  let kind = Int(value.stringValue), kind >= 0, kinds.updateValue(kind, forKey: number) == nil else { return nil }
        }
        guard let kind = kinds[id] else { return nil }
        if let declared = current["type"], integer(declared)?.intValue != kind { return nil }
        return SplitDesktop(id: id, kind: kind)
    }

    enum SplitExitRoute: String {
        case confirmedPair, originalChooser, unknownPairState

        init(paired: Bool, pair: [String: Any], originalPairConfirmed: Bool = false) {
            if paired || originalPairConfirmed {
                self = .confirmedPair
            } else if pair.count == 1, pair["status"] as? String == "NOT_RUN" {
                self = .originalChooser
            } else if pair["operation"] as? String == "pair", pair["status"] as? String == "BLOCKED",
                      let issued = pair["issued"] as? NSNumber, CFGetTypeID(issued) == CFBooleanGetTypeID(), !issued.boolValue {
                self = .originalChooser
            } else {
                self = .unknownPairState
            }
        }

        func permitsUnpairedSourceExit(native: UInt64, current: UInt64?, forward: [UInt64]?,
                                       frame: CGRect?, screen: CGRect) -> Bool {
            guard self == .originalChooser, native > 0, current == native, forward == [native],
                  let frame, !screen.isEmpty else { return false }
            return abs(frame.minX - screen.minX) <= 2 && abs(frame.minY - screen.minY) <= 2 &&
                abs(frame.width - screen.width) <= 2 && abs(frame.height - screen.height) <= 2
        }
    }

    /// The original panel may already be ordered out in AppKit while WindowServer
    /// still draws it over the chooser. Only a complete, consistent read permits selection.
    static func splitPanelCoverage(number: UInt32, owner: pid_t, screen: CGRect,
                                   descriptions: [[String: Any]]?, visible: [[String: Any]]?) -> String {
        guard number > 0, owner > 0, !screen.isNull, !screen.isInfinite, !screen.isEmpty,
              let descriptions, let visible else { return "unknown" }
        if descriptions.isEmpty && visible.isEmpty { return "clear" }
        func original(_ row: [String: Any]) -> Bool {
            row[kCGWindowNumber as String] as? UInt32 == number && row[kCGWindowOwnerPID as String] as? pid_t == owner
        }
        guard descriptions.count == 1, let row = descriptions.first, original(row) else { return "unknown" }
        let rawOnScreen = row[kCGWindowIsOnscreen as String]
        let onScreen = rawOnScreen as? Bool
        guard rawOnScreen == nil || onScreen != nil else { return "unknown" }
        if visible.isEmpty { return onScreen == true ? "unknown" : "clear" }
        guard onScreen == true, visible.count == 1, let listed = visible.first, original(listed),
              let bounds = row[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
              let listedBounds = listed[kCGWindowBounds as String] as? NSDictionary,
              CGRect(dictionaryRepresentation: listedBounds) == frame, !frame.isNull, !frame.isInfinite, !frame.isEmpty,
              let alpha = row[kCGWindowAlpha as String] as? Double, alpha.isFinite, (0...1).contains(alpha),
              listed[kCGWindowAlpha as String] as? Double == alpha else { return "unknown" }
        return alpha == 0 || frame.intersection(screen).isEmpty ? "clear" : "intersectsDisplay"
    }

    private static func exerciseSplitView(_ targets: [Target], nonce: UUID, helper: String, output: URL,
                                         feed: CurrentDesktopWindows, panels: DisplayPanels, panel: NSWindow?,
                                         host: HostSession, display: String, scope: StageGroupScope, cohort: SignedStageProductCohort?,
                                         requireHeldCompanions: Bool = false) async -> [String: Any] {
        let first = targets[0], second = targets[1]
        let root = AXUIElementCreateApplication(first.fixture.pid)
        func splitCurrentDesktop() -> SplitDesktop? {
            splitDesktop(scopedInventory(), display: scope.display)
        }
        guard let originalSpaces = NPReadAllSpaceNumbers() as? [UInt64], originalSpaces.contains(first.home),
              let sourceAX = fixtureReceiver(first, root: root), let siblingAX = fixtureReceiver(second, root: root),
              targetDisplay?.id == scope.display, let screenBounds = targetBounds() else {
            return ["status": "BLOCKED", "reason": "originalSplitInventoryOrReceiverUnavailable"]
        }
        var originalMembers = [NativeSpaceWindow: (UUID, UUID)]()
        for target in targets {
            let owners = feed.groups.groups(in: scope).flatMap { group in
                group.members.filter { $0.windowHint == target.key }.map { (group.id, $0.id) }
            }
            if owners.count == 1 { originalMembers[target.key] = owners[0] }
        }
        func verifiedHeldSpace(_ target: Target) -> UInt64? {
            guard let (group, member) = originalMembers[target.key] else { return nil }
            let cards = feed.stageEngine.heldGroups.filter { $0.scope == scope && $0.id == group && $0.member == member }
            guard cards.count == 1, let card = cards.first, card.count == 1, card.state.window == target.key,
                  card.state.visibility == .stageSpace, let id = card.state.hiddenSpaceID, id > 0, id != target.home,
                  feed.stageEngine.verifiedHeldState(for: target.key, member: member, group: card) == card.state,
                  (NPReadWindowSpacesIncludingHidden(target.window.number) as? [UInt64]) == [id],
                  let parked = NPReadCatalogSpaceWindowNumbers(id) as? [UInt32],
                  parked.filter({ $0 == target.window.number }).count == 1,
                  let home = NPReadCatalogSpaceWindowNumbers(target.home) as? [UInt32], !home.contains(target.window.number),
                  let cg = cg(target.window.number), cg.pid == target.fixture.pid, !cg.visible,
                  abs(cg.frame.minX - target.frame.minX) <= 1, abs(cg.frame.minY - target.frame.minY) <= 1,
                  abs(cg.frame.width - target.frame.width) <= 1, abs(cg.frame.height - target.frame.height) <= 1 else { return nil }
            return id
        }
        let held = targets.compactMap { target in
            verifiedHeldSpace(target).map { (target: target, space: $0) }
        }
        let originallyHeld = Set(held.map(\.space))
        let heldRows: [[String: Any]] = held.map { target, space in
            ["window": target.window.number, "pid": target.fixture.pid, "birth": target.fixture.birth,
             "home": target.home, "space": space, "group": originalMembers[target.key]?.0.uuidString ?? "",
             "member": originalMembers[target.key]?.1.uuidString ?? ""]
        }
        if requireHeldCompanions, held.map(\.target.key) != targets.dropFirst().map(\.key) {
            return ["status": "BLOCKED", "reason": "originalCompanionsNotHeldByR4", "heldBeforeMenu": heldRows]
        }
        let tile = await splitInput("tile", targets: targets, nonce: nonce, helper: helper, output: output, cohort: cohort,
                                    originalSpaces: originalSpaces)
        guard tile["issued"] as? Bool == true else {
            return ["status": "BLOCKED", "reason": tile["reason"] ?? "nativeTileActionNotAccepted", "tile": tile, "heldBeforeMenu": heldRows]
        }
        func retainedSiblingReceiver() -> (verified: Bool, evidence: [String: Any]) {
            let title = "Nearpane Fixture \(nonce.uuidString.lowercased()) com.holdsnow.stage-engine-fixture-a \(second.window.index)"
            let timeout = AXUIElementSetMessagingTimeout(root, 0.12)
            let r = NPReadSplitReceiver(timeout == .success ? root : nil, sourceAX, siblingAX, second.fixture.pid,
                                        first.window.number, second.window.number, title as CFString)
            let evidence: [String: Any] = ["pid": r.pid, "number": r.number, "pidError": r.pidError, "numberError": r.numberError,
                "titleError": r.titleError, "titleMatches": r.titleMatches, "timeoutError": r.timeoutError, "appTimeoutError": timeout.rawValue,
                "listError": r.listError, "listCount": r.listCount, "listComplete": r.complete, "itemPIDError": r.itemPidError,
                "itemNumberError": r.itemNumberError, "sourceMatches": r.sourceMatches, "sourceEqual": r.sourceEqual,
                "siblingMatches": r.siblingMatches, "siblingEqual": r.siblingEqual]
            return (NPSplitReceiverMatches(r, second.fixture.pid, second.window.number), evidence)
        }
        func nativeMembership(_ target: Target, visible: Bool = true, retainedSibling: Bool = false) -> UInt64? {
            let number = target.window.number
            guard let image = try? NearpaneCore.OrdinaryProcessImage.read(target.fixture.pid),
                  image.launch == target.fixture.birth,
                  image.executable == URL(fileURLWithPath: target.fixture.executable).resolvingSymlinksInPath(),
                  let physical = cg(number), physical.pid == target.fixture.pid, physical.visible == visible,
                  visible ? fixtureReceiver(target, root: root).map({ CFEqual($0, number == first.window.number ? sourceAX : siblingAX) }) == true :
                    (number == second.window.number && retainedSibling),
                  let inventory = scopedInventory(), let display = displayRow(inventory, display: scope.display),
                  let spaces = display["Spaces"] as? [[String: Any]], !spaces.isEmpty else { return nil }
            var kinds = [UInt64: Int]()
            for row in spaces {
                guard let id = row["id64"] as? UInt64, id > 0, let kind = row["type"] as? Int,
                      kinds.updateValue(kind, forKey: id) == nil else { return nil }
            }
            return NativeSplitMembership.space(window: number, home: target.home, original: originalSpaces,
                                              source: number == first.window.number, managedKind: { kinds[$0] })
        }
        var halfSpace: UInt64?, handedBack = false, paired = false, originalPairConfirmed = false
        var pair: [String: Any] = ["status": "NOT_RUN"]
        var pairReadbacks = [[String: Any]](), originalPairReadbacks = [[String: Any]]()
        var lastPairReadback = [String: Any]()
        var halfReadbacks = [[String: Any]](), companionReturnReadbacks = [[String: Any]]()
        let panelNumber = panel.flatMap { UInt32(exactly: $0.windowNumber) }
        func readPanelCoverage(_ row: inout [String: Any]) -> Bool {
            guard var number = panelNumber, number > 0, panel?.windowNumber == Int(number),
                  let screen = targetScreen(),
                  let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  CGDisplayIsActive(display) != 0,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
                  UUID(uuidString: CFUUIDCreateString(nil, uuid) as String) == scope.display else {
                row["physicalCoverage"] = "unknown"
                return false
            }
            let bounds = CGDisplayBounds(display)
            let descriptions = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]]
            let visible = NPReadVisibleWindowDescriptions(&number, 1) as? [[String: Any]]
            row["screenFrame"] = [bounds.minX, bounds.minY, bounds.width, bounds.height]
            row["panelCGDescriptionCount"] = descriptions?.count as Any? ?? NSNull()
            row["panelCGVisibleCount"] = visible?.count as Any? ?? NSNull()
            if descriptions?.count == 1, let d = descriptions?.first, d[kCGWindowNumber as String] as? UInt32 == number {
                row["panelCGPID"] = d[kCGWindowOwnerPID as String]
                row["panelCGOnscreen"] = d[kCGWindowIsOnscreen as String] ?? NSNull()
                row["panelCGAlpha"] = d[kCGWindowAlpha as String]
                row["panelCGLayer"] = d[kCGWindowLayer as String]
                row["panelCGBounds"] = d[kCGWindowBounds as String]
            }
            let coverage = splitPanelCoverage(number: number, owner: getpid(), screen: bounds, descriptions: descriptions, visible: visible)
            row["physicalCoverage"] = coverage
            return panel?.isVisible == false && coverage == "clear"
        }
        let halfDeadline = ContinuousClock.now.advanced(by: .seconds(7))
        while ContinuousClock.now < halfDeadline {
            let started = ProcessInfo.processInfo.systemUptime
            panels.update(screens: SystemScreens.geometry())
            let sourceSpace = nativeMembership(first)
            let now = ProcessInfo.processInfo.systemUptime, date = Date(), snapshot = host.bus.desktop
            let current = splitCurrentDesktop()
            var row: [String: Any] = ["started": started, "sampled": now, "source": first.window.number,
                "sourceNativeSpace": sourceSpace as Any? ?? NSNull(), "originalPanel": panelNumber as Any? ?? NSNull(),
                "sourceForward": (NPReadWindowSpacesIncludingHidden(first.window.number) as? [UInt64]) as Any? ?? NSNull(),
                "current": current?.id as Any? ?? NSNull(), "currentType": current?.kind as Any? ?? NSNull(),
                "appKitPanelVisible": panel?.isVisible as Any? ?? NSNull(),
                "demandRevision": snapshot?.revision as Any? ?? NSNull(),
                "snapshotFresh": snapshot?.nativeIsFresh(now: date, uptime: now) as Any? ?? NSNull(),
                "demandBlocked": snapshot?.presentationDemand(for: display, now: date, uptime: now).blocked as Any? ?? NSNull()]
            let panelClear = readPanelCoverage(&row)
            row["ended"] = ProcessInfo.processInfo.systemUptime
            halfReadbacks.append(row)
            if let space = sourceSpace, halfSpace == nil || halfSpace == space {
                halfSpace = space
                guard panelClear else {
                    try? await Task.sleep(for: .milliseconds(100))
                    continue
                }
                // The OS may scale the original document in its native picker.
                // Only that system transition omits the ordinary-frame assertion.
                let returned = await waitForState(Array(targets.dropFirst()), visible: nil, focus: nil,
                                                  seconds: 0.4, allAtHome: true, preservingFrames: false)
                companionReturnReadbacks = returned ?? []
                if returned != nil {
                    var finalPanel: [String: Any] = ["started": ProcessInfo.processInfo.systemUptime]
                    handedBack = readPanelCoverage(&finalPanel)
                    finalPanel["ended"] = ProcessInfo.processInfo.systemUptime
                    halfReadbacks[halfReadbacks.count - 1]["panelAfterCompanionRead"] = finalPanel
                    if handedBack { break }
                }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        if handedBack, let pickerSpace = halfSpace, let originalTile = tile["originalTile"] as? [String: Any] {
            pair = await splitInput("pair", targets: targets, nonce: nonce, helper: helper, output: output, cohort: cohort,
                                    originalSpaces: originalSpaces, originalPicker: (pickerSpace, originalTile))
            let issued = pair["issued"] as? Bool == true && (pair["axError"] as? Int).map({ $0 == 0 }) != false
            if issued || pair["alreadyTogether"] as? Bool == true {
                let pairDeadline = ContinuousClock.now.advanced(by: .seconds(7))
                while ContinuousClock.now < pairDeadline {
                    var matched = false, originalsMatched = false
                    let raw = scopedInventory()
                    let current = splitDesktop(raw, display: scope.display)
                    let aSpace = nativeMembership(first), bSpace = nativeMembership(second)
                    let a = cg(first.window.number), b = cg(second.window.number)
                    let header = raw.flatMap { displayRow($0, display: scope.display) }?["Current Space"] as? [String: Any]
                    lastPairReadback = ["uptime": ProcessInfo.processInfo.systemUptime,
                        "current": current?.id as Any? ?? NSNull(), "currentType": current?.kind as Any? ?? NSNull(),
                        "currentHeaderHasType": header?["type"] != nil,
                        "currentHeader": header?.filter { ["id64", "ManagedSpaceID", "type"].contains($0.key) } as Any? ?? NSNull(),
                        "sourceNativeMembership": aSpace as Any? ?? NSNull(), "siblingNativeMembership": bSpace as Any? ?? NSNull(),
                        "sourceVisible": a?.visible as Any? ?? NSNull(), "siblingVisible": b?.visible as Any? ?? NSNull(),
                        "sourceFrame": a.map { [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height] } as Any? ?? NSNull(),
                        "siblingFrame": b.map { [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height] } as Any? ?? NSNull()]
                    if let space = halfSpace, current?.id == space, current?.kind == 4, nativeSpaceKind(space) == 4,
                       aSpace == space, bSpace == space, let a, let b, a.visible, b.visible {
                        let halves = [a.frame, b.frame].sorted { $0.minX < $1.minX }, screen = screenBounds
                        let geometry = abs(halves[0].maxX - halves[1].minX) < 30 && abs(a.frame.height - b.frame.height) < 40 &&
                            min(a.frame.height, b.frame.height) > screen.height * 0.8 &&
                            halves[1].maxX - halves[0].minX > screen.width * 0.9
                        lastPairReadback["splitGeometry"] = geometry
                        if geometry, splitCurrentDesktop() == current {
                            originalsMatched = true
                            let observation: [String: Any] = ["uptime": ProcessInfo.processInfo.systemUptime, "space": space,
                                "windows": [first.window.number, second.window.number],
                                "frames": [a.frame, b.frame].map { [$0.minX, $0.minY, $0.width, $0.height] }]
                            if !originalPairConfirmed {
                                originalPairReadbacks.append(observation)
                                originalPairConfirmed = originalPairReadbacks.count == 2
                            }
                            // A product assertion can fail after the system has
                            // paired the two original windows. Retain that physical
                            // proof for normal fixture exit, without awarding PASS.
                            let clear = readPanelCoverage(&lastPairReadback)
                            let thirdHome = await waitForState([targets[2]], visible: [], focus: nil, seconds: 0.3, allAtHome: true) != nil
                            lastPairReadback["thirdWindowReturnedHome"] = thirdHome
                            if clear && thirdHome {
                                matched = true
                                pairReadbacks.append(observation)
                            }
                        }
                    }
                    if !originalsMatched && !originalPairConfirmed { originalPairReadbacks.removeAll() }
                    if !matched { pairReadbacks.removeAll() }
                    if pairReadbacks.count == 2 { paired = true; break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
        let exitRoute = SplitExitRoute(paired: paired, pair: pair, originalPairConfirmed: originalPairConfirmed)
        var pickerCancellation: [String: Any] = ["status": "NOT_RUN"]
        let originalTile = tile["originalTile"] as? [String: Any]
        if exitRoute == .originalChooser, let originalTile, let halfSpace, nativeMembership(first) == halfSpace {
            pickerCancellation = await splitInput("cancelPicker", targets: targets, nonce: nonce,
                                                  helper: helper, output: output, cohort: cohort, originalSpaces: originalSpaces,
                                                  originalPicker: (halfSpace, originalTile))
        }
        func splitReturn(_ target: Target, afterExiting nativeSpace: UInt64? = nil) async -> [String: Any] {
            var last = [String: Any]()
            let reads = await waitForState([target], visible: [target.window.number], focus: nil, seconds: 3, allAtHome: true,
                additionalProof: {
                    let original = target.window.number == first.window.number ? sourceAX : siblingAX
                    let sameAX = fixtureReceiver(target, root: root).map { CFEqual($0, original) } == true
                    var raw: CFTypeRef?
                    let error = sameAX && AXUIElementSetMessagingTimeout(original, 0.12) == .success
                        ? AXUIElementCopyAttributeValue(original, "AXFullScreen" as CFString, &raw) : .cannotComplete
                    let full = error == .success && raw.map(CFGetTypeID) == CFBooleanGetTypeID() ? raw as? Bool : nil
                    let home = originalOrdinaryHome(scopedInventory(), scope: scope, home: target.home)
                    var evidence: [String: Any] = ["sameOriginalAX": sameAX, "originalHomeCurrent": home,
                        "AXFullScreenError": error.rawValue, "AXFullScreen": full as Any? ?? NSNull()]
                    var nativeExited = true
                    if let nativeSpace {
                        let opening = NPReadAllSpaceNumbers() as? [UInt64]
                        let forwards = [first, second].map { NPReadWindowSpacesIncludingHidden($0.window.number) as? [UInt64] }
                        let homeMembers = NPReadCatalogSpaceWindowNumbers(first.home) as? [UInt32]
                        let siblingAtHome = forwards[1] == [first.home] &&
                            homeMembers?.filter({ $0 == second.window.number }).count == 1
                        var siblingFull: CFTypeRef?, siblingMin: CFTypeRef?
                        let fullStatus = AXUIElementCopyAttributeValue(siblingAX, "AXFullScreen" as CFString, &siblingFull)
                        let minStatus = AXUIElementCopyAttributeValue(siblingAX, kAXMinimizedAttribute as CFString, &siblingMin)
                        let ordinaryFlags = fullStatus == .success && (siblingFull as? Bool) == false &&
                            minStatus == .success && (siblingMin as? Bool) == false
                        let siblingCG = cg(second.window.number)
                        let ordinary = siblingAtHome && siblingCG?.pid == second.fixture.pid && siblingCG?.visible == true &&
                            siblingCG.map { abs($0.frame.minX - second.frame.minX) <= 1 && abs($0.frame.minY - second.frame.minY) <= 1 &&
                                abs($0.frame.width - second.frame.width) <= 1 && abs($0.frame.height - second.frame.height) <= 1 } == true
                        var heldByWindow = [UInt32: UInt64]()
                        for enrolled in targets {
                            if let id = verifiedHeldSpace(enrolled) { heldByWindow[enrolled.window.number] = id }
                        }
                        let siblingHeld = heldByWindow[second.window.number]
                        let legitimateHeld = siblingHeld.map { forwards[1] == [$0] && $0 != nativeSpace } == true
                        let closing = NPReadAllSpaceNumbers() as? [UInt64]
                        let heldReceiver = legitimateHeld ? retainedSiblingReceiver() : nil
                        let originalSibling = legitimateHeld ? heldReceiver?.verified == true : fixtureReceiver(second, root: root).map { CFEqual($0, siblingAX) } == true
                        let receivers = fixtureReceiver(first, root: root).map { CFEqual($0, sourceAX) } == true && originalSibling
                        if let heldReceiver { evidence["retainedSiblingAX"] = heldReceiver.evidence }
                        let catalogue = NativeSplitMembership.inventoryReturned(original: originalSpaces, opening: opening, closing: closing,
                            home: first.home, departed: nativeSpace, originallyHeld: originallyHeld, currentlyHeld: Set(heldByWindow.values))
                        nativeExited = receivers && ordinaryFlags && catalogue && forwards[0] == [first.home] &&
                            homeMembers?.filter({ $0 == first.window.number }).count == 1 && (ordinary || legitimateHeld) &&
                            forwards.allSatisfy { membership in membership?.first.map { opening?.contains($0) == true } == true }
                        evidence["siblingAXFullscreenStatus"] = fullStatus.rawValue
                        evidence["siblingAXMinimizedStatus"] = minStatus.rawValue
                        evidence["siblingAXFullscreen"] = siblingFull as? Bool as Any? ?? NSNull()
                        evidence["siblingAXMinimized"] = siblingMin as? Bool as Any? ?? NSNull()
                        evidence["siblingPlacement"] = ordinary ? "originalHome" : (legitimateHeld ? "originalR4MemberHeld" : "unconfirmed")
                        evidence["sourceAndSibling"] = [first.window.number, second.window.number]
                        evidence["verifiedSiblingHiddenSpace"] = siblingHeld as Any? ?? NSNull()
                        evidence["originalInventory"] = originalSpaces
                        evidence["inventoryBeforeMembership"] = opening as Any? ?? NSNull()
                        evidence["inventoryAfterMembership"] = closing as Any? ?? NSNull()
                        evidence["originalHeldSpaces"] = originallyHeld.sorted()
                        evidence["verifiedHeldSpaces"] = Array(Set(heldByWindow.values)).sorted()
                        evidence["departedNativeSpace"] = nativeSpace
                        evidence["nativeSpaceAbsentBefore"] = opening.map { !$0.contains(nativeSpace) } as Any? ?? NSNull()
                        evidence["nativeSpaceAbsentAfter"] = closing.map { !$0.contains(nativeSpace) } as Any? ?? NSNull()
                        evidence["bothOriginalReceivers"] = receivers
                        evidence["bothMemberships"] = forwards.map { $0 as Any? ?? NSNull() }
                    }
                    return (sameAX && home && full == false && nativeExited, evidence)
                }, diagnostic: { last = $0 })
            return ["returned": reads != nil, "readbacks": reads ?? [], "last": last]
        }
        let cancelIssued = pickerCancellation["issued"] as? Bool == true
        let cancelReturn = cancelIssued ? await splitReturn(first) : nil
        func near(_ a: CGRect, _ b: CGRect, _ tolerance: CGFloat) -> Bool {
            abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance &&
                abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
        }
        func sourceAtHome(visible: Bool) -> Bool {
            guard let window = cg(first.window.number), window.pid == first.fixture.pid, window.visible == visible,
                  near(window.frame, first.frame, 1),
                  let membership = NPReadWindowSpacesIncludingHidden(first.window.number) as? [UInt64], membership == [first.home],
                  let homeMembers = NPReadCatalogSpaceWindowNumbers(first.home) as? [UInt32] else { return false }
            return homeMembers.filter { $0 == first.window.number }.count == 1
        }
        func remainingSibling(_ half: UInt64) -> [String: Any] {
            var flag: CFTypeRef?, minimized: CFTypeRef?
            let fullStatus = AXUIElementCopyAttributeValue(siblingAX, "AXFullScreen" as CFString, &flag)
            let minStatus = AXUIElementCopyAttributeValue(siblingAX, kAXMinimizedAttribute as CFString, &minimized)
            let screen = screenBounds, window = cg(second.window.number)
            let sourceAXUnchanged = fixtureReceiver(first, root: root).map { CFEqual($0, sourceAX) } == true
            let retained = retainedSiblingReceiver()
            let remaining = nativeMembership(second, visible: false, retainedSibling: retained.verified)
            let home = originalOrdinaryHome(scopedInventory(), scope: scope, home: first.home)
            let sourceHome = sourceAXUnchanged && sourceAtHome(visible: true)
            let entire = window?.visible == false && window?.pid == second.fixture.pid && window.map { near($0.frame, screen, 2) } == true
            let verified = sourceHome && home && remaining == half && entire &&
                fullStatus == .success && flag.map(CFGetTypeID) == CFBooleanGetTypeID() && flag as? Bool == true &&
                minStatus == .success && minimized.map(CFGetTypeID) == CFBooleanGetTypeID() && minimized as? Bool == false
            return ["uptime": ProcessInfo.processInfo.systemUptime, "verified": verified, "originalHomeCurrent": home,
                    "sourceHome": sourceHome, "sourceAXUnchanged": sourceAXUnchanged, "sibling": second.window.number,
                    "space": remaining as Any? ?? NSNull(), "offscreenFullscreenFrame": entire, "retainedAX": retained.evidence,
                    "AXFullScreenError": fullStatus.rawValue, "AXFullScreen": flag as? Bool as Any? ?? NSNull(),
                    "AXMinimizedError": minStatus.rawValue, "AXMinimized": minimized as? Bool as Any? ?? NSNull(),
                    "nativeReverse": (NPReadCatalogSpaceWindowNumbers(half) as? [UInt32]) as Any? ?? NSNull()]
        }
        func presentedSibling(_ half: UInt64, input: [UInt32]) -> [String: Any] {
            let space = nativeMembership(second), current = splitCurrentDesktop(), window = cg(second.window.number)
            let whole = window.map { $0.visible && $0.pid == second.fixture.pid && near($0.frame, screenBounds, 2) } == true
            let sourceHome = sourceAtHome(visible: false)
            let state = ownerState(second, nonce: nonce), stamp = state?["uptime"] as? Double
            let rows = state?["windows"] as? [[String: Any]]
            let sibling = rows?.first { $0["index"] as? Int == second.window.index && $0["number"] as? UInt32 == second.window.number }
            let source = rows?.first { $0["index"] as? Int == first.window.index && $0["number"] as? UInt32 == first.window.number }
            let now = ProcessInfo.processInfo.systemUptime, after = NativeSelectionPermit.inputCounters()
            let fresh = stamp.map { $0.isFinite && now >= $0 && now - $0 < 1 } == true
            let ownerReady = fresh && rows?.count == 2 && state?["bundle"] as? String == "com.holdsnow.stage-engine-fixture-a" &&
                source?["fullScreen"] as? Bool == false && source?["miniaturized"] as? Bool == false &&
                sibling?["fullScreen"] as? Bool == true && sibling?["miniaturized"] as? Bool == false && sibling?["onActiveSpace"] as? Bool == true
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == second.fixture.pid
            let verified = after == input && current?.id == half && current?.kind == 4 && space == half && whole && sourceHome && ownerReady && front
            return ["uptime": now, "verified": verified, "space": space as Any? ?? NSNull(), "current": current?.id as Any? ?? NSNull(),
                    "currentType": current?.kind as Any? ?? NSNull(), "wholeVisibleFrame": whole, "sourceHome": sourceHome,
                    "frontmostOriginalOwner": front, "ownerReady": ownerReady, "ownerUptime": stamp as Any? ?? NSNull(),
                    "ownerOnActiveSpace": sibling?["onActiveSpace"] as Any? ?? NSNull(), "inputAfter": after]
        }
        var exitRequests = [[String: Any]](), residualReads = [[String: Any]](), sourceReturned = false
        var visit: [String: Any] = ["status": "NOT_RUN"], presentedReads = [[String: Any]]()
        var residualRequired = false, residualAcknowledged = false
        for target in [first, second] {
            guard let halfSpace, ownerFlag(target, "fullScreen"),
                  exitRoute == .confirmedPair || (exitRoute == .originalChooser && target.key == first.key) else { continue }
            var residual = false, splitHID: [UInt32]?
            if nativeMembership(target) != halfSpace {
                guard target.window.number == second.window.number, exitRoute == .confirmedPair, sourceReturned else { continue }
                residualRequired = true
                let input = NativeSelectionPermit.inputCounters()
                splitHID = input
                let opening = remainingSibling(halfSpace)
                residualReads.append(opening)
                guard opening["verified"] as? Bool == true else { continue }
                try? await Task.sleep(for: .milliseconds(80))
                let closing = remainingSibling(halfSpace)
                residualReads.append(closing)
                guard closing["verified"] as? Bool == true, input == NativeSelectionPermit.inputCounters(), !Task.isCancelled else { continue }
                visit = await splitInput("visitOriginalSplitSibling", targets: targets, nonce: nonce, helper: helper,
                                         output: output, cohort: cohort, originalSpaces: originalSpaces, visit: (halfSpace, input))
                guard matchesSplitVisit(visit, nonce: nonce, pid: second.fixture.pid, birth: second.fixture.birth,
                                        numbers: [first.window.number, second.window.number], home: first.home,
                                        native: halfSpace, input: input) else { continue }
                for read in 0..<2 {
                    if read == 1 { try? await Task.sleep(for: .milliseconds(80)) }
                    guard !Task.isCancelled, input == NativeSelectionPermit.inputCounters() else { break }
                    let sample = presentedSibling(halfSpace, input: input)
                    presentedReads.append(sample)
                    guard sample["verified"] as? Bool == true else { break }
                }
                guard presentedReads.count == 2, presentedReads.last?["verified"] as? Bool == true else { continue }
                residual = true
            }
            if exitRoute != .confirmedPair {
                // Even when pairing never ran, the tile menu has already created a
                // half-window. Only an independently visible, exclusive fullscreen
                // source can receive the fixture's ordinary fullscreen toggle.
                guard originalTile != nil, pickerCancellation["operation"] as? String == "cancelPicker",
                      let cancellationStatus = pickerCancellation["status"] as? String,
                      ["BLOCKED", "ISSUED"].contains(cancellationStatus), (pickerCancellation["axError"] as? Int ?? 0) == 0,
                      cancelReturn?["returned"] as? Bool != true,
                      let observed = cg(first.window.number), observed.pid == first.fixture.pid, observed.visible,
                      let members = NPReadCatalogSpaceWindowNumbers(halfSpace) as? [UInt32],
                      members.filter({ $0 == first.window.number }).count == 1,
                      !targets.dropFirst().contains(where: { members.contains($0.window.number) }),
                      exitRoute.permitsUnpairedSourceExit(native: halfSpace, current: splitCurrentDesktop()?.id,
                          forward: NPReadWindowSpacesIncludingHidden(first.window.number) as? [UInt64],
                          frame: observed.frame, screen: screenBounds) else { continue }
            }
            var issued = false
            let ack = await ownerCommand(target, action: residual ? "exitSplitSibling" : "fullscreen", nonce: nonce,
                                         splitSource: residual ? first.window.number : nil, splitInput: splitHID, onIssued: { issued = true })
            if residual { residualAcknowledged = ack }
            let returned = await splitReturn(target)
            if target.window.number == first.window.number { sourceReturned = ack && returned["returned"] as? Bool == true }
            exitRequests.append(["number": target.window.number, "issued": issued, "acknowledged": ack,
                                 "remainingOriginalSibling": residual, "returnAfterRequest": returned])
        }
        let ordinary = await waitDesktop(first.home, seconds: 7)
        let sourceReturn = ordinary ? await splitReturn(first, afterExiting: halfSpace) : nil
        var ownerFocusCommandIssued = false, ownerFocusAcknowledged = false
        if !residualRequired || residualAcknowledged, sourceReturn?["returned"] as? Bool == true, originalOrdinaryHome(scopedInventory(), scope: scope, home: first.home),
           let inverse = NPReadCatalogSpaceWindowNumbers(first.home) as? [UInt32],
           inverse.filter({ $0 == first.window.number }).count == 1 {
            ownerFocusAcknowledged = await ownerCommand(first, action: "focus", nonce: nonce,
                                                       onIssued: { ownerFocusCommandIssued = true })
        }
        let returned = ownerFocusAcknowledged ? await waitForFocusedGroup(targets, in: feed, scope: scope, seconds: 9) : nil
        return ["status": paired && handedBack && returned != nil ? "PASS" :
                    (handedBack && pair["status"] as? String == "BLOCKED" && returned != nil ? "BLOCKED" : "FAIL"),
            "reason": residualRequired && !residualAcknowledged ? "remainingOriginalSiblingExitUnconfirmed" :
                (paired ? "nativeSplitViewMeasured" : pair["reason"] ?? "nativeSplitViewNotConfirmed"),
            "heldBeforeMenu": heldRows, "tile": tile, "pair": pair, "pickerCancellation": pickerCancellation, "nativeFullScreenSpace": halfSpace ?? 0,
            "exitRoute": exitRoute.rawValue, "sourceAfterPickerCancel": cancelReturn as Any? ?? NSNull(), "exitRequests": exitRequests, "remainingSiblingReadbacks": residualReads,
            "visitRemainingNativeSpace": visit, "presentedSiblingReadbacks": presentedReads,
            "residualRequired": residualRequired, "residualAcknowledged": residualAcknowledged,
            "inactiveWindowsHandedBack": handedBack, "sameNativeSpaceAndSplitGeometry": paired,
            "halfObservations": halfReadbacks, "companionReturnObservations": companionReturnReadbacks, "splitObservations": pairReadbacks,
            "originalPairConfirmed": originalPairConfirmed, "originalPairObservations": originalPairReadbacks, "lastPairReadback": lastPairReadback,
            "sourceReturnBeforeOwnerFocus": sourceReturn?["readbacks"] as? [[String: Any]] ?? [],
            "ownerFocusCommandIssued": ownerFocusCommandIssued, "ownerFocusCommandAcknowledged": ownerFocusAcknowledged,
            "nativeAutomaticFocusSelection": "NOT_PROVEN", "focusedGroupResumedAfterOwnerFocusCommand": returned != nil,
            "returnObservations": returned?.observations ?? []]
    }

    private static func nativeSpaceKind(_ id: UInt64) -> Int? {
        guard let targetDisplay, let rows = scopedInventory(), let display = displayRow(rows, display: targetDisplay.id),
              let spaces = display["Spaces"] as? [[String: Any]] else { return nil }
        let matches = spaces.filter { (($0["ManagedSpaceID"] ?? $0["id64"]) as? NSNumber)?.uint64Value == id }
        return matches.count == 1 ? (matches[0]["type"] as? NSNumber)?.intValue : nil
    }

    private static func adjacentOrdinary(to id: UInt64) -> (id: UInt64, forward: Bool)? {
        guard let targetDisplay, let inventory = scopedInventory(), let row = displayRow(inventory, display: targetDisplay.id),
              let spaces = row["Spaces"] as? [[String: Any]] else { return nil }
        func identifier(_ row: [String: Any]) -> UInt64? {
            (row["ManagedSpaceID"] as? NSNumber)?.uint64Value ?? (row["id64"] as? NSNumber)?.uint64Value
        }
        guard let index = spaces.firstIndex(where: { identifier($0) == id }) else { return nil }
        for direction in [1, -1] {
            let next = index + direction
            if spaces.indices.contains(next), (spaces[next]["type"] as? NSNumber)?.intValue == 0,
               let neighbor = identifier(spaces[next]), neighbor != id,
               targetDisplay.pair.map({ pair in
                   pair.count == 2 && pair[id] != nil && pair[neighbor] != nil &&
                   (spaces[index]["uuid"] as? String).flatMap(UUID.init(uuidString:)) == pair[id] &&
                   (spaces[next]["uuid"] as? String).flatMap(UUID.init(uuidString:)) == pair[neighbor]
               }) != false { return (neighbor, direction == 1) }
        }
        return nil
    }

    private static func exerciseRapidTakeover(final: Target, companions: [Target], nonce: UUID,
                                              panel: NSWindow, panels: DisplayPanels, owner: UUID, operatorInput: [UInt32]?, allowEntry: () -> Bool) async -> [String: Any] {
        func inventorySample() -> [String: Any] {
            let began = ProcessInfo.processInfo.systemUptime
            let ids = NPReadAllSpaceNumbers() as? [UInt64]
            let current = currentDesktop()
            return ["start": began, "end": ProcessInfo.processInfo.systemUptime,
                    "all": ids as Any? ?? NSNull(), "current": current?.id as Any? ?? NSNull(),
                    "currentType": current?.kind as Any? ?? NSNull()]
        }
        func fullScreenFlag() -> Bool? {
            guard let state = ownerState(final, nonce: nonce), let rows = state["windows"] as? [[String: Any]],
                  rows.count == 1, let row = rows.first, row["number"] as? UInt32 == final.window.number else { return nil }
            return row["fullScreen"] as? Bool
        }
        // Capture the same operands that decide entry. The global catalog and the
        // one-window forward read are different WindowServer calls.
        func entryRead() -> (physicalSpace: UInt64?, panelHidden: Bool, evidence: [String: Any]) {
            let start = ProcessInfo.processInfo.systemUptime
            let flag = fullScreenFlag()
            let current = currentDesktop()
            let surface = cg(final.window.number)
            let forward = NPReadWindowSpacesIncludingHidden(final.window.number) as? [UInt64]
            let reverse = current.flatMap { NPReadCatalogSpaceWindowNumbers($0.id) as? [UInt32] }
            let panelHidden = !panel.isVisible
            var rejected = [String]()
            if flag != true { rejected.append("ownerFullscreen") }
            if current?.kind != 4 || current?.id == final.home { rejected.append("currentFullscreen") }
            if surface?.pid != final.fixture.pid || surface?.visible != true { rejected.append("visibleOwnerCG") }
            if current == nil || forward != current.map({ [$0.id] }) { rejected.append("forwardMembership") }
            if reverse?.contains(final.window.number) != true { rejected.append("reverseMembership") }
            let physical = rejected.isEmpty ? current?.id : nil
            if !panelHidden { rejected.append("panelVisible") }
            let global = NPReadAllSpaceNumbers() as? [UInt64]
            let evidence: [String: Any] = ["start": start, "end": ProcessInfo.processInfo.systemUptime,
                "ownerFullscreen": flag as Any? ?? NSNull(), "current": current?.id as Any? ?? NSNull(),
                "currentType": current?.kind as Any? ?? NSNull(), "cgPID": surface?.pid as Any? ?? NSNull(),
                "cgVisible": surface?.visible as Any? ?? NSNull(), "windowForward": forward as Any? ?? NSNull(),
                "currentReverse": reverse as Any? ?? NSNull(), "global": global as Any? ?? NSNull(),
                "panelNumber": panel.windowNumber, "panelVisible": !panelHidden, "rejections": rejected]
            return (physical, panelHidden, evidence)
        }
        var proof: [String: Any] = ["ownerGeneration": owner.uuidString, "window": final.window.number,
            "pid": final.fixture.pid, "birth": final.fixture.birth, "home": final.home, "yielded": false,
            "returnedFromFullscreen": false]
        guard currentDesktop()?.id == final.home, fullScreenFlag() == false, allowEntry() else { return proof }
        proof["beforeFullscreenRequest"] = inventorySample()
        proof["requested"] = ProcessInfo.processInfo.systemUptime
        var issued = false
        let acknowledged = await ownerCommand(final, action: "fullscreen", nonce: nonce, operatorInput: operatorInput, wasFullscreen: false, onIssued: { issued = true })
        proof["entryIssued"] = issued; proof["entryAcknowledged"] = acknowledged
        guard issued else { return proof }
        let until = ContinuousClock.now.advanced(by: .seconds(6))
        var fullscreen: UInt64?
        var entrySamples = [[String: Any]]()
        while ContinuousClock.now < until {
            panels.update(screens: SystemScreens.geometry())
            let read = entryRead()
            entrySamples.append(read.evidence)
            if let id = read.physicalSpace, read.panelHidden { fullscreen = id; break }
            try? await Task.sleep(for: .milliseconds(80))
        }
        proof["entrySamples"] = entrySamples
        if let fullscreen, acknowledged {
            proof["fullscreen"] = fullscreen
            proof["afterFullscreenEntry"] = inventorySample()
            proof["entryObserved"] = ProcessInfo.processInfo.systemUptime
            let reads = await waitForState(companions, visible: [], focus: nil, seconds: 5, allAtHome: true)
            let finalEntry = entryRead()
            proof["entryAfterCompanionReturn"] = finalEntry.evidence
            if let reads, finalEntry.physicalSpace == fullscreen, finalEntry.panelHidden {
                proof["yielded"] = true; proof["homeDuringFullscreen"] = reads
            }
        }
        // On a partial entry, unwind only the positively identified original
        // owner window. The runner also keeps independent home and exit evidence.
        if fullScreenFlag() == true {
            proof["beforeFullscreenReturn"] = inventorySample()
            proof["returnRequested"] = ProcessInfo.processInfo.systemUptime
            let acknowledgedExit = await ownerCommand(final, action: "fullscreen", nonce: nonce, operatorInput: operatorInput, wasFullscreen: true)
            let home = await waitDesktop(final.home, seconds: 6)
            proof["returnAcknowledged"] = acknowledgedExit
            proof["afterFullscreenReturn"] = inventorySample()
            proof["returnedFromFullscreen"] = acknowledgedExit && home && fullScreenFlag() == false
        }
        proof["ended"] = ProcessInfo.processInfo.systemUptime
        return proof
    }

    private static func waitDesktop(_ id: UInt64, seconds: Double) async -> Bool {
        let until = ContinuousClock.now.advanced(by: .milliseconds(Int64(seconds * 1000)))
        var consecutive = 0
        while ContinuousClock.now < until {
            consecutive = currentDesktop()?.id == id ? consecutive + 1 : 0
            if consecutive == 2 { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private static func sendControlArrow(_ code: CGKeyCode) -> Bool {
        // Use the enabled native shortcut's actual modifiers. Some macOS
        // configurations reserve Control + Function + arrow; replacing those
        // flags with Control alone never enters the system action under test.
        var raw: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&raw) == noErr,
              let rows = raw?.takeRetainedValue() as? [[String: Any]],
              let modifiers = rows.compactMap({ row -> UInt32? in
                  guard row["kHISymbolicHotKeyEnabled"] as? Bool == true,
                        (row["kHISymbolicHotKeyCode"] as? NSNumber)?.uint16Value == code,
                        let flags = (row["kHISymbolicHotKeyModifiers"] as? NSNumber)?.uint32Value,
                        flags & ~UInt32(kEventKeyModifierFnMask) == UInt32(controlKey) else { return nil }
                  return flags
              }).first,
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return false }
        let flags: CGEventFlags = modifiers & UInt32(kEventKeyModifierFnMask) == 0 ? .maskControl : [.maskControl, .maskSecondaryFn]
        down.flags = flags; up.flags = flags
        down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
        return true
    }

    private static func sendEscape() {
        let source = CGEventSource(stateID: .privateState)
        CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)?.post(tap: .cghidEventTap)
    }

    private static func ownerFlag(_ target: Target, _ name: String) -> Bool {
        let path = URL(fileURLWithPath: target.fixture.directory).appendingPathComponent("state.json")
        guard let data = try? Data(contentsOf: path), let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let windows = state["windows"] as? [[String: Any]], windows.indices.contains(target.window.index),
              windows[target.window.index]["number"] as? UInt32 == target.window.number else { return false }
        return windows[target.window.index][name] as? Bool == true
    }

    private static func waitForFocusedGroup(_ targets: [Target], in feed: CurrentDesktopWindows, scope: StageGroupScope,
                                           seconds: Double, nativeFullScreenLayout: Bool = false,
                                           onTimeout: (([String: Any]) -> Void)? = nil) async
        -> (window: UInt32, observations: [[String: Any]])? {
        let until = ContinuousClock.now.advanced(by: .milliseconds(Int64(seconds * 1000)))
        let enrolled = Set(targets.map(\.key))
        var polls = 0, physicalReads = 0
        // Keep each last actual read tagged with its outer poll. A later desktop mismatch
        // does not erase the last AX result or imply that it was read again.
        var evidence: [String: Any]? = onTimeout == nil ? nil : [:]

        func observe() async -> (UInt32, [[String: Any]])? {
            feed.changed()
            guard let home = targets.first?.home else { return nil }
            let desktop = currentDesktop()
            evidence?["lastDesktopRead"] = ["poll": polls, "current": desktop?.id as Any? ?? NSNull(),
                                            "type": desktop?.kind as Any? ?? NSNull()]
            guard desktop?.id == home else { return nil }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let fixtureFront = front.map { pid in targets.contains { $0.fixture.pid == pid } }
            evidence?["lastFrontRead"] = ["poll": polls, "pid": front as Any? ?? NSNull(),
                                          "isFixturePID": fixtureFront as Any? ?? NSNull()]
            guard let pid = front, fixtureFront == true else { return nil }

            let app = AXUIElementCreateApplication(pid)
            let timeout = AXUIElementSetMessagingTimeout(app, 0.1)
            var focused: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focused)
            var number: UInt32?
            let target = error == .success ? focused.flatMap { element in
                targets.first { candidate in
                    guard candidate.fixture.pid == pid else { return false }
                    let read = NPReadAXWindowNumber(element)
                    number = read == 0 ? nil : read
                    return read == candidate.window.number
                }
            } : nil
            evidence?["lastAXRead"] = ["poll": polls, "pid": pid, "timeoutSetError": timeout.rawValue,
                                       "focusedWindowError": error.rawValue, "window": number as Any? ?? NSNull()]
            guard let target else { return nil }
            let group = feed.groups.groups(in: scope).first { $0.members.contains { $0.windowHint == target.key } }
            let members = group?.members.map(\.windowHint)
            let enrolledGroup = members.map { Set($0).isSubset(of: enrolled) }
            evidence?["lastGroupLookup"] = ["poll": polls, "focusedWindow": target.window.number,
                                            "id": group?.id.uuidString as Any? ?? NSNull(),
                                            "members": members?.map(\.number) as Any? ?? NSNull(),
                                            "enrolled": enrolledGroup as Any? ?? NSNull()]
            guard let group, let members, enrolledGroup == true else { return nil }

            var diagnostic: (([String: Any]) -> Void)?
            if onTimeout != nil {
                var consecutive = 0
                diagnostic = { row in
                    physicalReads += 1
                    consecutive = row["verified"] as? Bool == true ? consecutive + 1 : 0
                    evidence?["lastPhysicalRead"] = ["poll": polls, "groupID": group.id.uuidString,
                                                     "consecutive": consecutive, "read": row]
                }
            }
            var expected = targets
            var committedProof: (() -> (confirmed: Bool, evidence: [String: Any]))?
            if nativeFullScreenLayout {
                let navigation = NativeSidebarNavigation.shared
                let generation = navigation.generation, epoch = navigation.ownershipEpoch
                guard navigation.finishedActivity(for: generation), navigation.issue == nil,
                      group.members.first(where: { $0.id == group.selectedMember })?.windowHint == target.key,
                      let actual = await captureCurrentLayout(targets, minimizedReturn: nil),
                      let display = feed.snapshot?.displays.first(where: { $0.id == scope.display.uuidString }),
                      let committed = targetsForCommittedLayout(actual, group: group, scope: scope,
                          display: display, visible: Set(members.map(\.number))) else { return nil }
                expected = committed
                committedProof = {
                    let same = navigation.ownershipEpoch == epoch && navigation.generation == generation &&
                        navigation.finishedActivity(for: generation) && navigation.issue == nil &&
                        feed.groups.groups(in: scope).first(where: { $0.id == group.id }) == group
                    return (same, ["sameNativeReturnSelectionAndCommittedGroup": same])
                }
            }
            guard let readings = await waitForState(expected, visible: Set(members.map(\.number)), focus: target,
                seconds: 0.4, requiringStableFrames: nativeFullScreenLayout,
                additionalProof: committedProof, diagnostic: diagnostic) else { return nil }
            return (target.window.number, readings)
        }

        while ContinuousClock.now < until {
            if onTimeout != nil { polls += 1 }
            if let result = await observe() { return result }
            try? await Task.sleep(for: .milliseconds(80))
        }
        if let onTimeout, var evidence {
            evidence["polls"] = polls
            evidence["home"] = targets.first?.home as Any? ?? NSNull()
            evidence["physicalReads"] = physicalReads
            onTimeout(evidence)
        }
        return nil
    }

    static func targetsForCommittedLayout(_ targets: [Target], group: StageGroupDirectory.Group, scope: StageGroupScope,
                                          display: DisplayObservation, visible: Set<UInt32>) -> [Target]? {
        guard group.verifiedActive == true, group.needsReorganization != true, group.needsAutomaticLayout != true,
              group.nativeSpace == scope.nativeSpace, UUID(uuidString: display.id) == scope.display,
              let usable = display.usable, usable.geometry.isValid,
              display.frame.geometry.isValid,
              Set(group.members.map { $0.windowHint.number }) == visible,
              Set(group.members.map(\.windowHint)).count == group.members.count,
              Set(targets.map(\.key)).count == targets.count else { return nil }
        var result = targets
        for member in group.members {
            guard let layout = member.layout, layout.geometry.isValid,
                  let index = result.firstIndex(where: { $0.key == member.windowHint }) else { return nil }
            let frame = CGRect(x: display.frame.x + usable.x + layout.x * usable.width,
                               y: display.frame.y + usable.y + layout.y * usable.height,
                               width: layout.width * usable.width, height: layout.height * usable.height)
            let target = result[index]
            result[index] = .init(fixture: target.fixture, window: target.window, frame: frame, home: target.home)
        }
        return result
    }

    private static func targetsAtReadback(_ targets: [Target], observations: [[String: Any]]) -> [Target]? {
        guard observations.count == 2, let rows = observations.last?["windows"] as? [[String: Any]],
              rows.count == targets.count else { return nil }
        var result = [Target]()
        for (target, row) in zip(targets, rows) {
            guard row["number"] as? UInt32 == target.window.number,
                  row["pid"] as? Int32 == target.fixture.pid, let f = row["frame"] as? [Double], f.count == 4 else {
                return nil
            }
            result.append(.init(fixture: target.fixture, window: target.window,
                                frame: .init(x: f[0], y: f[1], width: f[2], height: f[3]), home: target.home))
        }
        return result
    }

    nonisolated static func currentLayoutTargets(_ targets: [Target], first: [WindowPhysicalRead], second: [WindowPhysicalRead]) -> [Target]? {
        guard !targets.isEmpty, first.count == targets.count, second.count == targets.count,
              Set(targets.map(\.key)).count == targets.count else { return nil }
        var result = [Target]()
        for (index, target) in targets.enumerated() {
            let a = first[index], b = second[index]
            let expected = URL(fileURLWithPath: target.fixture.executable).resolvingSymlinksInPath()
            guard a.birth == target.fixture.birth, b.birth == a.birth,
                  a.executable == expected, b.executable == expected,
                  a.expectedExecutable == expected, b.expectedExecutable == expected,
                  let x = a.observed, let y = b.observed, x.pid == target.fixture.pid, y.pid == x.pid,
                  x.frame == y.frame, x.visible == y.visible,
                  a.minimizedReturnInventory == b.minimizedReturnInventory,
                  a.minimizedReturnInventory == nil || (!x.visible && a.membership == [target.home]),
                  [x.frame.minX, x.frame.minY, x.frame.width, x.frame.height].allSatisfy(\.isFinite),
                  x.frame.width > 0, x.frame.height > 0,
                  let spaces = a.membership, spaces.count == 1, spaces[0] > 0, b.membership == spaces,
                  a.reverseMembership?.filter({ $0 == target.window.number }).count == 1,
                  b.reverseMembership?.filter({ $0 == target.window.number }).count == 1 else { return nil }
            result.append(.init(fixture: target.fixture, window: target.window, frame: y.frame, home: target.home))
        }
        return result
    }

    /// A missing CG description is usable only for the same original receiver
    /// saved before yellow, positively minimized on its unchanged ordinary home.
    static func minimizedShutdownReading(_ read: [String: Any], target: Target) -> WindowPhysicalRead? {
        let expected = URL(fileURLWithPath: target.fixture.executable).resolvingSymlinksInPath()
        guard permitsFailedYellowRestore(read, target: target.key, home: target.home),
              let birth = read["observedBirth"] as? UInt64, let path = read["observedExecutable"] as? String, path == expected.path,
              let pid = read["retainedPID"] as? Int32, pid == target.fixture.pid,
              read["retainedNumberBefore"] as? UInt32 == target.window.number,
              read["retainedNumberAfter"] as? UInt32 == target.window.number,
              read["ordinaryHomeBefore"] as? Bool == true, read["ordinaryHomeAfter"] as? Bool == true,
              let inventory = read["completeSpacesBefore"] as? [UInt64], !inventory.isEmpty,
              inventory.allSatisfy({ $0 > 0 }), Set(inventory).count == inventory.count, inventory.contains(target.home),
              read["completeSpacesAfter"] as? [UInt64] == inventory,
              let forward = read["forward"] as? [UInt64], let reverse = read["homeReverse"] as? [UInt32],
              reverse.filter({ $0 == target.window.number }).count == 1,
              let frame = read["axFrame"] as? [Double], frame.count == 4,
              frame.allSatisfy(\.isFinite), frame[2] > 0, frame[3] > 0 else { return nil }
        let absent = read["descriptionCount"] as? Int == 0
        let matchingCG = read["descriptionCount"] as? Int == 1 && read["descriptionNumberMatches"] as? Bool == true &&
            read["descriptionPID"] as? Int32 == target.fixture.pid && read["layer"] as? Int == 0 && read["frame"] as? [Double] == frame
        guard absent || matchingCG else { return nil }
        return .init(birth: birth, executable: URL(fileURLWithPath: path), expectedExecutable: expected,
            observed: (pid: pid, frame: .init(x: frame[0], y: frame[1], width: frame[2], height: frame[3]), visible: false),
            membership: forward, reverseMembership: reverse, minimizedReturnInventory: inventory)
    }

    private static func readShutdownState(_ targets: [Target], minimizedReturn: FailedFixtureYellow?) async -> PhysicalStateRead {
        let job = Task.detached(priority: .userInitiated) { readPhysicalState(targets, focus: nil) }
        var sample = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
        if !Task.isCancelled, let arm = minimizedReturn, let index = targets.firstIndex(where: { $0.key == arm.target }),
           index < sample.windows.count, sample.windows[index].observed?.visible != true,
           let original = minimizedShutdownReading(shutdownDiagnostic(targets[index], cohort: nil, original: arm.receiver,
                                                                      scope: arm.scope), target: targets[index]) {
            sample.windows[index] = original
            sample.end = ProcessInfo.processInfo.systemUptime
        }
        return sample
    }

    private static func captureCurrentLayout(_ targets: [Target], minimizedReturn: FailedFixtureYellow?) async -> [Target]? {
        let first = await readShutdownState(targets, minimizedReturn: minimizedReturn)
        do { try await Task.sleep(for: .milliseconds(60)) } catch { return nil }
        guard !Task.isCancelled else { return nil }
        let second = await readShutdownState(targets, minimizedReturn: minimizedReturn)
        return currentLayoutTargets(targets, first: first.windows, second: second.windows)
    }

    /// These synchronous WindowServer and AX reads must not occupy the UI actor
    /// whose real navigation and freshness checks this acceptance is measuring.
    /// Only immutable values leave this task; AX objects stay in the reader.
    nonisolated private static func readPhysicalState(_ targets: [Target], focus: Target?) -> PhysicalStateRead {
        let start = ProcessInfo.processInfo.systemUptime
        var windows = [WindowPhysicalRead]()
        for target in targets {
            if Task.isCancelled { break }
            let image = try? NearpaneCore.OrdinaryProcessImage.read(target.fixture.pid)
            let expected = URL(fileURLWithPath: target.fixture.executable).resolvingSymlinksInPath()
            let observed = cg(target.window.number)
            let membership = NPReadWindowSpacesIncludingHidden(target.window.number) as? [UInt64]
            let reverse: [UInt32]?
            if let membership, membership.count == 1, let space = membership.first {
                reverse = NPReadCatalogSpaceWindowNumbers(space) as? [UInt32]
            } else { reverse = nil }
            windows.append(.init(birth: image?.launch, executable: image?.executable, expectedExecutable: expected,
                observed: observed, membership: membership, reverseMembership: reverse))
        }
        var rootTimeoutError: Int32?, focusedWindowError: Int32?, focusedTimeoutError: Int32?
        var focusedElementTypeConfirmed = false
        var focusedNumber: UInt32?
        if let focus, !Task.isCancelled {
            let app = AXUIElementCreateApplication(focus.fixture.pid)
            let timeout = AXUIElementSetMessagingTimeout(app, 0.1)
            rootTimeoutError = timeout.rawValue
            if timeout == .success {
                var raw: CFTypeRef?
                let error = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &raw)
                focusedWindowError = error.rawValue
                if error == .success, let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() {
                    focusedElementTypeConfirmed = true
                    let focused = raw as! AXUIElement
                    let timeout = AXUIElementSetMessagingTimeout(focused, 0.1)
                    focusedTimeoutError = timeout.rawValue
                    if timeout == .success { focusedNumber = NPReadAXWindowNumber(focused) }
                }
            }
        }
        return .init(start: start, end: ProcessInfo.processInfo.systemUptime, windows: windows,
            rootTimeoutError: rootTimeoutError, focusedWindowError: focusedWindowError,
            focusedTimeoutError: focusedTimeoutError, focusedElementTypeConfirmed: focusedElementTypeConfirmed,
            focusedNumber: focusedNumber)
    }

    private static func waitForState(_ targets: [Target], visible: Set<UInt32>?, focus: Target?, seconds: Double,
                                     allAtHome: Bool = false, preservingFrames: Bool = true,
                                     requiringStableFrames: Bool = false,
                                     minimizedReturn: FailedFixtureYellow? = nil,
                                     additionalProof: (() -> (confirmed: Bool, evidence: [String: Any]))? = nil,
                                     diagnostic: (([String: Any]) -> Void)? = nil) async -> [[String: Any]]? {
        let until = ContinuousClock.now.advanced(by: .milliseconds(Int64(seconds * 1000)))
        var consecutive = [[String: Any]]()
        var previousFrames: [CGRect]?
        var previousMinimizedInventories: [[UInt64]?]?
        while ContinuousClock.now < until {
            guard !Task.isCancelled else { return nil }
            let frontBefore = focus == nil ? nil : NSWorkspace.shared.frontmostApplication?.processIdentifier
            let sample: PhysicalStateRead
            if let minimizedReturn, allAtHome, focus == nil {
                sample = await readShutdownState(targets, minimizedReturn: minimizedReturn)
            } else {
                let job = Task.detached(priority: .userInitiated) { readPhysicalState(targets, focus: focus) }
                sample = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            }
            let received = ProcessInfo.processInfo.systemUptime
            let front = focus == nil ? nil : NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard !Task.isCancelled else { return nil }
            var valid = sample.windows.count == targets.count
            var observations = [[String: Any]]()
            for (target, reading) in zip(targets, sample.windows) {
                let number = target.window.number
                guard reading.birth == target.fixture.birth, reading.executable == reading.expectedExecutable else {
                    observations.append(["number": number, "pid": target.fixture.pid, "failure": "processIdentityUnavailableOrChanged"])
                    valid = false; continue
                }
                guard let observed = reading.observed, observed.pid == target.fixture.pid else {
                    observations.append(["number": number, "pid": target.fixture.pid, "failure": "physicalWindowUnavailableOrChanged"])
                    valid = false; continue
                }
                guard let membership = reading.membership, membership.count == 1,
                      let space = membership.first else {
                    observations.append(["number": number, "pid": target.fixture.pid, "failure": "singleMembershipUnavailable"])
                    valid = false; continue
                }
                guard let members = reading.reverseMembership, members.filter({ $0 == number }).count == 1 else {
                    observations.append(["number": number, "pid": target.fixture.pid, "space": space, "failure": "reverseMembershipUnconfirmed"])
                    valid = false; continue
                }
                let shouldShow = visible?.contains(number)
                let matchingFrame = abs(observed.frame.minX - target.frame.minX) <= 1 && abs(observed.frame.minY - target.frame.minY) <= 1 &&
                    abs(observed.frame.width - target.frame.width) <= 1 && abs(observed.frame.height - target.frame.height) <= 1
                let minimizedAtHome = reading.minimizedReturnInventory != nil && minimizedReturn?.target == target.key && allAtHome && focus == nil
                let onScreenMatches = minimizedAtHome ? !observed.visible : (shouldShow.map { $0 == observed.visible } ?? true)
                let expectedAtHome = allAtHome || shouldShow == true
                valid = valid && onScreenMatches && (expectedAtHome ? space == target.home : space != target.home) &&
                    (!preservingFrames || matchingFrame)
                observations.append(["number": number, "pid": target.fixture.pid, "space": space,
                    "home": target.home, "homeRequired": expectedAtHome, "onScreen": observed.visible,
                    "visibilityMatched": onScreenMatches, "framePreserved": matchingFrame, "frameRequired": preservingFrames,
                    "frame": [Double(observed.frame.minX), Double(observed.frame.minY), Double(observed.frame.width), Double(observed.frame.height)]])
                if minimizedAtHome, let inventory = reading.minimizedReturnInventory {
                    observations[observations.count - 1]["returnState"] = "originalNativeMinimizedAtHome"
                    observations[observations.count - 1]["sameRetainedReceiver"] = true
                    observations[observations.count - 1]["minimized"] = true
                    observations[observations.count - 1]["completeSpaces"] = inventory
                }
            }
            var focusRead: [String: Any] = ["required": focus != nil]
            if let focus {
                let confirmed = frontBefore == front && front == focus.fixture.pid &&
                    sample.rootTimeoutError == AXError.success.rawValue && sample.focusedWindowError == AXError.success.rawValue &&
                    sample.focusedElementTypeConfirmed && sample.focusedTimeoutError == AXError.success.rawValue &&
                    sample.focusedNumber == focus.window.number
                focusRead = ["required": true, "expectedPID": focus.fixture.pid, "expectedWindow": focus.window.number,
                    "frontPIDBefore": frontBefore ?? -1, "frontPID": front ?? -1,
                    "frontUnchanged": frontBefore == front, "focusedWindow": sample.focusedNumber ?? 0,
                    "rootTimeoutSetError": sample.rootTimeoutError as Any? ?? NSNull(),
                    "focusedWindowRead": sample.focusedWindowError as Any? ?? NSNull(),
                    "focusedElementTypeConfirmed": sample.focusedElementTypeConfirmed,
                    "focusedTimeoutSetError": sample.focusedTimeoutError as Any? ?? NSNull(), "verified": confirmed]
                valid = valid && confirmed
            }
            var row: [String: Any] = ["uptime": received, "windows": observations, "focus": focusRead,
                                      "readStart": sample.start, "readEnd": sample.end, "received": received]
            if let proof = additionalProof?() {
                valid = valid && proof.confirmed
                row["additionalProof"] = proof.evidence
            }
            if let diagnostic { var item = row; item["verified"] = valid; diagnostic(item) }
            if valid {
                let frames = sample.windows.compactMap { $0.observed?.frame }
                let minimizedInventories = sample.windows.map(\.minimizedReturnInventory)
                if requiringStableFrames || minimizedInventories.contains(where: { $0 != nil }), previousFrames != frames { consecutive.removeAll() }
                if let previousMinimizedInventories, previousMinimizedInventories != minimizedInventories { consecutive.removeAll() }
                previousFrames = frames
                previousMinimizedInventories = minimizedInventories
                consecutive.append(row)
                if consecutive.count == 2 { return consecutive }
            } else { consecutive.removeAll(); previousFrames = nil; previousMinimizedInventories = nil }
            try? await Task.sleep(for: .milliseconds(60))
        }
        return nil
    }

    static func originalOrdinaryHome(_ rows: [[String: Any]]?, scope: StageGroupScope, home: UInt64) -> Bool {
        guard home > 0, let rows, let row = displayRow(rows, display: scope.display),
              let current = row["Current Space"] as? [String: Any], current["id64"] as? UInt64 == home,
              current["type"] as? Int == 0, let spaces = row["Spaces"] as? [[String: Any]] else { return false }
        let matching = spaces.filter { $0["id64"] as? UInt64 == home }
        guard matching.count == 1, let original = matching.first, original["type"] as? Int == 0,
              (original["uuid"] as? String).flatMap(UUID.init(uuidString:)) == scope.nativeSpace else { return false }
        if let declared = current["uuid"] {
            return (declared as? String).flatMap(UUID.init(uuidString:)) == scope.nativeSpace
        }
        return true
    }

    private static func observeReturnedPanel(_ panel: NSWindow, number: UInt32, controller: EdgeWindowController, panels: DisplayPanels,
                                             modules: EmbeddedModules, feed: CurrentDesktopWindows, display: String, home: UInt64,
                                             scope: StageGroupScope, returnedAt: Double, deadline: Double) async throws -> [String: Any] {
        var proof: [String: Any] = ["physicalReturnUptime": returnedAt, "deadlineUptime": deadline, "originalPanel": number]
        repeat {
            let sameHome = originalOrdinaryHome(scopedInventory(), scope: scope, home: home)
            let sample = feed.snapshot
            let samePanel = controller.window === panel && UInt32(exactly: panel.windowNumber) == number
            let onScreen = samePanel && panel.isVisible && visibleOriginalPanel(number, pid: getpid())
            let dispatch = panels.stageDisposition == .ordinary && panels.windowDispatchEligible &&
                NativeSidebarNavigation.shared.dispatchAvailable && modules.workRect?.permitsStageEngine(on: display) == true
            let sampled = ProcessInfo.processInfo.systemUptime
            let currentFeed = sample?.nativeIsFresh(now: .now, uptime: sampled) == true && sample?.native?.catalogComplete == true &&
                sample.flatMap { lifecycleScope(displayID: display, home: home, scopes: $0.scopes) } == scope
            let ready = sampled < deadline && sameHome && onScreen && dispatch && currentFeed
            proof["lastSampleUptime"] = sampled
            proof["physicalReturnToPanelSampleMS"] = (sampled - returnedAt) * 1000
            proof["originalHome"] = sameHome
            proof["samePanel"] = samePanel
            proof["panelVisible"] = panel.isVisible
            proof["panelOnScreen"] = onScreen
            proof["ordinaryDispatch"] = dispatch
            proof["currentFeed"] = currentFeed
            proof["panelReady"] = ready
            if ready || sampled >= deadline || Task.isCancelled { break }
            try await Task.sleep(for: .milliseconds(60))
        } while true
        return proof
    }

    private static func visibleOriginalPanel(_ number: UInt32, pid: pid_t) -> Bool {
        var original = number
        guard let rows = NPReadVisibleWindowDescriptions(&original, 1) as? [[String: Any]], rows.count == 1,
              let row = rows.first, row[kCGWindowNumber as String] as? UInt32 == number,
              row[kCGWindowOwnerPID as String] as? pid_t == pid, let alpha = row[kCGWindowAlpha as String] as? Double,
              alpha.isFinite, alpha > 0, let raw = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: raw), !frame.isEmpty, !frame.isInfinite else { return false }
        return true
    }

    private static func readOrPressR4Externally(_ ids: Set<String>, panel: NSWindow, helper: String,
                                         configuration: URL, config: Configuration,
                                         targets: [Target], output: URL, cohort: SignedStageProductCohort?, buttonDeadline: Double? = nil,
                                         sidebarObservation: [String: Any]? = nil) async -> [String: Any] {
        guard let first = targets.first, panel.isVisible, let number = UInt32(exactly: panel.windowNumber), number > 0,
              let host = try? NearpaneCore.OrdinaryProcessImage.read(getpid()) else {
            return ["status": "BLOCKED", "issued": false, "reason": "parentPanelIdentityUnavailable"]
        }
        var kit = URL(fileURLWithPath: first.fixture.executable).resolvingSymlinksInPath()
        for _ in 0..<4 { kit.deleteLastPathComponent() }
        let binary = URL(fileURLWithPath: helper).resolvingSymlinksInPath()
        let expected = kit.appendingPathComponent("Controller.app/Contents/MacOS/Controller").resolvingSymlinksInPath()
        guard cohort.map({ $0.permitsHelper(helper) }) ?? (binary.path == expected.path) else {
            return ["status": "BLOCKED", "issued": false, "reason": "fixtureScopedControllerRequired"]
        }
        let companionControl = ids.count == 1 && ids.first?.hasPrefix("task-board-toggle-") == true
        let stem = (sidebarObservation == nil ? (companionControl ? "companion-press-" : "r4-press-") : "r4-sidebar-") + UUID().uuidString.lowercased()
        let requestURL = output.appendingPathComponent(stem + ".request.json")
        let resultURL = output.appendingPathComponent(stem + ".result.json")
        let configurationPath = configuration.resolvingSymlinksInPath().path
        var request: [String: Any] = ["schema": 1, "nonce": config.nonce.uuidString.lowercased(),
            "configuration": configurationPath, "result": resultURL.path,
            "host": ["pid": getpid(), "birth": host.launch, "executable": host.executable.path,
                     "device": UInt64(truncatingIfNeeded: host.device), "inode": UInt64(host.inode), "number": number],
            "identifiers": ids.sorted()]
        if let buttonDeadline { request["buttonDeadlineUptime"] = buttonDeadline }
        if let sidebarObservation { request["sidebarObservation"] = sidebarObservation }
        let child = Process(); child.executableURL = binary
        child.arguments = [sidebarObservation == nil ? "--press-r4" : "--observe-r4-sidebar", requestURL.path, configurationPath]
        let logURL = output.appendingPathComponent(stem + ".log"), errorURL = output.appendingPathComponent(stem + ".stderr.log")
        _ = FileManager.default.createFile(atPath: logURL.path, contents: Data())
        _ = FileManager.default.createFile(atPath: errorURL.path, contents: Data())
        let log = try? FileHandle(forWritingTo: logURL), error = try? FileHandle(forWritingTo: errorURL)
        child.standardOutput = log ?? FileHandle.nullDevice; child.standardError = error ?? FileHandle.nullDevice
        defer { try? log?.close(); try? error?.close() }
        var launched = false
        do {
            try JSONSerialization.data(withJSONObject: request, options: [.sortedKeys]).write(to: requestURL, options: .withoutOverwriting)
            guard cohort?.permitsHelper(helper) != false else { throw Failure(reason: "signedControllerChanged") }
            try child.run(); launched = true
            let until = ContinuousClock.now.advanced(by: .seconds(12))
            while child.isRunning, ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(40)) }
            guard !child.isRunning else {
                child.terminate()
                return ["status": "UNKNOWN", "reason": "externalR4PressTimedOut", "request": requestURL.lastPathComponent]
            }
            guard let data = try? Data(contentsOf: resultURL),
                  var result = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (result["nonce"] as? String).flatMap(UUID.init(uuidString:)) == config.nonce else {
                return ["status": "UNKNOWN", "reason": "externalR4PressReceiptUnavailable", "request": requestURL.lastPathComponent]
            }
            result["processExit"] = child.terminationStatus; result["receipt"] = resultURL.lastPathComponent
            if child.terminationReason != .exit || child.terminationStatus != 0 { result["status"] = "UNKNOWN" }
            return result
        } catch {
            if child.isRunning { child.terminate() }
            var result: [String: Any] = ["status": launched ? "UNKNOWN" : "BLOCKED", "reason": "externalR4PressFailed",
                                         "detail": String(describing: error), "request": requestURL.lastPathComponent]
            if !launched { result["issued"] = false }
            return result
        }
    }

    private typealias ButtonSearch = (button: (any NSAccessibilityProtocol)?, diagnostic: [String: Any]?)

    private static func waitButton(_ ids: Set<String>, panel: NSWindow?, deadline: Double?) async -> ButtonSearch {
        guard let panel else { return (nil, nil) }
        let until = min(ProcessInfo.processInfo.systemUptime + 5, deadline ?? .infinity)
        var last: ButtonSearch = (nil, nil)
        while ProcessInfo.processInfo.systemUptime < until {
            last = button(ids, panel: panel)
            if last.button != nil { return last }
            try? await Task.sleep(for: .milliseconds(80))
        }
        return last
    }
    private static func button(_ ids: Set<String>, panel: NSWindow) -> ButtonSearch {
        guard panel.isVisible else {
            return (nil, ["panelVisible": false, "expectedIDs": ids.sorted()])
        }
        var queue: [AnyObject] = [panel], visited = Set<ObjectIdentifier>()
        var matches = [any NSAccessibilityProtocol]()
        var rows = [[String: Any]](), nonProtocol = [String: Int](), protocolCount = 0, complete = true
        while let object = queue.popLast() {
            guard visited.insert(ObjectIdentifier(object)).inserted else { continue }
            guard visited.count <= 1024 else { complete = false; break }
            let type = String(reflecting: Swift.type(of: object))
            guard let node = object as? any NSAccessibilityProtocol else {
                nonProtocol[type, default: 0] += 1; continue
            }
            protocolCount += 1
            let role = node.accessibilityRole(), id = node.accessibilityIdentifier(), owner = node.accessibilityWindow()
            let frame = node.accessibilityFrame(), enabled = node.isAccessibilityEnabled()
            let sameWindow = owner as? NSWindow === panel, intersects = panel.frame.intersects(frame)
            if role == .button, enabled, ids.contains(id ?? ""), sameWindow, intersects { matches.append(node) }
            let children = node.accessibilityChildren() ?? []
            if rows.count < 128 {
                rows.append(["class": type, "role": role?.rawValue ?? "nil", "identifier": id ?? "nil",
                    "enabled": enabled, "windowClass": owner.map { String(reflecting: Swift.type(of: $0)) } ?? "nil",
                    "samePanelWindow": sameWindow, "frame": NSStringFromRect(frame), "intersectsPanel": intersects,
                    "children": children.count])
            }
            guard children.count <= 128 else { complete = false; break }
            queue.append(contentsOf: children.map { $0 as AnyObject })
        }
        let diagnostic: [String: Any] = ["panelVisible": panel.isVisible, "panelNumber": panel.windowNumber,
            "panelFrame": NSStringFromRect(panel.frame), "expectedIDs": ids.sorted(), "visited": visited.count,
            "protocolNodes": protocolCount, "nonProtocolClasses": nonProtocol, "completeTraversal": complete,
            "matchingButtons": matches.count, "nodes": rows]
        guard complete else { return (nil, diagnostic) }
        // Prefer the group selector when a member and its group both have an input.
        if let group = matches.first(where: { ($0.accessibilityIdentifier() ?? "").hasPrefix("stage-group-select:") }) { return (group, diagnostic) }
        return (matches.count == 1 ? matches[0] : nil, diagnostic)
    }

    private static func ownerState(_ target: Target, nonce: UUID) -> [String: Any]? {
        let path = URL(fileURLWithPath: target.fixture.directory).appendingPathComponent("state.json")
        guard let data = try? Data(contentsOf: path), let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (value["nonce"] as? String).flatMap(UUID.init(uuidString:)) == nonce,
              value["pid"] as? Int32 == target.fixture.pid, value["birth"] as? UInt64 == target.fixture.birth else { return nil }
        return value
    }

    private static func waitForCreatedWindow(_ owner: Target, nonce: UUID, after sequence: Int,
                                             excluding originalNumbers: Set<UInt32>) async -> Target? {
        let until = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < until {
            if let state = ownerState(owner, nonce: nonce), let createdSequence = state["lastCreatedSequence"] as? Int,
               createdSequence > sequence, state["commandSequence"] as? Int == createdSequence,
               state["lastCreatedIndex"] as? Int == 2, let rows = state["windows"] as? [[String: Any]], rows.count == 3,
               let row = rows.first(where: { $0["index"] as? Int == 2 }), let number = row["number"] as? UInt32,
               number > 0, !originalNumbers.contains(number),
               let image = try? NearpaneCore.OrdinaryProcessImage.read(owner.fixture.pid), image.launch == owner.fixture.birth,
               image.executable == URL(fileURLWithPath: owner.fixture.executable).resolvingSymlinksInPath(),
               let observed = cg(number), observed.pid == owner.fixture.pid {
                return .init(fixture: owner.fixture, window: .init(index: 2, number: number), frame: observed.frame, home: owner.home)
            }
            try? await Task.sleep(for: .milliseconds(60))
        }
        return nil
    }

    /// Interpret the existing two physical readbacks; no model Space or action
    /// acknowledgement can stand in for the actual per-window membership.
    private static func hiddenSpace(in observations: [[String: Any]], for target: Target) -> UInt64? {
        guard observations.count == 2 else { return nil }
        var result: UInt64?
        for observation in observations {
            guard let windows = observation["windows"] as? [[String: Any]],
                  let row = windows.first(where: { $0["number"] as? UInt32 == target.window.number }),
                  row["pid"] as? Int32 == target.fixture.pid, row["home"] as? UInt64 == target.home,
                  row["onScreen"] as? Bool == false, row["framePreserved"] as? Bool == true,
                  let space = row["space"] as? UInt64, space > 0, space != target.home,
                  result == nil || result == space else { return nil }
            result = space
        }
        return result
    }

    private static func waitForColdHeldPicture(_ target: Target, in feed: CurrentDesktopWindows, scope: StageGroupScope,
                                               gallery: DesktopWindowGallery, seconds: Double) async
        -> (image: CGImage, departure: UUID, member: UUID)? {
        let until = ContinuousClock.now.advanced(by: .milliseconds(Int64(seconds * 1000)))
        while ContinuousClock.now < until {
            feed.changed()
            if let sample = feed.snapshot, sample.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime),
               let held = feed.stageEngine.heldGroups.first(where: { $0.scope == scope && $0.count == 1 && $0.state.window == target.key }),
               let departure = held.departure, departure.members.count == 1,
               let member = departure.members.first, member.before.window == target.key,
               let image = gallery.heldImage(member, departure: departure, snapshot: sample, permitted: true,
                    confirmOwner: { feed.stageEngine.confirmsPicture(member, group: held) }), image.width > 0, image.height > 0 {
                return (image, departure.id, member.id)
            }
            try? await Task.sleep(for: .milliseconds(60))
        }
        return nil
    }

    private static func waitForLifecyclePicture(_ target: Target, in feed: CurrentDesktopWindows, scope: StageGroupScope,
                                                gallery: DesktopWindowGallery, seconds: Double) async
        -> (group: UUID, target: DesktopWindowTarget, sequence: UInt64, width: Int, height: Int)? {
        let until = ContinuousClock.now.advanced(by: .milliseconds(Int64(seconds * 1000)))
        while ContinuousClock.now < until {
            feed.changed()
            if let sample = feed.snapshot, sample.native?.catalogComplete == true,
               sample.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime),
               let row = sample.windows.first(where: { $0.metadata?.pid == target.fixture.pid &&
                   $0.metadata?.number == target.window.number && $0.metadata?.launchMicroseconds == target.fixture.birth }),
               let picture = DesktopWindowTarget.preview(row, in: sample),
               let group = feed.groups.groups(in: scope).first(where: { $0.members.count == 1 && $0.members.first?.windowHint == target.key }),
               gallery.frameSequence(for: picture) > 0,
               let image = gallery.image(for: picture, permitted: true), image.width > 0, image.height > 0 {
                return (group.id, picture, gallery.frameSequence(for: picture), image.width, image.height)
            }
            try? await Task.sleep(for: .milliseconds(80))
        }
        return nil
    }

    private static func waitForLifecycleAbsence(_ target: Target, processExit: Bool, seconds: Double) async -> [[String: Any]]? {
        let until = ContinuousClock.now.advanced(by: .milliseconds(Int64(seconds * 1000)))
        var consecutive = [[String: Any]]()
        while ContinuousClock.now < until {
            var observation: [String: Any] = ["uptime": ProcessInfo.processInfo.systemUptime,
                "pid": target.fixture.pid, "birth": target.fixture.birth, "number": target.window.number]
            let image = try? NearpaneCore.OrdinaryProcessImage.read(target.fixture.pid)
            let sameOwner = image?.launch == target.fixture.birth &&
                image?.executable == URL(fileURLWithPath: target.fixture.executable).resolvingSymlinksInPath()
            var ownerExited = image.map { $0.launch != target.fixture.birth } ?? false
            if !ownerExited {
                errno = 0
                ownerExited = kill(target.fixture.pid, 0) == -1 && errno == ESRCH
            }
            let cgPresence = NPReadWindowNumberPresence(target.window.number)
            observation["cgPresence"] = cgPresence
            observation["originalOwnerGenerationExited"] = ownerExited
            var completeAXAbsence = false
            if !processExit && sameOwner && !ownerExited {
                let app = AXUIElementCreateApplication(target.fixture.pid)
                let timeout = AXUIElementSetMessagingTimeout(app, 0.1)
                observation["axWindowsTimeoutResult"] = timeout.rawValue
                var value: CFTypeRef?
                let error = timeout == .success ? AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) : timeout
                observation["axWindowsRead"] = error.rawValue
                if error == .success, let windows = value as? [AXUIElement], windows.count <= 16 {
                    var numbers = [UInt32](), complete = true
                    for window in windows {
                        var pid: pid_t = 0
                        let number = NPReadAXWindowNumber(window)
                        if AXUIElementGetPid(window, &pid) != .success || pid != target.fixture.pid || number == 0 {
                            complete = false; break
                        }
                        numbers.append(number)
                    }
                    observation["axWindowNumbers"] = numbers
                    observation["axWindowsComplete"] = complete
                    let ownerAfterAX = try? NearpaneCore.OrdinaryProcessImage.read(target.fixture.pid)
                    observation["ownerUnchangedAfterAX"] = ownerAfterAX != nil && ownerAfterAX == image
                    completeAXAbsence = complete && ownerAfterAX != nil && ownerAfterAX == image &&
                        Set(numbers).count == numbers.count && !numbers.contains(target.window.number)
                }
            }
            // After positive process-generation exit, the original AX server
            // no longer exists. An AX timeout alone is never disappearance.
            observation["axAbsenceBasis"] = processExit ? "originalOwnerGenerationExited" : "completeLiveOwnerAXWindows"
            observation["axWindowAbsentInCompleteRead"] = completeAXAbsence
            let valid = cgPresence == 0 && (processExit ? ownerExited : sameOwner && !ownerExited && completeAXAbsence)
            if valid {
                consecutive.append(observation)
                if consecutive.count == 2 { return consecutive }
            } else { consecutive.removeAll() }
            try? await Task.sleep(for: .milliseconds(80))
        }
        return nil
    }

    private static func waitForLifecycleRetirement(_ target: Target, picture: DesktopWindowTarget?, in feed: CurrentDesktopWindows,
                                                   scope: StageGroupScope, gallery: DesktopWindowGallery,
                                                   seconds: Double) async -> [[String: Any]]? {
        let until = ContinuousClock.now.advanced(by: .milliseconds(Int64(seconds * 1000)))
        let key = DesktopWindowKey(pid: target.fixture.pid, birth: target.fixture.birth, number: target.window.number)
        var consecutive = [[String: Any]]()
        while ContinuousClock.now < until {
            guard let sample = await feed.readAfterAction(), sample.native?.catalogComplete == true,
                  sample.native?.windowLimitReached == false, sample.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) else {
                consecutive.removeAll(); try? await Task.sleep(for: .milliseconds(80)); continue
            }
            let catalogGone = !sample.windows.contains { $0.metadata?.pid == target.fixture.pid &&
                $0.metadata?.number == target.window.number && $0.metadata?.launchMicroseconds == target.fixture.birth }
            let groupGone = !feed.groups.groups(in: scope).contains { $0.members.contains { $0.windowHint == target.key } }
            let heldGone = !feed.stageEngine.heldGroups.contains { $0.state.window == target.key ||
                $0.departure?.members.contains(where: { $0.before.window == target.key }) == true }
            let lifetimeGone = feed.lifetime(of: key) == nil && feed.groupLifetime(of: key) == nil
            let thumbnailGone = picture.map { gallery.frameSequence(for: $0) == 0 &&
                gallery.image(for: $0, permitted: true) == nil && gallery.previousImage(for: $0, permitted: true) == nil } ?? true
            if catalogGone && groupGone && heldGone && lifetimeGone && thumbnailGone {
                consecutive.append(["uptime": ProcessInfo.processInfo.systemUptime, "revision": sample.revision,
                    "catalogAbsent": catalogGone, "groupAbsent": groupGone, "heldCardAbsent": heldGone,
                    "lifetimeRetired": lifetimeGone, "thumbnailUnavailable": thumbnailGone,
                    "thumbnailPreviouslyObserved": picture != nil])
                if consecutive.count == 2 { return consecutive }
            } else { consecutive.removeAll() }
            try? await Task.sleep(for: .milliseconds(80))
        }
        return nil
    }

    private static func ownerCommand(_ target: Target, action: String, nonce: UUID, index: Int? = nil,
                                     operatorInput: [UInt32]? = nil, wasFullscreen: Bool = false, splitSource: UInt32? = nil, splitInput: [UInt32]? = nil, yellowCleanup: FailedFixtureYellow? = nil, onIssued: (() -> Void)? = nil) async -> Bool {
        let directory = URL(fileURLWithPath: target.fixture.directory)
        guard let before = ownerState(target, nonce: nonce), let previous = before["commandSequence"] as? Int else { return false }
        let sequence = previous + 1
        var command: [String: Any] = ["nonce": nonce.uuidString.lowercased(), "sequence": sequence,
                                     "index": index ?? target.window.index, "action": action]
        if yellowCleanup != nil && action == "minimize" {
            command["trackFixtureYellow"] = true
        } else if let yellowCleanup {
            guard action == "restore", previous == yellowCleanup.command, let front = yellowCleanup.cleanupFront,
                  NativeSelectionPermit.inputCounters() == yellowCleanup.input else { return false }
            command["yellowCleanup"] = ["frontPID": front.pid, "frontBirth": front.launch, "yellowCommand": previous, "input": yellowCleanup.input, "pid": target.fixture.pid,
                "birth": target.fixture.birth, "number": target.window.number, "deadline": ProcessInfo.processInfo.systemUptime + 1] as [String: Any]
        }
        if let splitSource {
            guard let splitInput, splitInput == NativeSelectionPermit.inputCounters() else { return false }
            command["splitExit"] = ["input": splitInput, "source": splitSource, "requireActiveSpace": true,
                "pid": target.fixture.pid, "birth": target.fixture.birth, "number": target.window.number,
                "deadline": ProcessInfo.processInfo.systemUptime + 1] as [String: Any]
        }
        if let operatorInput {
            command["operatorFullscreen"] = ["input": operatorInput, "wasFullscreen": wasFullscreen,
                "pid": target.fixture.pid, "birth": target.fixture.birth, "number": target.window.number,
                "deadline": ProcessInfo.processInfo.systemUptime + 1] as [String: Any]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: command),
              (try? data.write(to: directory.appendingPathComponent("command.json"), options: .atomic)) != nil else { return false }
        onIssued?()
        let until = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < until {
            if let reply = ownerState(target, nonce: nonce), reply["commandSequence"] as? Int == sequence { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    private static func savePanel(_ panel: NSWindow?, to path: URL) {
        guard let view = panel?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        if let png = bitmap.representation(using: .png, properties: [:]) { try? png.write(to: path, options: .atomic) }
    }
}
