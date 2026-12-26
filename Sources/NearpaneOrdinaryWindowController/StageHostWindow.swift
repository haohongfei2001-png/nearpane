import AppKit
import CReadOnlySpaces
import Security
import NearpaneCore

/// Read-only foreground evidence. This carries no AX receiver, lifetime or write authority.
package struct StageUnmanagedFocusObservation: Equatable, Sendable {
    package let window: NativeSpaceWindow, home: OrdinaryDesktopIdentity, frame: SurfaceRect
    package init(window: NativeSpaceWindow, home: OrdinaryDesktopIdentity, frame: SurfaceRect) {
        self.window = window; self.home = home; self.frame = frame
    }
}

/// This route has no command-line or IPC entrance. A fixture, helper or differently signed
/// executable cannot use it to issue a Stage command under the installed Host's identity.
@MainActor package final class StageHostAccess {
    private let image: OrdinaryProcessImage

    static func matches(bundle: String?, root: String, executable: String, expected: String, actual: String) -> Bool {
        guard root.hasPrefix("/"), URL(fileURLWithPath: root).pathExtension.lowercased() == "app",
              executable == root + "/Contents/MacOS/NearpaneHost" else { return false }
        let installed = bundle == "com.holdsnow.nearpane.alpha"
        let candidate = IndependentStagePolicy.candidateRequested && bundle == IndependentStagePolicy.candidateBundleID
        return (installed || candidate) && expected.count == 40 && expected.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } && actual == expected
    }

    nonisolated private static func signing() throws -> String {
        try OrdinaryProcessImage.signingDigest(getpid()).map { String(format: "%02x", $0) }.joined()
    }

    package convenience init(expectedCDHash: String) throws {
        try self.init(requiredCDHash: expectedCDHash)
    }

    private init(requiredCDHash: String?) throws {
        let before = try OrdinaryProcessImage.read(getpid()), digest = try Self.signing()
        guard Bundle.main.executableURL?.resolvingSymlinksInPath() == before.executable,
              Self.matches(bundle: Bundle.main.bundleIdentifier, root: Bundle.main.bundleURL.resolvingSymlinksInPath().path,
                  executable: before.executable.path, expected: requiredCDHash ?? digest, actual: digest),
              try OrdinaryProcessImage.read(getpid()) == before, AXIsProcessTrusted() else { throw StageSwitchError.unavailable }
        self.image = before
    }

    private static let signedDirectoryReader: Bool = {
        let clause = #"anchor apple generic and identifier "com.holdsnow.nearpane.alpha" and certificate leaf[subject.OU] = "ZB9D4T66QB" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"#
        var code: SecCode?, requirement: SecRequirement?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(clause as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }()

    /// Used only on a retirement read that already verified Finder's desktop AX
    /// structure. Bracket the live guest signature with the same foreground image.
    package static func confirmsFinderHandoff(pid: pid_t, birth: UInt64) -> Bool {
        guard pid > 0, birth > 0, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let image = try? OrdinaryProcessImage.read(pid), image.launch == birth,
              image.executable.path == "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder",
              NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.finder" else { return false }
        var guest: SecCode?, requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary,
                                             [], &guest) == errSecSuccess, let guest,
              SecRequirementCreateWithString("anchor apple and identifier \"com.apple.finder\"" as CFString,
                                             [], &requirement) == errSecSuccess, let requirement,
              SecCodeCheckValidity(guest, [], requirement) == errSecSuccess else { return false }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && (try? OrdinaryProcessImage.read(pid)) == image
    }

    /// Expose only a read closure. Possessing the canonical Host's AX permission cannot mint a writer.
    package static func directoryReader() throws -> @Sendable (NativeSpaceWindow, OrdinaryDesktopIdentity) throws -> StageWindowPhysicalObservation? {
        try directoryReader(for: .management)
    }

    /// Card metadata is independent of which application has keyboard focus.
    /// Keep this reader separate from rebinding and native handoff consumers.
    package static func groupProjectionReader() throws -> @Sendable (NativeSpaceWindow, OrdinaryDesktopIdentity) throws -> StageWindowPhysicalObservation? {
        try directoryReader(for: .groupProjection)
    }

    private static func directoryReader(for purpose: StageWindowPhysicalReader.Purpose) throws -> @Sendable (NativeSpaceWindow, OrdinaryDesktopIdentity) throws -> StageWindowPhysicalObservation? {
        guard signedDirectoryReader || IndependentStagePolicy.candidateRequested else { throw StageSwitchError.unavailable }
        let access = try StageHostAccess(requiredCDHash: nil)
        return { window, home in try access.currentSurface(window, home: home, purpose: purpose) }
    }

    /// A new Host may only retire its old bookkeeping after the former worker
    /// ended. These are fresh read-only AX bindings, never a continuation of the
    /// old lifetime and never a source of focus, geometry or visibility writes.
    package static func confirmsColdSpacesReturn(_ returned: [StageWindowReturn], hiddenSpaces: [UInt64]) async -> Bool {
        guard returned.count <= 64, Set(returned.map { $0.original.window }).count == returned.count,
              let access = try? StageHostAccess(requiredCDHash: nil) else { return false }
        var retained = [NativeSpaceWindow: (owner: OrdinaryOwnerIdentity, bundle: String, element: AXUIElement, frame: SurfaceRect)]()
        var absent = Set<NativeSpaceWindow>()

        func sample() throws -> Bool {
            try access.check()
            guard StageWindowPhysicalReader.hiddenSpacesReleased(hiddenSpaces) else { return false }
            for item in returned {
                let key = item.original.window
                let presence = NPReadWindowNumberPresence(key.number)
                if presence == 0 {
                    guard retained[key] == nil else { return false }
                    if let image = try? OrdinaryProcessImage.read(key.pid) {
                        if image.launch == key.birth {
                            guard let bundle = NSRunningApplication(processIdentifier: key.pid)?.bundleIdentifier else { return false }
                            let owner = OrdinaryOwnerIdentity()
                            try checkOwner(owner, pid: key.pid, launch: key.birth, bundle: bundle)
                            let list = try windows(key.pid), numbers = list.compactMap(number)
                            guard numbers.count == list.count, !numbers.contains(key.number) else { return false }
                            try checkOwner(owner, pid: key.pid, launch: key.birth, bundle: bundle)
                        }
                    } else {
                        guard kill(key.pid, 0) == -1, errno == ESRCH else { return false }
                    }
                    guard NPReadWindowNumberPresence(key.number) == 0 else { return false }
                    absent.insert(key)
                    continue
                }
                guard presence == 1, !absent.contains(key) else { return false }
                let (owner, bundle, element) = try original(key)
                guard try role(element) else { return false }
                if let previous = retained[key] {
                    try checkOwner(previous.owner, pid: key.pid, launch: key.birth, bundle: previous.bundle)
                    guard previous.bundle == bundle, CFEqual(previous.element, element) else { return false }
                }
                // The old worker has positively completed before this cold-only
                // path runs. A user may already have moved the returned window;
                // bind its current frame once instead of demanding the old WAL
                // layout. Both sampling rounds still prove the same real window.
                guard let fields = OrdinaryFocusAttributes(element),
                      let frame = StageWindowPhysicalReader.coldReturnFrame(fields.frame, matching: retained[key]?.frame) else { return false }
                let home = OrdinaryDesktopIdentity(display: item.scope.display.uuidString,
                    record: String(item.nativeID), uuid: item.scope.nativeSpace)
                let id = ManagedWindowID(pid: key.pid, launch: key.birth, number: key.number, element: UUID())
                guard try StageWindowPhysicalReader.returnedHome(id, original: element, home: home,
                    frame: frame, allowMinimized: item.original.visibility == .minimized) else { return false }
                try checkOwner(owner, pid: key.pid, launch: key.birth, bundle: bundle)
                if retained[key] == nil { retained[key] = (owner, bundle, element, frame) }
            }
            try access.check()
            return StageWindowPhysicalReader.hiddenSpacesReleased(hiddenSpaces)
        }
        do {
            guard try sample() else { return false }
            try await Task.sleep(for: .milliseconds(100))
            return try sample()
        } catch { return false }
    }

    nonisolated func check() throws {
        // This object exists only after init verified the expected live Host
        // signature between two identical kernel image reads. Its own running
        // code identity cannot change and continue executing this instance.
        // Keep the live process/path/inode and permission checks; repeating
        // SecCode validation before and after every window's read serialized
        // 2N identical self-signature queries on the input actor. Target apps
        // still receive their independent fresh owner/signature checks.
        guard AXIsProcessTrusted(), try OrdinaryProcessImage.read(getpid()) == image,
              !StageManagerPreference.ownsWindowDispatch else { throw StageSwitchError.unavailable }
    }

    /// Read only the returned exact PID/window identity. The complete current-Space candidate
    /// roster and its two membership samples come independently from the signed desktop reader.
    nonisolated package func role(of window: NativeSpaceWindow) throws -> Bool {
        let tracing = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil
        let began = tracing ? ProcessInfo.processInfo.systemUptime : 0
        var phase = "access", completed = false, finalNumberRead = false
        var standard: Bool?, finalNumber: UInt32?, candidateCount: Int?
        var windowListFacts: [String: Any]?
        defer {
            if tracing && !completed {
                let ended = ProcessInfo.processInfo.systemUptime
                var facts: [String: Any] = ["event": "stageHostRoleReadRejected", "phase": phase,
                    "pid": window.pid, "birth": window.birth, "window": window.number,
                    "beganUptime": began, "uptime": ended, "durationMS": (ended - began) * 1000]
                if let standard { facts["standard"] = standard }
                if let candidateCount { facts["candidateCount"] = candidateCount }
                if let windowListFacts { facts["windowList"] = windowListFacts }
                if finalNumberRead {
                    facts["finalNumber"] = finalNumber.map { $0 as Any } ?? NSNull()
                    facts["finalNumberStatus"] = finalNumber == nil ? "unavailable" : "mismatch"
                }
                if var data = try? JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys]) {
                    data.append(0x0a); try? FileHandle.standardError.write(contentsOf: data)
                }
            }
        }
        let originalDiagnostic: ((String, Int?, [String: Any]?) -> Void)? = tracing ? { stage, count, list in
            phase = stage
            if let count { candidateCount = count }
            if let list { windowListFacts = list }
        } : nil
        try check()
        let (owner, bundle, element) = try Self.original(window, diagnostic: originalDiagnostic)
        phase = "role"
        let measured = try Self.role(element)
        standard = measured
        phase = "owner-after-role"
        try checkOwner(owner, pid: window.pid, launch: window.birth, bundle: bundle)
        phase = "final-number"
        finalNumber = number(element); finalNumberRead = true
        guard finalNumber == window.number else { throw StageSwitchError.ownership }
        completed = true
        return measured
    }

    // All AX objects and the mutable owner witness are local to this read. Only
    // the immutable physical observation leaves it; this cannot mint a writer.
    nonisolated package func currentSurface(_ window: NativeSpaceWindow, home: OrdinaryDesktopIdentity) throws -> StageWindowPhysicalObservation? {
        try currentSurface(window, home: home, purpose: .management)
    }

    nonisolated private func currentSurface(_ window: NativeSpaceWindow, home: OrdinaryDesktopIdentity,
                                           purpose: StageWindowPhysicalReader.Purpose) throws -> StageWindowPhysicalObservation? {
        try check()
        let (owner, bundle, element) = try Self.original(window)
        let standard = try Self.role(element)
        try checkOwner(owner, pid: window.pid, launch: window.birth, bundle: bundle)
        guard number(element) == window.number else { throw StageSwitchError.ownership }
        guard standard else { return nil }
        let id = ManagedWindowID(pid: window.pid, launch: window.birth, number: window.number, element: UUID())
        let observation = try StageWindowPhysicalReader.read(id, original: element, home: home, purpose: purpose)
        try checkOwner(owner, pid: window.pid, launch: window.birth, bundle: bundle)
        guard observation.membership == UInt64(home.record) else { throw StageSwitchError.ownership }
        if observation.onscreen, !observation.minimized {
            guard try displayID(observation.frame).caseInsensitiveCompare(home.display) == .orderedSame else {
                throw StageSwitchError.ownership
            }
        }
        return observation
    }

    nonisolated static func unmanagedFocusFrame(_ window: NativeSpaceWindow, ax: SurfaceRect,
        descriptions: [[String: Any]]?, visible: [[String: Any]]?) -> SurfaceRect? {
        func frame(_ row: [String: Any]) -> SurfaceRect? {
            guard row[kCGWindowNumber as String] as? UInt32 == window.number,
                  row[kCGWindowOwnerPID as String] as? Int32 == window.pid,
                  (row[kCGWindowIsOnscreen as String] as? Bool) != false,
                  (row[kCGWindowAlpha as String] as? Double).map({ $0 > 0 }) != false,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: bounds) else { return nil }
            let value = SurfaceRect(x: r.minX, y: r.minY, width: r.width, height: r.height)
            return value.geometry.isValid && value.width > 0 && value.height > 0 ? value : nil
        }
        guard window.pid > 1, window.birth > 0, window.number > 0,
              let descriptions, descriptions.count == 1, let visible, visible.count == 1,
              let described = frame(descriptions[0]), frame(visible[0]) == described, ax == described else { return nil }
        return described
    }

    nonisolated static func unmanagedFocusHome(_ window: NativeSpaceWindow, homes: [OrdinaryDesktopIdentity],
        inventory: [[String: Any]], forward: [UInt64]?, reverse: [UInt32]?) -> OrdinaryDesktopIdentity? {
        guard let forward, forward.count == 1, let record = forward.first, record > 0,
              let reverse, reverse.filter({ $0 == window.number }).count == 1 else { return nil }
        let matches = homes.filter { home in
            UInt64(home.record) == record && OrdinaryDesktopMembership.matches(display: home.display, record: record,
                uuid: home.uuid, exclusive: true, inventory: inventory, members: forward)
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// The ordinary catalogue intentionally omits Nearpane and nonregular panels.
    /// Read one real focused surface without admitting it through the writable-owner route.
    nonisolated package func unmanagedFocusedSurface(_ window: NativeSpaceWindow,
        homes: [OrdinaryDesktopIdentity]) throws -> StageUnmanagedFocusObservation {
        try check()
        guard NPReadOnlySpacesOpen() == 1 else { throw StageSwitchError.unavailable }
        let focus = try FrontFocus(), image = try OrdinaryProcessImage.read(window.pid)
        guard image.launch == window.birth, focus.pid == window.pid, let element = focus.element,
              AXUIElementSetMessagingTimeout(element, 0.18) == .success,
              number(element) == window.number else { throw StageSwitchError.ownership }
        func read() throws -> StageUnmanagedFocusObservation {
            var numberToRead = window.number
            guard let frame = Self.unmanagedFocusFrame(window, ax: try axRect(element),
                      descriptions: CGWindowListCopyWindowInfo(.optionIncludingWindow, window.number) as? [[String: Any]],
                      visible: NPReadVisibleWindowDescriptions(&numberToRead, 1) as? [[String: Any]]),
                  let inventory = NPReadInventory() as? [[String: Any]],
                  let forward = NPReadWindowSpacesIncludingHidden(window.number) as? [UInt64],
                  forward.count == 1, let record = forward.first, record > 0,
                  let home = Self.unmanagedFocusHome(window, homes: homes, inventory: inventory, forward: forward,
                      reverse: NPReadCatalogSpaceWindowNumbers(record) as? [UInt32]) else { throw StageSwitchError.incomplete }
            return .init(window: window, home: home, frame: frame)
        }
        let first = try read(), last = try read()
        try focus.check()
        guard first == last, number(element) == window.number,
              try OrdinaryProcessImage.read(window.pid) == image else { throw StageSwitchError.interrupted }
        try check()
        return last
    }

    nonisolated package static func role(_ element: AXUIElement) throws -> Bool {
        try role(batch: { keys in
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &values) == .success else { return nil }
            return values as? [AnyObject]
        }, individual: { attribute(element, $0) })
    }

    nonisolated static func role(batch: ([String]) -> [AnyObject]?, individual: (String) -> AnyObject?) throws -> Bool {
        let keys = [kAXRoleAttribute, kAXSubroleAttribute, kAXModalAttribute, "AXFullScreen"]
        let values = batch(keys)
        // Unsupported batches and per-field AX errors are common. Read only
        // missing fields from the same receiver, in the original decision order.
        func field<T>(_ index: Int) -> T? {
            if let values, values.count == keys.count, let value = values[index] as? T { return value }
            return individual(keys[index]) as? T
        }
        guard let role: String = field(0) else { throw StageSwitchError.incomplete }
        guard role == kAXWindowRole else { return false }
        guard let subrole: String = field(1) else { throw StageSwitchError.incomplete }
        guard subrole == kAXStandardWindowSubrole else { return false }
        guard let modal: Bool = field(2), let full: Bool = field(3) else { throw StageSwitchError.incomplete }
        return !modal && !full
    }

    /// Missing per-PID AppKit metadata gets one fresh lookup, then one coherent
    /// application-list lookup, both bracketed by the original kernel image.
    /// NSWorkspace.runningApplications is documented thread safe. This only
    /// supplies metadata; the original role, AX, signature and owner checks follow.
    nonisolated static func originalApplication(_ window: NativeSpaceWindow,
        find: (pid_t) -> (any OrdinaryApplicationReference)? = { NSRunningApplication(processIdentifier: $0) },
        applications: () -> [any OrdinaryApplicationReference] = { NSWorkspace.shared.runningApplications },
        kernel: (pid_t) throws -> OrdinaryProcessImage = OrdinaryProcessImage.read,
        retrying: (() -> Void)? = nil, diagnostic: ((String) -> Void)? = nil) throws -> any OrdinaryApplicationReference {
        if let app = find(window.pid) { return app }
        func reject(_ reason: String) throws -> Never {
            diagnostic?(reason)
            throw StageSwitchError.ownership
        }
        diagnostic?("application-original-kernel")
        let before = try kernel(window.pid)
        guard before.pid == window.pid, before.launch == window.birth else {
            try reject("application-original-kernel-mismatch")
        }
        retrying?()
        if let app = find(window.pid) {
            guard app.processIdentifier == window.pid else { try reject("application-retry-pid-mismatch") }
            diagnostic?("application-retry-kernel")
            guard try kernel(window.pid) == before else { try reject("application-retry-kernel-mismatch") }
            return app
        }
        diagnostic?("application-retry-missing")
        // A missing lookup cannot cover an actual exit, PID reuse or exec change.
        // Check that before asking the independent AppKit list for the original.
        diagnostic?("application-census-kernel-before")
        guard try kernel(window.pid) == before else { try reject("application-census-kernel-before-mismatch") }
        diagnostic?("application-census")
        let matches = applications().filter { $0.processIdentifier == window.pid }
        guard matches.count == 1, let app = matches.first else {
            try reject(matches.isEmpty ? "application-census-missing" : "application-census-ambiguous")
        }
        guard !app.isTerminated else { try reject("application-census-terminated") }
        diagnostic?("application-census-kernel-after")
        guard try kernel(window.pid) == before else { try reject("application-census-kernel-after-mismatch") }
        return app
    }

    /// One fresh inventory, scoped to this process generation and this enrollment.
    nonisolated static func resolveOriginals<Element>(_ targets: [NativeSpaceWindow],
        list: (pid_t) throws -> [Element], identify: (Element) -> UInt32?) throws -> [NativeSpaceWindow: Element] {
        guard let first = targets.first, targets.allSatisfy({
            $0.pid == first.pid && $0.birth == first.birth && $0.number != 0
        }), Set(targets.map(\.number)).count == targets.count else { throw StageSwitchError.ownership }
        let requested = Dictionary(uniqueKeysWithValues: targets.map { ($0.number, $0) })
        var resolved = [NativeSpaceWindow: Element]()
        for element in try list(first.pid) {
            guard let n = identify(element), let target = requested[n] else { continue }
            guard resolved.updateValue(element, forKey: target) == nil else { throw StageSwitchError.incomplete }
        }
        guard resolved.count == targets.count else { throw StageSwitchError.incomplete }
        return resolved
    }

    nonisolated fileprivate static func checkedApplication(_ window: NativeSpaceWindow,
        diagnostic: ((String, Int?, [String: Any]?) -> Void)? = nil) throws -> (OrdinaryOwnerIdentity, String) {
        diagnostic?("application", nil, nil)
        let app = try originalApplication(window, retrying: { diagnostic?("application-retry", nil, nil) },
                                          diagnostic: { diagnostic?($0, nil, nil) })
        diagnostic?("application-bundle", nil, nil)
        guard app.processIdentifier == window.pid, let bundle = app.bundleIdentifier else {
            throw StageSwitchError.ownership
        }
        let owner = OrdinaryOwnerIdentity()
        diagnostic?("owner-before-list", nil, nil)
        // This invocation already obtained the original AppKit application.
        // Bind that same object between verify's fresh kernel/signature reads;
        // another PID lookup can transiently omit it without new identity evidence.
        try checkOwner(owner, pid: window.pid, launch: window.birth, bundle: bundle,
                       find: { $0 == window.pid ? app : nil })
        return (owner, bundle)
    }

    nonisolated fileprivate static func original(_ window: NativeSpaceWindow,
        diagnostic: ((String, Int?, [String: Any]?) -> Void)? = nil) throws -> (OrdinaryOwnerIdentity, String, AXUIElement) {
        let (owner, bundle) = try checkedApplication(window, diagnostic: diagnostic)
        diagnostic?("window-list", nil, nil)
        let listed = try windows(window.pid)
        let found: [AXUIElement]
        if let diagnostic {
            var knownCount = 0, knownPreview = [UInt32](), seen = Set<UInt32>(), duplicates = Set<UInt32>()
            // Observe each result of the original filter's one number read. A
            // missing number still fails to match; these facts do not classify it.
            found = listed.filter { element in
                guard let value = number(element) else { return false }
                knownCount += 1
                if knownPreview.count < 16 { knownPreview.append(value) }
                if !seen.insert(value).inserted { duplicates.insert(value) }
                return value == window.number
            }
            diagnostic("candidate-count", found.count, [
                "count": listed.count, "knownNumberCount": knownCount,
                "unknownNumberCount": listed.count - knownCount, "distinctNumberCount": seen.count,
                "duplicateNumberOccurrences": knownCount - seen.count,
                "duplicateNumbers": Array(duplicates.sorted().prefix(16)),
                "duplicateNumbersTruncated": duplicates.count > 16,
                "knownNumbers": knownPreview, "knownNumbersTruncated": knownCount > 16,
                "targetCandidateCount": found.count])
        } else {
            found = listed.filter { number($0) == window.number }
        }
        guard found.count == 1, let element = found.first else { throw StageSwitchError.incomplete }
        diagnostic?("owner-after-list", nil, nil)
        try checkOwner(owner, pid: window.pid, launch: window.birth, bundle: bundle)
        return (owner, bundle, element)
    }
}

/// Only this immutable AX receiver crosses the executor boundary. Its timeout
/// was fixed during the original bind. StageHostWindow serializes its own
/// physical reads and writes; notification observers retain the same receiver
/// for read-only event corroboration without changing that timeout. The mutable
/// monitor and owner witness never enter this wrapper.
private struct StageOriginalAXReceiver: @unchecked Sendable {
    let element: AXUIElement
}

private struct StageHostPhysicalReadResult: Sendable {
    let outcome: Result<StageWindowPhysicalObservation, Error>
    let actorEnteredUptime: TimeInterval?
    let nativeBeganUptime: TimeInterval?, nativeEndedUptime: TimeInterval?
    let actorFinishedUptime: TimeInterval?
}

private actor StageHostPhysicalReader {
    private let retained: StagePreparedHostWindow
    private let owner = OrdinaryOwnerIdentity()
    init(_ retained: StagePreparedHostWindow) { self.retained = retained }
    func read(home: OrdinaryDesktopIdentity, allowMinimizedWithoutDescription: Bool,
              tracing: Bool) -> StageHostPhysicalReadResult {
        let entered = tracing ? ProcessInfo.processInfo.systemUptime : nil
        var began: TimeInterval?, ended: TimeInterval?
        let outcome = Result<StageWindowPhysicalObservation, Error> {
            try Task.checkCancellation()
            // This reader belongs to exactly one retained AX object. Verify the
            // original process here, immediately before its read. Sibling readers
            // never share mutable identity state or block the input actor.
            let id = retained.id
            try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: retained.bundle,
                           find: { $0 == id.pid ? retained.application : nil })
            guard let live = owner.verifiedIdentity, live.image == retained.image,
                  live.digest == retained.digest else { throw StageSwitchError.ownership }
            try Task.checkCancellation()
            if tracing { began = ProcessInfo.processInfo.systemUptime }
            defer { if tracing { ended = ProcessInfo.processInfo.systemUptime } }
            return try StageWindowPhysicalReader.read(id, original: retained.original.element, home: home,
                retainedStandardWindow: true, allowMinimizedWithoutDescription: allowMinimizedWithoutDescription)
        }
        return .init(outcome: outcome, actorEnteredUptime: entered,
            nativeBeganUptime: began, nativeEndedUptime: ended,
            actorFinishedUptime: tracing ? ProcessInfo.processInfo.systemUptime : nil)
    }
}

package struct StagePreparedHostWindow: Sendable {
    fileprivate let id: ManagedWindowID, original: StageOriginalAXReceiver, bundle: String
    // AppKit declares NSRunningApplication Sendable; its live properties are
    // atomic. The mutable OrdinaryOwnerIdentity remains local to each actor.
    fileprivate let application: NSRunningApplication
    fileprivate let image: OrdinaryProcessImage, digest: Data
}

@MainActor package final class StageHostWindow {
    package let id: ManagedWindowID
    private let access: StageHostAccess, owner: OrdinaryOwnerIdentity, bundle: String, monitor: WindowMonitor
    private let home: OrdinaryDesktopIdentity, engine: StageEngineOwner, lifetime: UUID?
    package var engineOwner: StageEngineOwner { engine }
    private var creation: CreatedWindowWatch?
    private var spent = Set<UUID>()
    private let retainedElement: AXUIElement
    /// Notification subscriptions retain the already bound original. Consumers
    /// may read it, but must not change its bind-time messaging timeout or write
    /// window state outside this monitor's controlled operations.
    package var notificationReceiver: AXUIElement { retainedElement }
    package func matchesRetainedReceiver(_ original: AXUIElement) -> Bool {
        CFEqual(retainedElement, original)
    }
    private let physicalReader: StageHostPhysicalReader
    private enum AccessPhase { case idle, reading, writing }
    private var accessPhase: AccessPhase = .idle

    struct PrimitiveFence {
        let deadline: TimeInterval, originalInput: [UInt32]
        private(set) var steps = 0
        init(now: TimeInterval, input: [UInt32]) { deadline = now + 5; originalInput = input }
        func check(now: TimeInterval, input: [UInt32], current: Bool,
                   unwritten: (owner: StageEngineOwner, command: StageWindowCommand)? = nil) throws {
            guard current, now < deadline, !originalInput.isEmpty, input == originalInput, steps < 8 else {
                if !current, steps == 0, let unwritten {
                    throw UnsubmittedStageOrdinaryCommand(owner: unwritten.owner, command: unwritten.command)
                }
                throw StageSwitchError.interrupted
            }
        }
        mutating func next() { steps += 1 }
    }

    static func matches(_ command: StageWindowCommand, id: ManagedWindowID, lifetime: UUID?,
                        home: OrdinaryDesktopIdentity, owner: StageEngineOwner) -> Bool {
        guard let lifetime, let record = UInt64(home.record), record > 0, command.before.lifetime == lifetime,
              !command.restoring, command.generation == owner.generation,
              command.before.window == .init(pid: id.pid, birth: id.launch, number: id.number), command.before.visibility == .visible,
              command.scope.display == UUID(uuidString: home.display), command.scope.nativeSpace == home.uuid,
              command.nativeID == record else { return false }
        switch command.action { case .focus, .place: return true; default: return false }
    }

    /// Retain the exact original receiver and owner. The sole Witness caller
    /// then observes every binding together before publishing its first sample;
    /// taking and discarding another full physical sample here repeats that work.
    package static func bind(_ window: NativeSpaceWindow, lifetime: UUID, home: OrdinaryDesktopIdentity,
                             engine: StageEngineOwner, access: StageHostAccess) async throws -> StageHostWindow {
        let originals = try await prepareOriginals([window], access: access)
        guard let prepared = originals[window] else { throw StageSwitchError.ownership }
        return try bindPrepared(prepared, window: window, lifetime: lifetime, home: home, engine: engine, access: access)
    }

    /// One live owner brackets the full AX census and role reads. The map
    /// omits only positively classified nonordinary receivers. Every retained
    /// receiver still has a fresh owner check at handoff and its original
    /// physical sample before any write.
    package static func prepareOriginals(_ targets: [NativeSpaceWindow], access: StageHostAccess)
        async throws -> [NativeSpaceWindow: StagePreparedHostWindow] {
        guard let first = targets.first, !Task.isCancelled else { throw StageSwitchError.interrupted }
        try access.check()
        let work = Task.detached(priority: .userInitiated) {
            var active = first
            var phase = "preparation-access"
            do {
                try Task.checkCancellation()
                try access.check()
                phase = "preparation-application"
                let (owner, bundle) = try StageHostAccess.checkedApplication(first)
                guard let application = owner.retainedApplication as? NSRunningApplication,
                      let identity = owner.verifiedIdentity else { throw StageSwitchError.ownership }
                phase = "preparation-list"
                let receivers = try StageHostAccess.resolveOriginals(targets, list: windows, identify: number)
                var result = [NativeSpaceWindow: StagePreparedHostWindow]()
                for window in targets {
                    active = window
                    try Task.checkCancellation()
                    phase = "preparation-role"
                    guard let element = receivers[window] else { throw StageSwitchError.incomplete }
                    let ordinary = try StageHostAccess.role(element)
                    guard number(element) == window.number else { throw StageSwitchError.ownership }
                    if ordinary {
                        let id = ManagedWindowID(pid: window.pid, launch: window.birth, number: window.number, element: UUID())
                        result[window] = StagePreparedHostWindow(id: id, original: .init(element: element), bundle: bundle,
                            application: application, image: identity.image, digest: identity.digest)
                    }
                }
                phase = "preparation-owner-after"
                try checkOwner(owner, pid: first.pid, launch: first.birth, bundle: bundle)
                try access.check()
                return result
            } catch {
                traceBindingFailure(active, phase: phase, error: error)
                throw error
            }
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    package static func bindPrepared(_ prepared: StagePreparedHostWindow, window: NativeSpaceWindow,
        lifetime: UUID, home: OrdinaryDesktopIdentity, engine: StageEngineOwner, access: StageHostAccess) throws -> StageHostWindow {
        var phase = "handoff-identity", completed = false
        defer { if !completed { traceBindingFailure(window, phase: phase, error: nil) } }
        guard !Task.isCancelled, prepared.id.pid == window.pid, prepared.id.launch == window.birth,
              prepared.id.number == window.number else { throw StageSwitchError.interrupted }
        phase = "handoff-access"
        try access.check()
        // Create this actor's mutable owner using the already verified AppKit
        // reference, then run all fresh owner checks. A second PID lookup can
        // transiently omit the same live app. The original AX receiver also
        // crosses directly; neither object is rediscovered after the handoff.
        let owner = OrdinaryOwnerIdentity()
        phase = "handoff-owner"
        try checkOwner(owner, pid: window.pid, launch: window.birth, bundle: prepared.bundle,
                       find: { $0 == window.pid ? prepared.application : nil })
        guard let identity = owner.verifiedIdentity else { throw StageSwitchError.ownership }
        // verify already bracketed this live digest with kernel image reads.
        // Compare that same complete observation with the prepared one instead
        // of asking Security and the kernel for a second identical observation.
        phase = "handoff-image"
        guard identity.image == prepared.image else { throw StageSwitchError.ownership }
        phase = "handoff-signature"
        guard identity.digest == prepared.digest else { throw StageSwitchError.ownership }
        completed = true
        return StageHostWindow(prepared, owner: owner, lifetime: lifetime, home: home, engine: engine, access: access)
    }

    nonisolated private static func traceBindingFailure(_ window: NativeSpaceWindow, phase: String, error: (any Error)?) {
        guard ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil else { return }
        var facts: [String: Any] = ["event": "stageHostBindingRejected", "phase": phase,
            "pid": window.pid, "birth": window.birth, "window": window.number,
            "uptime": ProcessInfo.processInfo.systemUptime]
        if let error { facts["errorType"] = String(reflecting: type(of: error)); facts["error"] = String(describing: error) }
        if var data = try? JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys]) {
            data.append(0x0a); try? FileHandle.standardError.write(contentsOf: data)
        }
    }

    private init(_ prepared: StagePreparedHostWindow, owner: OrdinaryOwnerIdentity,
                 lifetime: UUID?, home: OrdinaryDesktopIdentity, engine: StageEngineOwner, access: StageHostAccess) {
        let id = prepared.id, bundle = prepared.bundle, original = prepared.original.element
        self.id = id; self.bundle = bundle; self.owner = owner; self.lifetime = lifetime
        self.home = home; self.engine = engine; self.access = access
        monitor = WindowMonitor(id: id, bundle: bundle, element: original, parent: getppid(), owner: owner, signalParent: false)
        retainedElement = original
        physicalReader = StageHostPhysicalReader(prepared)
    }

    package func layoutConstraint(preferences: WorkspacePreferences, area: SurfaceRect) throws -> StageWindowLayoutConstraint? {
        guard accessPhase == .idle else { throw StageSwitchError.interrupted }
        try access.check()
        try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: bundle)
        guard number(retainedElement) == id.number else { throw StageSwitchError.ownership }
        let rule = preferences.applicationLayouts?[bundle] ?? .automatic
        let natural = rule == .naturalSize || preferences.excludedApps.contains(bundle) ||
            (rule == .automatic && bundle == "com.apple.systempreferences")
        if natural {
            // This member keeps its real frame. Missing sizing attributes must
            // not prevent the other members from receiving their first layout.
            try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: bundle)
            return .init(canResize: false, preservesNaturalSize: true)
        }
        var position: DarwinBoolean = false, size: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(retainedElement, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementIsAttributeSettable(retainedElement, kAXSizeAttribute as CFString, &size) == .success else { return nil }
        guard position.boolValue && size.boolValue else {
            try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: bundle)
            return .init(canResize: false)
        }
        let minimum = OrdinaryMinimumEvidence.read(retainedElement)
        let floor: CGSize
        switch minimum {
        case .published(let value): floor = value
        case .unpublished: floor = .init(width: 1, height: 1)
        case .unreadable: return nil
        }
        try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: bundle)
        let preferred = rule == .centered ? SurfaceRect(width: area.width * 0.75, height: area.height * 0.75) : nil
        return .init(canResize: true,
                     minimumWidth: floor.width, minimumHeight: floor.height, preferredSize: preferred)
    }

    package func observation(home: OrdinaryDesktopIdentity) throws -> StageWindowPhysicalObservation {
        guard accessPhase != .reading else { throw StageSwitchError.interrupted }
        try access.check()
        guard self.home == home, monitor.canListAgain else { throw StageSwitchError.ownership }
        try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: bundle)
        let sample = try StageWindowPhysicalReader.read(id, original: monitor.element, home: home,
            retainedStandardWindow: true, allowMinimizedWithoutDescription: true)
        try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: bundle)
        return sample
    }

    /// Keep native AX/CG/Space IPC off the UI executor without sharing mutable
    /// observer or process-binding state. The same original AX receiver is used
    /// for every read, including while its owner's AXWindows list is empty.
    package func observationAsync(home: OrdinaryDesktopIdentity, allowMinimizedWithoutDescription: Bool = true)
        async throws -> StageWindowPhysicalObservation {
        let tracing = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil
        let began = tracing ? ProcessInfo.processInfo.systemUptime : 0
        var phase = "entry", rejection: String?, checks = [String: Bool](), completed = false
        var phaseBegan = began, phaseMS = [String: Double]()
        var submittedUptime: TimeInterval?, resumedUptime: TimeInterval?
        var physicalRead: StageHostPhysicalReadResult?
        func enter(_ next: String) {
            if tracing {
                let now = ProcessInfo.processInfo.systemUptime
                phaseMS[phase] = (now - phaseBegan) * 1000
                phaseBegan = now
            }
            phase = next
        }
        func checked(_ value: Bool, _ name: String) -> Bool {
            checks[phase + "/" + name] = value
            if !value { rejection = name }
            return value
        }
        defer {
            if tracing {
                let ended = ProcessInfo.processInfo.systemUptime
                phaseMS[phase] = (ended - phaseBegan) * 1000
                var facts: [String: Any] = ["event": completed ? "stageHostObservationCompleted" : "stageHostObservationRejected", "phase": phase,
                    "pid": id.pid, "birth": id.launch, "window": id.number, "checks": checks,
                    "completed": completed, "phaseMS": phaseMS, "timingsAreWallClock": true,
                    "beganUptime": began, "uptime": ended, "durationMS": (ended - began) * 1000]
                if let rejection { facts["guardRejection"] = rejection }
                if let submittedUptime { facts["actorSubmittedUptime"] = submittedUptime }
                if let resumedUptime { facts["mainActorResumedUptime"] = resumedUptime }
                if let physicalRead {
                    if let entered = physicalRead.actorEnteredUptime {
                        facts["actorEnteredUptime"] = entered
                        if let submittedUptime { facts["actorQueueMS"] = (entered - submittedUptime) * 1000 }
                    }
                    if let nativeBegan = physicalRead.nativeBeganUptime {
                        facts["nativeBeganUptime"] = nativeBegan
                        if let entered = physicalRead.actorEnteredUptime {
                            facts["readerOwnerCheckMS"] = (nativeBegan - entered) * 1000
                        }
                    }
                    if let nativeEnded = physicalRead.nativeEndedUptime {
                        facts["nativeEndedUptime"] = nativeEnded
                        if let nativeBegan = physicalRead.nativeBeganUptime {
                            facts["nativeReadMS"] = (nativeEnded - nativeBegan) * 1000
                        }
                    }
                    if let finished = physicalRead.actorFinishedUptime {
                        facts["actorFinishedUptime"] = finished
                        if let resumedUptime { facts["actorToMainActorMS"] = (resumedUptime - finished) * 1000 }
                    }
                }
                if var data = try? JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys]) {
                    data.append(0x0a); try? FileHandle.standardError.write(contentsOf: data)
                }
            }
        }
        guard checked(!Task.isCancelled, "not-cancelled"), checked(accessPhase == .idle, "idle"),
              checked(self.home == home, "home"), checked(monitor.canListAgain, "can-list-again") else {
            throw StageSwitchError.interrupted
        }
        enter("access-before")
        try access.check()
        accessPhase = .reading
        defer { accessPhase = .idle }
        enter("physical-await")
        if tracing { submittedUptime = ProcessInfo.processInfo.systemUptime }
        let read = await physicalReader.read(home: home,
            allowMinimizedWithoutDescription: allowMinimizedWithoutDescription, tracing: tracing)
        if tracing {
            resumedUptime = ProcessInfo.processInfo.systemUptime
            physicalRead = read
        }
        let sample = try read.outcome.get()
        enter("return")
        guard checked(!Task.isCancelled, "not-cancelled"), checked(accessPhase == .reading, "reading"),
              checked(self.home == home, "home"), checked(monitor.canListAgain, "can-list-again") else {
            throw StageSwitchError.interrupted
        }
        enter("access-after")
        try access.check()
        enter("owner-after")
        try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: bundle)
        completed = true
        return sample
    }

    package func departure() throws -> StageWindowDeparture? {
        guard accessPhase == .idle else { throw StageSwitchError.interrupted }
        try access.check()
        guard let lifetime else { return nil }
        return StageWindowDeparture.confirmed(try monitor.stageClosure(), original: id, lifetime: lifetime)
    }

    /// After the Spaces engine releases its leases, independently confirm the exact bound
    /// window's return even if a desktop gesture or native overview has changed what is current.
    /// An absent/invalid AX element is not a successful return; departure() supplies separate
    /// positive closure evidence. A failed yellow-button transaction may retain native minimization.
    package func returnedHome(home: OrdinaryDesktopIdentity, frame: SurfaceRect, allowMinimized: Bool = false,
                              requireCGFrameMatch: Bool = false,
                              rejected: ((String, [String: Any]) -> Void)? = nil) -> Bool {
        var phase = "entry", checks = [String: Bool](), completed = false
        var physicalReturned: Bool?, errorType: String?
        func enter(_ step: String) { if rejected != nil { phase = step } }
        func checked(_ value: Bool, _ step: String) -> Bool {
            if rejected != nil { phase = step; checks[step] = value }
            return value
        }
        defer {
            if !completed, let rejected {
                var facts: [String: Any] = ["checks": checks,
                    "physicalReturned": physicalReturned.map { $0 as Any } ?? NSNull(),
                    "boundLifetime": lifetime.map { $0.uuidString as Any } ?? NSNull()]
                if let errorType { facts["errorType"] = errorType }
                rejected("monitor/" + phase, facts)
            }
        }
        do {
            guard checked(accessPhase == .idle, "idle") else { return false }
            enter("access-before")
            try access.check()
            guard checked(self.home == home, "home"), checked(lifetime != nil, "lifetime"),
                  checked(monitor.canListAgain, "can-list-again") else { return false }
            enter("owner-before")
            try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: bundle)
            enter("physical")
            let returned = try StageWindowPhysicalReader.returnedHome(id, original: monitor.element, home: home,
                frame: frame, allowMinimized: allowMinimized, retainedStandardWindow: true,
                requireCGFrameMatch: requireCGFrameMatch, rejected: rejected)
            physicalReturned = returned
            enter("owner-after")
            try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: bundle)
            enter("access-after")
            try access.check()
            completed = returned
            enter(returned ? "complete" : "physical-rejected")
            return returned
        } catch {
            if rejected != nil { errorType = String(reflecting: type(of: error)) }
            return false
        }
    }

    /// Read-only completion of a positively observed native full-screen handoff.
    /// Never replace the retained AX object, infer a frame from the old journal,
    /// or accept transformed CG geometry as a new ordinary layout.
    package func returnedFullScreenFrame(home: OrdinaryDesktopIdentity,
                                        rejected: ((String, [String: Any]) -> Void)? = nil) -> SurfaceRect? {
        guard accessPhase == .idle, self.home == home, lifetime != nil, monitor.canListAgain else { return nil }
        do { try access.check() } catch { return nil }
        guard let fields = OrdinaryFocusAttributes(monitor.element, retainedStandardWindow: true),
              let frame = StageWindowPhysicalReader.coldReturnFrame(fields.frame, matching: nil),
              returnedHome(home: home, frame: frame, requireCGFrameMatch: true, rejected: rejected) else { return nil }
        return frame
    }

    package func beginCreation(_ token: UUID) throws {
        guard accessPhase == .idle else { throw StageSwitchError.interrupted }
        let observed = try observation(home: home)
        guard lifetime != nil, observed.onscreen, !observed.minimized, observed.membership == UInt64(home.record),
              observed.focus == .init(pid: id.pid, birth: id.launch, number: id.number) else { throw StageSwitchError.ownership }
        creation = try CreatedWindowWatch(anchor: id, grant: token, focusedOriginal: monitor.element, stageHome: home)
    }

    package func endCreation(_ token: UUID) { if creation?.grant == token { creation = nil } }

    package func retainsCreation(_ token: UUID) -> Bool {
        monitor.canListAgain && creation?.grant == token && creation?.isUsable == true
    }

    package func nextCreation(_ token: UUID) throws -> StageHostWindow? {
        guard accessPhase == .idle else { throw StageSwitchError.interrupted }
        try access.check()
        try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: bundle)
        guard let creation, creation.grant == token, creation.anchor == id, monitor.canListAgain else { throw StageSwitchError.ownership }
        guard let (original, n) = try creation.take() else { return nil }
        return try createdWindow(original: original, number: n)
    }

    /// Binds the exact AX object retained by the existing application observer.
    /// This is read-only; the caller still needs both full arrival observations.
    package func createdWindow(original: AXUIElement, number n: UInt32) throws -> StageHostWindow {
        guard accessPhase == .idle, lifetime != nil, monitor.canListAgain, n > 0, n != id.number else {
            throw StageSwitchError.ownership
        }
        try access.check()
        try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: bundle)
        var pid: pid_t = 0
        // A notification can use a shorter read budget. Bind its exact receiver
        // with the ordinary window policy, independently of AXWindows wrappers.
        guard AXUIElementSetMessagingTimeout(original, 0.18) == .success,
              AXUIElementGetPid(original, &pid) == .success, pid == id.pid,
              number(original) == n else { throw StageSwitchError.ownership }
        let matches = try windows(id.pid).filter { number($0) == n }
        guard matches.count == 1, CFEqual(matches[0], original) else { throw StageSwitchError.ownership }
        guard let application = owner.retainedApplication as? NSRunningApplication,
              let identity = owner.verifiedIdentity else { throw StageSwitchError.ownership }
        let childID = ManagedWindowID(pid: id.pid, launch: id.launch, number: n, element: UUID())
        let prepared = StagePreparedHostWindow(id: childID, original: .init(element: original), bundle: bundle,
            application: application, image: identity.image, digest: identity.digest)
        let child = StageHostWindow(prepared, owner: owner, lifetime: nil, home: home, engine: engine, access: access)
        let sample = try child.observation(home: home)
        guard sample.onscreen, !sample.minimized, sample.membership == UInt64(home.record) else { throw StageSwitchError.ownership }
        return child
    }

    /// Limits are identical for placement and focus. Every AX primitive rechecks the original
    /// intent and actual HID counters immediately before the existing physical verification.
    @discardableResult
    package func perform(_ command: StageWindowCommand, scope: OrdinaryFocusScope, coordinatedReadback: Bool = false,
                         expectedFocus: NativeSpaceWindow? = nil,
                         expectedFocusEndpoint: StageNativeFocusEndpoint? = nil,
                         current: @escaping @MainActor () -> Bool) async throws -> StageWindowPhysicalObservation {
        guard case .place(let target) = command.action else {
            guard let observed = try performFocus(command, scope: scope, expectedFocus: expectedFocus,
                                                   expectedFocusEndpoint: expectedFocusEndpoint,
                                                   deferringVisibleFocus: false, current: current)
            else { throw StageSwitchError.incomplete }
            return observed
        }
        guard accessPhase == .idle else { throw StageSwitchError.interrupted }
        accessPhase = .writing
        defer { accessPhase = .idle }
        guard let prepared = try preparePrimitive(command, scope: scope, expectedFocus: expectedFocus,
                                                   expectedFocusEndpoint: expectedFocusEndpoint,
                                                   deferringVisibleFocus: false, current: current)
        else { throw StageSwitchError.incomplete }
        let first = prepared.first
        var fence = prepared.fence
        func permit() throws { try checkPrimitive(fence, command: command, current: current) }
        try permit()
        try monitor.bindDesktop(home)
        let landed = try await monitor.writeStage(from: first.frame, to: target, expectedFocus: first.focus,
            coordinatedReadback: coordinatedReadback, deadline: fence.deadline,
            permit: { try permit(); fence.next() }, readPermit: { try permit() }, confirmedStep: { _ in })
        guard landed.first.id == id, landed.second.id == id, let actual = landed.second.cgFrame,
              landed.first.cgFrame == actual, landed.first.axFrame == actual, landed.second.axFrame == actual,
              OrdinaryGeometryReadback.matchesInwardSize(actual, requested: target)
        else { throw StageSwitchError.incomplete }
        return try finishPrimitive(command, fence: fence, placedFrame: actual, expectedFocus: expectedFocus, current: current)
    }

    /// A visible-member click can return to ordinary group selection only before
    /// entering any AX primitive. The first real observation is reused below;
    /// an attempted focus, its readback, or later input is never retried here.
    package func focusVisibleMember(_ command: StageWindowCommand, scope: OrdinaryFocusScope,
                                    expectedFocus: NativeSpaceWindow, current: @escaping @MainActor () -> Bool) throws -> Bool {
        guard command.action == .focus else { throw StageSwitchError.ownership }
        return try performFocus(command, scope: scope, expectedFocus: expectedFocus,
                                expectedFocusEndpoint: nil,
                                deferringVisibleFocus: true, current: current) != nil
    }

    static func matchesVisibleFocus(_ observed: StageWindowPhysicalObservation, command: StageWindowCommand,
                                    id: ManagedWindowID, expectedFocus: NativeSpaceWindow?) -> Bool {
        command.action == .focus && expectedFocus != nil && observed.id == id && observed.onscreen && !observed.minimized &&
            observed.membership == command.nativeID && observed.frame == command.before.frame && observed.focus == expectedFocus
    }

    private func checkPrimitive(_ fence: PrimitiveFence, command: StageWindowCommand,
                                current: @MainActor () -> Bool) throws {
        try access.check()
        try fence.check(now: ProcessInfo.processInfo.systemUptime, input: WindowSelectionInput.counters(), current: current(),
                        unwritten: (engine, command))
    }

    private func preparePrimitive(_ command: StageWindowCommand, scope: OrdinaryFocusScope,
                                  expectedFocus: NativeSpaceWindow?, expectedFocusEndpoint: StageNativeFocusEndpoint?,
                                  deferringVisibleFocus: Bool,
                                  current: @MainActor () -> Bool) throws -> (first: StageWindowPhysicalObservation, fence: PrimitiveFence)? {
        guard Self.matches(command, id: id, lifetime: lifetime, home: home, owner: engine), scope.desktop == home,
              current() else { throw StageSwitchError.ownership }
        try access.check()
        let fence = PrimitiveFence(now: ProcessInfo.processInfo.systemUptime, input: WindowSelectionInput.counters())
        let first: StageWindowPhysicalObservation
        do { first = try observation(home: home) }
        catch {
            guard deferringVisibleFocus, !Task.isCancelled, current() else { throw error }
            return nil
        }
        if deferringVisibleFocus,
           !Self.matchesVisibleFocus(first, command: command, id: id, expectedFocus: expectedFocus) { return nil }
        if let expectedFocus {
            guard first.focus == expectedFocus else { throw StageSwitchError.interrupted }
        }
        if let expectedFocusEndpoint {
            guard first.nativeFocusEndpoint == expectedFocusEndpoint else { throw StageSwitchError.interrupted }
        }
        guard first.onscreen, !first.minimized, first.id == id, first.membership == command.nativeID,
              first.frame == command.before.frame, spent.insert(command.intent).inserted else { throw StageSwitchError.ownership }
        return (first, fence)
    }

    private func performFocus(_ command: StageWindowCommand, scope: OrdinaryFocusScope,
                              expectedFocus: NativeSpaceWindow?, expectedFocusEndpoint: StageNativeFocusEndpoint?,
                              deferringVisibleFocus: Bool,
                              current: @escaping @MainActor () -> Bool) throws -> StageWindowPhysicalObservation? {
        guard command.action == .focus else { throw StageSwitchError.ownership }
        guard accessPhase == .idle else { throw StageSwitchError.interrupted }
        accessPhase = .writing
        defer { accessPhase = .idle }
        guard let prepared = try preparePrimitive(command, scope: scope, expectedFocus: expectedFocus,
                                                   expectedFocusEndpoint: expectedFocusEndpoint,
                                                   deferringVisibleFocus: deferringVisibleFocus, current: current) else { return nil }
        let first = prepared.first
        var fence = prepared.fence
        let deadline = fence.deadline
        func permit() throws { try checkPrimitive(fence, command: command, current: current) }
        try permit()
        let raiseResult: ((AXError) -> Void)?
        if ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil {
            raiseResult = { result in
                // Called only after the actual AXRaise invocation returns,
                // including an error. No extra read supplies these facts.
                let facts: [String: Any] = ["event": "stageHostFocusRaise", "phase": "returned",
                    "intent": command.intent.uuidString, "generation": command.generation.uuidString,
                    "pid": self.id.pid, "birth": self.id.launch, "window": self.id.number,
                    "primitiveOrdinal": fence.steps, "attempted": true, "axError": result.rawValue,
                    "uptime": ProcessInfo.processInfo.systemUptime]
                if var data = try? JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys]) {
                    data.append(0x0a); try? FileHandle.standardError.write(contentsOf: data)
                }
            }
        } else { raiseResult = nil }
        try focusCurrentWindow(id: id, element: monitor.element, owner: owner, bundle: bundle, frame: first.frame,
                               display: home.display, deadline: deadline, space: home.record, scope: scope,
                               windowlessHelper: false, requireRaise: true, raiseResult: raiseResult) {
            try permit(); fence.next()
        }
        return try finishPrimitive(command, fence: fence, placedFrame: nil, expectedFocus: expectedFocus, current: current)
    }

    private func finishPrimitive(_ command: StageWindowCommand, fence: PrimitiveFence, placedFrame: SurfaceRect?,
                                 expectedFocus: NativeSpaceWindow?, current: @MainActor () -> Bool) throws -> StageWindowPhysicalObservation {
        let window = NativeSpaceWindow(pid: id.pid, birth: id.launch, number: id.number)
        let last = try observation(home: home)
        guard current(), ProcessInfo.processInfo.systemUptime < fence.deadline, WindowSelectionInput.counters() == fence.originalInput,
              last.id == id, last.onscreen, !last.minimized,
              last.membership == command.nativeID else { throw StageSwitchError.interrupted }
        switch command.action {
        case .focus: guard last.focus == window else { throw StageSwitchError.incomplete }
        case .place:
            guard let placedFrame, last.frame == placedFrame,
                  expectedFocus.map({ last.focus == $0 }) != false else { throw StageSwitchError.incomplete }
        default: throw StageSwitchError.ownership
        }
        return last
    }
}
