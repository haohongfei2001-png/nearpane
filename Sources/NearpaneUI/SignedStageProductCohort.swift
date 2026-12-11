import AppKit
import CReadOnlySpaces
import CryptoKit
import Darwin
import NearpaneCore
import Security

/// The signed Host retains the live receivers from its own read-only enrollment.
/// The external approval authenticates this process and these original objects for one phase.
@MainActor final class SignedStageProductCohort {
    typealias Grant = StageR4CohortAdmission
    typealias Config = IndependentStageAcceptance.Configuration
    let grant: Grant
    let installation: OfficialModuleStore
    let pressureTray: Bool
    private var receivers: [NativeSpaceWindow: AXUIElement]
    private let helperPaths: [String: String]

    private init(grant: Grant, receivers: [NativeSpaceWindow: AXUIElement], helpers: [String: String], pressureTray: Bool) {
        self.pressureTray = pressureTray
        self.grant = grant
        self.receivers = receivers
        self.helperPaths = helpers
        installation = OfficialModuleStore(root: URL(fileURLWithPath: grant.request.profile).appendingPathComponent("Modules"))
    }

    static func canonicalCandidate() -> Bool {
        guard let app = OrdinaryProcessImage.canonicalPath(Bundle.main.bundleURL),
              let declared = Bundle.main.executableURL,
              PublicReleasePreset.isR4, URL(fileURLWithPath:app).pathExtension.lowercased() == "app",
              OrdinaryProcessImage.canonicalPath(declared) == app + "/Contents/MacOS/NearpaneHost",
              let image = try? OrdinaryProcessImage.read(getpid()),
              OrdinaryProcessImage.canonicalPath(image.executable) == app + "/Contents/MacOS/NearpaneHost",
              let bundle = Bundle.main.bundleIdentifier else { return false }
        guard let rule = developerID(bundle) else { return false }
        var code: SecCode?
        return SecCodeCopySelf([], &code) == errSecSuccess &&
            code.map { SecCodeCheckValidity($0, SecCSFlags(rawValue: kSecCSStrictValidate), rule) == errSecSuccess } == true
    }

    private static func developerID(_ identifier: String) -> SecRequirement? {
        var requirement: SecRequirement?
        let rule = "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(PublicReleasePreset.teamID)\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        return SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess ? requirement : nil
    }

    private static func signedFixture(_ pid: Int32, bundle: String) -> Bool {
        guard let rule = developerID(bundle) else { return false }
        var code: SecCode?
        let attrs = [kSecGuestAttributePid as String: pid] as CFDictionary
        return SecCodeCopyGuestWithAttributes(nil, attrs, [], &code) == errSecSuccess &&
            code.map { SecCodeCheckValidity($0, SecCSFlags(rawValue: kSecCSStrictValidate), rule) == errSecSuccess } == true
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func helperDigest(_ path: String) throws -> String {
        let identifier: String
        switch URL(fileURLWithPath: path).lastPathComponent {
        case "Controller": identifier = "com.holdsnow.nearpane.independent-stage-controller"
        case "SplitViewHelper": identifier = "com.holdsnow.nearpane.independent-stage-split-helper"
        default: throw StageSwitchError.ownership
        }
        guard let requirement = developerID(identifier) else { throw StageSwitchError.ownership }
        let file = URL(fileURLWithPath: path)
        var info = stat(), code: SecStaticCode?
        guard file.path == OrdinaryProcessImage.canonicalPath(file), lstat(path, &info) == 0,
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o111 != 0, (1...134_217_728).contains(info.st_size),
              SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), requirement) == errSecSuccess else { throw StageSwitchError.ownership }
        return digest(try Data(contentsOf: file, options: .mappedIfSafe))
    }

    func permitsHelper(_ path: String) -> Bool {
        guard let expected = helperPaths[path], grant.matchesLiveProfile(URL(fileURLWithPath: grant.request.profile)) else { return false }
        return (try? Self.helperDigest(path)) == expected
    }

    private static func originalAX(_ id: NativeSpaceWindow) throws -> AXUIElement {
        let app = AXUIElementCreateApplication(id.pid)
        var value: CFTypeRef?
        guard AXUIElementSetMessagingTimeout(app, 0.25) == .success,
              AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let list = value as? [AXUIElement], list.count <= 128 else { throw StageSwitchError.incomplete }
        let matches = list.filter { window in
            var pid: pid_t = 0
            return AXUIElementGetPid(window, &pid) == .success && pid == id.pid && NPReadAXWindowNumber(window) == id.number
        }
        guard matches.count == 1, AXUIElementSetMessagingTimeout(matches[0], 0.25) == .success else { throw StageSwitchError.ownership }
        return matches[0]
    }

    static func matchingFrames(_ a: CGRect, _ b: CGRect) -> Bool {
        !a.isNull && !b.isNull && a.width > 0 && a.height > 0 && b.width > 0 && b.height > 0 &&
            abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1 &&
            abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }

    private static func ordinaryFrame(_ id: NativeSpaceWindow, home: UInt64, receiver: AXUIElement) throws -> SurfaceRect {
        var pos: CFTypeRef?, extent: CFTypeRef?, mini: CFTypeRef?, point = CGPoint.zero, size = CGSize.zero
        guard AXUIElementCopyAttributeValue(receiver, kAXPositionAttribute as CFString, &pos) == .success,
              AXUIElementCopyAttributeValue(receiver, kAXSizeAttribute as CFString, &extent) == .success,
              AXUIElementCopyAttributeValue(receiver, kAXMinimizedAttribute as CFString, &mini) == .success,
              let mini, CFGetTypeID(mini) == CFBooleanGetTypeID(), CFEqual(mini, kCFBooleanFalse),
              let pos, let extent, CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(pos as! AXValue, .cgPoint, &point), AXValueGetValue(extent as! AXValue, .cgSize, &size)
        else { throw StageSwitchError.incomplete }
        guard let row = CGWindowListCopyWindowInfo(.optionIncludingWindow, id.number) as? [[String: Any]], row.count == 1,
              row[0][kCGWindowOwnerPID as String] as? Int32 == id.pid, row[0][kCGWindowNumber as String] as? UInt32 == id.number,
              row[0][kCGWindowLayer as String] as? Int == 0, row[0][kCGWindowIsOnscreen as String] as? Bool == true,
              let bounds = row[0][kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds), matchingFrames(frame, CGRect(origin: point, size: size)),
              NPReadWindowSpacesIncludingHidden(id.number) as? [UInt64] == [home],
              let members = NPReadCatalogSpaceWindowNumbers(home) as? [UInt32], members.filter({ $0 == id.number }).count == 1
        else { throw StageSwitchError.incomplete }
        return .init(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height)
    }

    static func desktopScope(home: UInt64, inventory: [[String: Any]], displays: [UUID]) throws -> StageGroupScope {
        let ids = inventory.compactMap { ($0["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)) }
        guard !displays.isEmpty, ids.count == inventory.count, Set(ids).count == ids.count,
              Set(displays).count == displays.count, Set(ids) == Set(displays),
              let scope = IndependentStageAcceptance.fixtureScope(home: home, inventory: inventory) else { throw StageSwitchError.unavailable }
        return scope
    }

    private static func desktop(home: UInt64) throws -> (scope: StageGroupScope, others: NSArray, screens: [ScreenGeometry]) {
        guard let inventory = NPReadInventory() as? [[String: Any]] else { throw StageSwitchError.unavailable }
        let screens = SystemScreens.geometry().sorted { $0.id < $1.id }, displays = screens.compactMap { UUID(uuidString: $0.id) }
        guard screens.count == NSScreen.screens.count, displays.count == screens.count else { throw StageSwitchError.unavailable }
        let scope = try desktopScope(home: home, inventory: inventory, displays: displays)
        let others = inventory.filter { ($0["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)) != scope.display }
            .sorted { ($0["Display Identifier"] as! String) < ($1["Display Identifier"] as! String) }
        return (scope, others as NSArray, screens)
    }

    static func admit(_ url: URL) async throws -> (Config, SignedStageProductCohort) {
        guard canonicalCandidate(), AXIsProcessTrusted(), CGPreflightScreenCaptureAccess(),
              let pin = Bundle.main.infoDictionary.flatMap(StageR4ReleaseAuthority.init(metadata:)),
              let boot = Grant.currentBootID(), let configData = Grant.privateBytes(url),
              url.lastPathComponent == "config.json", url.path == OrdinaryProcessImage.canonicalPath(url) else { throw StageSwitchError.unavailable }
        let config = try JSONDecoder().decode(Config.self, from: configData)
        let phaseDir = url.deletingLastPathComponent(), root = phaseDir.deletingLastPathComponent()
        let expectedRoot = "/private/tmp/nearpane-r4-product." + config.nonce.uuidString.lowercased()
        let profile = root.appendingPathComponent("profile/Nearpane", isDirectory: true)
        guard root.path == expectedRoot, Grant.privateDirectory(root) != nil, Grant.privateDirectory(phaseDir) != nil,
              Grant.privateDirectory(profile.deletingLastPathComponent()) != nil, let info = Grant.privateDirectory(profile),
              let challenge = UUID(uuidString: String(phaseDir.lastPathComponent.dropFirst(5))),
              phaseDir.lastPathComponent == "host." + challenge.uuidString.lowercased(), config.output == phaseDir.path,
              config.profile == profile.deletingLastPathComponent().path, config.schema == 1,
              let phase = Grant.Phase(rawValue: config.purpose ?? "product"),
              let controller = config.r4Controller, URL(fileURLWithPath: controller).lastPathComponent == "Controller",
              config.systemHelper.map({ URL(fileURLWithPath: $0).lastPathComponent == "SplitViewHelper" }) != false, config.fixtures.count == 2 else { throw StageSwitchError.ownership }
        var helpers = [controller: try helperDigest(controller)]
        if let systemHelper = config.systemHelper { helpers[systemHelper] = try helperDigest(systemHelper) }
        let host = try OrdinaryProcessImage.read(getpid())
        let hostHash = try OrdinaryProcessImage.signingDigest(getpid()).map { String(format: "%02x", $0) }.joined()
        var protectedDesktop: (scope: StageGroupScope, others: NSArray, screens: [ScreenGeometry])?
        @MainActor func readEnrollment() throws -> (request: Grant.Request, receivers: [NativeSpaceWindow: AXUIElement]) {
            var receivers = [NativeSpaceWindow: AXUIElement]()
            let numbers = config.fixtures.flatMap { $0.windows.map(\.number) }
            guard let first = numbers.first, let homes = NPReadWindowSpacesIncludingHidden(first) as? [UInt64], homes.count == 1,
                  let home = homes.first, numbers.allSatisfy({ NPReadWindowSpacesIncludingHidden($0) as? [UInt64] == homes })
            else { throw StageSwitchError.ownership }
            let current = try desktop(home: home), scope = current.scope
            if let original = protectedDesktop {
                guard current.scope == original.scope, current.others.isEqual(original.others), current.screens == original.screens
                else { throw StageSwitchError.ownership }
            } else { protectedDesktop = current }
            var fixtures = [Grant.Fixture]()
            for (offset, f) in config.fixtures.enumerated() {
                let role = offset == 0 ? "A" : "B", folder = root.appendingPathComponent(role)
                let identifier = "com.holdsnow.stage-engine-fixture-" + role.lowercased()
                guard f.directory == folder.path, Grant.privateDirectory(folder) != nil,
                      f.windows.map(\.index) == (offset == 0 ? [0, 1] : [0]), f.executable.hasPrefix(folder.path + "/"),
                      NSRunningApplication(processIdentifier: f.pid)?.bundleIdentifier == identifier, signedFixture(f.pid, bundle: identifier),
                      let state = Grant.privateBytes(folder.appendingPathComponent("state.json")),
                      let heartbeat = try JSONSerialization.jsonObject(with: state) as? [String: Any],
                      (heartbeat["nonce"] as? String).flatMap(UUID.init(uuidString:)) == config.nonce,
                      heartbeat["pid"] as? Int32 == f.pid, heartbeat["birth"] as? UInt64 == f.birth,
                      let rows = heartbeat["windows"] as? [[String: Any]], rows.count == f.windows.count,
                      let image = try? OrdinaryProcessImage.read(f.pid), image.launch == f.birth, OrdinaryProcessImage.canonicalPath(image.executable) == f.executable
                else { throw StageSwitchError.ownership }
                let cdhash = try OrdinaryProcessImage.signingDigest(f.pid).map { String(format: "%02x", $0) }.joined()
                guard f.cdhash == cdhash else { throw StageSwitchError.ownership }
                var windows = [Grant.Member]()
                for w in f.windows {
                    guard rows.filter({ $0["index"] as? Int == w.index && $0["number"] as? UInt32 == w.number }).count == 1 else { throw StageSwitchError.ownership }
                    let id = NativeSpaceWindow(pid: f.pid, birth: f.birth, number: w.number)
                    let ax = try originalAX(id)
                    guard receivers.updateValue(ax, forKey: id) == nil else { throw StageSwitchError.ownership }
                    windows.append(Grant.Member(index: w.index, number: w.number, frame: try ordinaryFrame(id, home: home, receiver: ax)))
                }
                fixtures.append(Grant.Fixture(role: role, pid: f.pid, birth: f.birth, executable: f.executable, cdhash: cdhash,
                                              directory: f.directory, windows: windows))
            }
            guard Grant.privateBytes(url) == configData,
                  try helpers.allSatisfy({ try helperDigest($0.key) == $0.value }) else { throw StageSwitchError.ownership }
            let request = Grant.Request(evidenceID: pin.evidence, nonce: config.nonce, challenge: challenge, phase: phase, bootID: boot,
                         hostPID: host.pid, hostBirth: host.launch, hostCDHash: hostHash, workerSHA256: pin.workerSHA256,
                         sourceRevision: pin.revision, profile: profile.path, profileDevice: info.st_dev, profileInode: info.st_ino,
                         configurationSHA256: digest(configData), controllerSHA256: helpers[controller]!,
                         systemHelperSHA256: config.systemHelper.flatMap { helpers[$0] }, scope: scope, home: home, fixtures: fixtures)
            return (request, receivers)
        }
        let opening = try readEnrollment()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(opening.request) + Data([10])
        try writeOnce(bytes, to: phaseDir.appendingPathComponent("r4-cohort-request.json"))
        let path = phaseDir.appendingPathComponent("r4-cohort-signature.der")
        let deadline = ContinuousClock.now.advanced(by: .seconds(180))
        while ContinuousClock.now < deadline {
            if let signature = Grant.privateBytes(path) {
                let closing = try readEnrollment()
                guard opening.receivers.keys == closing.receivers.keys else { throw StageSwitchError.ownership }
                for (id, retained) in opening.receivers {
                    guard let observed = closing.receivers[id], CFEqual(retained, observed) else { throw StageSwitchError.ownership }
                }
                guard let admission = Grant.verify(bytes: bytes, signature: signature, expected: closing.request, authority: pin)
                else { throw StageSwitchError.ownership }
                let cohort = Self(grant: admission, receivers: opening.receivers, helpers: helpers,
                                  pressureTray: IndependentStageAcceptance.productScenario(config.productScenario, purpose: config.purpose)?.pressureEdge != nil)
                _ = try cohort.installation.enrolledCohortWorker(admission)
                return (config, cohort)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw StageSwitchError.unavailable
    }

    static func writeOnce(_ bytes: Data, to url: URL) throws {
        let descriptor = open(url.path, O_CREAT | O_EXCL | O_NOFOLLOW | O_WRONLY | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw StageSwitchError.ownership }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: bytes)
        try handle.synchronize()
        try handle.close()
        try ProfileLease.syncDirectory(url.deletingLastPathComponent())
    }

    func registerArrival(_ id: NativeSpaceWindow, frame: SurfaceRect, sequence: Int) async throws {
        let original = try Self.originalAX(id)
        try await grant.enrollArrival(number: id.number, frame: frame, sequence: sequence) { [weak self] key in
            guard let self, key == id, let a = grant.request.fixtures.first(where: { $0.role == "A" }),
                  a.windows.allSatisfy({ w in
                      let registered = NativeSpaceWindow(pid: a.pid, birth: a.birth, number: w.number)
                      guard grant.permits(window: registered, in: grant.request.scope), let retained = receivers[registered],
                            NPReadAXWindowNumber(retained) == registered.number else { return false }
                      var pid: pid_t = 0
                      // An R4-held sibling may leave AXWindows. Check the same retained
                      // receiver directly and its complete, bidirectional Space placement.
                      guard AXUIElementGetPid(retained, &pid) == .success, pid == registered.pid,
                            let spaces = NPReadWindowSpacesIncludingHidden(registered.number) as? [UInt64], spaces.count == 1,
                            let members = NPReadCatalogSpaceWindowNumbers(spaces[0]) as? [UInt32],
                            members.filter({ $0 == registered.number }).count == 1 else { return false }
                      return true
                  }), let fresh = try? Self.originalAX(id), CFEqual(fresh, original),
                  (try? Self.ordinaryFrame(id, home: grant.request.home, receiver: fresh)) == frame else { return false }
            return true
        }
        receivers[id] = original
    }

    func retire(_ key: NativeSpaceWindow) {
        grant.retire(key)
        receivers.removeValue(forKey: key)
    }

    /// Called after irreversible shutdown of window dispatch. These identities are
    /// used only for sidebar group observation; they never enter grant or receivers.
    func pressureDocuments(count: Int) throws -> Set<NativeSpaceWindow> {
        let r = grant.request
        guard pressureTray, [0,3,8].contains(count), try Self.desktop(home: r.home).scope == r.scope,
              grant.matchesLiveProfile(URL(fileURLWithPath: r.profile)) else { throw StageSwitchError.ownership }
        var observed = Set<NativeSpaceWindow>()
        for fixture in r.fixtures {
            let folder = URL(fileURLWithPath: fixture.directory)
            guard let image = try? OrdinaryProcessImage.read(fixture.pid), image.launch == fixture.birth,
                  image.executable.path == fixture.executable, Self.signedFixture(fixture.pid, bundle: "com.holdsnow.stage-engine-fixture-" + fixture.role.lowercased()),
                  try OrdinaryProcessImage.signingDigest(fixture.pid).map({ String(format: "%02x",$0) }).joined() == fixture.cdhash,
                  let bytes = Grant.privateBytes(folder.appendingPathComponent("state.json")),
                  let row = try JSONSerialization.jsonObject(with: bytes) as? [String:Any],
                  row["signedFixtureMode"] as? String == "pressure", row["pid"] as? Int32 == fixture.pid,
                  row["birth"] as? UInt64 == fixture.birth, (row["nonce"] as? String).flatMap(UUID.init(uuidString:)) == r.nonce,
                  let windows = row["windows"] as? [[String:Any]],
                  windows.count == fixture.windows.count + (count == 8 && fixture.role == "A" ? 5 : 0) else { throw StageSwitchError.incomplete }
            for (index, window) in windows.enumerated() {
                guard window["index"] as? Int == index, let number = window["number"] as? UInt32, number > 0,
                      window["visible"] as? Bool == (count != 0), window["miniaturized"] as? Bool == false,
                      index >= fixture.windows.count || fixture.windows[index].number == number else { throw StageSwitchError.incomplete }
                if count == 0 { continue }
                let key = NativeSpaceWindow(pid:fixture.pid, birth:fixture.birth, number:number)
                let ax = try Self.originalAX(key)
                let measured = try Self.ordinaryFrame(key,home:r.home,receiver:ax)
                guard measured.width > 0, index >= fixture.windows.count || measured == fixture.windows[index].frame,
                      receivers[key].map({ CFEqual($0,ax) }) ?? (index >= fixture.windows.count),
                      observed.insert(key).inserted else { throw StageSwitchError.incomplete }
            }
        }
        guard observed.count == count else { throw StageSwitchError.incomplete }
        return observed
    }

    func original(_ key: NativeSpaceWindow) -> AXUIElement? { receivers[key] }
}
