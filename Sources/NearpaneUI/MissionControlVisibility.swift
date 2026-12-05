import AppKit
import ApplicationServices
import NearpaneCore
import Security

/// AppKit has no Mission Control entry/exit notification. These are observations of the
/// signed Dock's direct AX children, not assertions about another app's foreground state.
enum MissionControlVisibility: String, Sendable {
    case ordinary, exposed, unknown

    enum Child { case overview, dockList, other }

    static func overviewChild(identifier: String) -> Child? {
        switch identifier {
        case "mc", "appexpose": .overview
        default: nil
        }
    }

    static func classify(_ children: [Child]) -> Self {
        let overviews = children.filter { $0 == .overview }.count
        if overviews == 1 { return .exposed }
        if overviews == 0 && children.contains(.dockList) { return .ordinary }
        return .unknown
    }
}

/// Only the observed "mc" / "appexpose" identifiers and the ordinary Dock list role are used. Never
/// descend into that list or fetch names, titles, documents, geometry, or content.
final class MissionControlVisibilityReader: @unchecked Sendable {
    // Dock AX is synchronous IPC. A private queue keeps it off both AppKit and
    // Swift's cooperative pool, where blocking desktop-reader work used to delay
    // this ownership observation long enough to revoke an otherwise valid click.
    // All mutable state below is confined to this one serial queue.
    private let queue = DispatchQueue(label: "com.holdsnow.nearpane.dock-observation", qos: .userInitiated)
    private var verifiedDock: OrdinaryProcessImage?
    private var verifiedRoot: AXUIElement?
    private let injectedSample: (@Sendable () -> (MissionControlVisibility, String))?
    private static let executable = "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock"
    private static let identifier = "com.apple.dock"

    typealias Reading = (visibility: MissionControlVisibility, evidence: String, startUptime: TimeInterval, endUptime: TimeInterval)

    /// One in-flight poll's result, available before its awaiting actor resumes.
    /// It cannot replace a consumed result or retain a last-good observation.
    final class PollCompletion: @unchecked Sendable {
        private enum State { case waiting, ready(Reading), consumed }
        private let lock = NSLock()
        private var state: State = .waiting

        func store(_ reading: Reading) {
            lock.lock(); defer { lock.unlock() }
            guard case .waiting = state else { return }
            state = .ready(reading)
        }

        func take() -> Reading? {
            lock.lock(); defer { lock.unlock() }
            guard case let .ready(reading) = state else { return nil }
            state = .consumed
            return reading
        }
    }

    init(sample: (@Sendable () -> (MissionControlVisibility, String))? = nil) {
        injectedSample = sample
    }

    func read(completion: PollCompletion? = nil) async -> Reading {
        await withCheckedContinuation { continuation in
            enqueue(completion: completion) { continuation.resume(returning: $0) }
        }
    }

    /// Submit on the calling turn. A periodic poll must reach the native queue
    /// before scheduling its UI delivery; otherwise a busy UI can defer the
    /// observation itself even though this dedicated queue is idle.
    func enqueue(completion: PollCompletion? = nil,
                 deliver: @escaping @Sendable (Reading) -> Void) {
        queue.async { [self] in
            let start = ProcessInfo.processInfo.systemUptime
            let result = injectedSample.map { $0() } ?? sampleDock()
            let reading: Reading = (result.0, result.1, start, ProcessInfo.processInfo.systemUptime)
            completion?.store(reading)
            deliver(reading)
        }
    }

    /// Boundary recovery needs a fresh observation without yielding its actor
    /// between checking the recovery journal and changing the same window.
    func readSynchronously() -> Reading {
        queue.sync {
            let start = ProcessInfo.processInfo.systemUptime
            let result = injectedSample.map { $0() } ?? sampleDock()
            return (result.0, result.1, start, ProcessInfo.processInfo.systemUptime)
        }
    }

    private func sampleDock() -> (visibility: MissionControlVisibility, evidence: String) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard AXIsProcessTrusted() else { return (.unknown, "accessibilityUnavailable") }
        func registered() -> [pid_t] {
            NSRunningApplication.runningApplications(withBundleIdentifier: Self.identifier).map(\.processIdentifier)
        }
        let pollClock = ContinuousClock.now
        let pollBegan = ProcessInfo.processInfo.systemUptime
        let pids = registered()
        var gap: RegistrationGap?
        var originalRoot: AXUIElement?
        defer {
            if let gap { Task { @MainActor in gap.trace() } }
        }
        var image: OrdinaryProcessImage?
        var failure = "registration"
        if pids.count == 1, pids[0] > 1 {
            do { image = try OrdinaryProcessImage.read(pids[0]) }
            catch { failure = error.localizedDescription }
        }
        if image == nil, let prior = verifiedDock, let receiver = verifiedRoot,
           Self.mayRecheck(pids, original: prior.pid) {
            var owner: pid_t = 0
            let ax = AXUIElementGetPid(receiver, &owner)
            let sameReceiver = ax == .success && owner == prior.pid && CFEqual(receiver, AXUIElementCreateApplication(prior.pid))
            let fresh = sameReceiver ? registered() : []
            var imageAttempted = false
            var sameLiveImage: Bool?
            if fresh == [prior.pid] {
                do {
                    imageAttempted = true
                    let current = try OrdinaryProcessImage.read(prior.pid)
                    sameLiveImage = current == prior
                    if current == prior { image = current }
                    else { failure = "originalDockImageChanged" }
                } catch { failure = error.localizedDescription }
            } else if Self.isOriginalRegistrationGap(first: pids, second: fresh, sameReceiver: sameReceiver) {
                var check = RegistrationGap(prior: prior, pollBegan: pollBegan)
                check.checkOpening(now: { ProcessInfo.processInfo.systemUptime },
                    readImage: OrdinaryProcessImage.read, signature: Self.appleDockSignature,
                    registered: registered)
                imageAttempted = check.openingImageRead
                sameLiveImage = check.sameOpeningImage
                if check.openingConfirmed {
                    image = prior
                    originalRoot = receiver
                } else { failure = check.stage }
                gap = check
            }
            let reason = failure, recovered = image != nil, observedOwner = owner
            let attempted = imageAttempted, matched = sameLiveImage
            Task { @MainActor in
                IndependentStageTrace.record("dock-original-registration-recheck", [
                    "originalPID": prior.pid, "originalBirth": prior.launch, "originalInode": prior.inode,
                    "firstCount": pids.count, "freshCount": fresh.count, "receiverResult": ax.rawValue,
                    "receiverPID": observedOwner, "sameReceiver": sameReceiver, "imageAttempted": attempted,
                    "sameLiveImage": matched as Any? ?? NSNull(), "registrationRecovered": recovered,
                    "firstPID": pids.first ?? 0, "freshPID": fresh.first ?? 0, "detail": reason])
            }
        }
        guard let image, image.executable.path == Self.executable else {
            verifiedDock = nil
            verifiedRoot = nil
            return (.unknown, "uniqueDockProcessOrExecutableUnconfirmed:count=\(pids.count),detail=\(failure)")
        }
        let pid = image.pid
        if verifiedDock != image {
            verifiedRoot = nil
            guard Self.appleDockSignature(pid) == errSecSuccess else { verifiedDock = nil; return (.unknown, "dockSignatureUnconfirmed") }
            verifiedDock = image
        }
        let root = AXUIElementCreateApplication(pid)
        guard AXUIElementSetMessagingTimeout(root, 0.12) == .success, Self.owned(root, by: pid) else { return (.unknown, "dockAXRootUnconfirmed") }
        verifiedRoot = root
        let began = originalRoot == nil ? ContinuousClock.now : pollClock
        if let originalRoot, var check = gap {
            let observation = check.observeChildren({ sampleChildren(root, image: image, began: began) }, closing: { proof in
                var closingOwner: pid_t = 0
                let error = AXUIElementGetPid(originalRoot, &closingOwner)
                proof.checkClosing(now: { ProcessInfo.processInfo.systemUptime }, rootError: error.rawValue, rootPID: closingOwner,
                    sameRoot: CFEqual(originalRoot, root), registered: registered, readImage: OrdinaryProcessImage.read)
            })
            gap = check
            return observation
        }
        return sampleChildren(root, image: image, began: began)
    }

    private func sampleChildren(_ root: AXUIElement, image: OrdinaryProcessImage, began: ContinuousClock.Instant)
        -> (visibility: MissionControlVisibility, evidence: String) {
        let pid = image.pid
        let attribute = kAXChildrenAttribute as CFString
        var count = 0
        var raw: CFArray?
        // Keep the original short-circuit query order and UNKNOWN decisions,
        // but identify the failed boundary without another AX request.
        let countResult = AXUIElementGetAttributeValueCount(root, attribute, &count)
        guard countResult == .success else {
            return (.unknown, "missingOrUnboundedDockChildren:countRead:ax=\(countResult.rawValue)")
        }
        guard (1...16).contains(count) else {
            return (.unknown, "missingOrUnboundedDockChildren:countOutOfBounds:count=\(count)")
        }
        let childrenResult = AXUIElementCopyAttributeValues(root, attribute, 0, count, &raw)
        guard childrenResult == .success else {
            return (.unknown, "missingOrUnboundedDockChildren:childrenRead:ax=\(childrenResult.rawValue)")
        }
        guard let children = raw as? [AXUIElement] else {
            return (.unknown, "missingOrUnboundedDockChildren:childrenType")
        }
        guard children.count == count else {
            return (.unknown, "missingOrUnboundedDockChildren:childCountMismatch:expected=\(count),actual=\(children.count)")
        }
        var states = [MissionControlVisibility.Child]()
        var overviewIdentifier: String?
        for child in children {
            guard Self.owned(child, by: pid), ContinuousClock.now - began < .milliseconds(240) else { return (.unknown, "childOwnerOrDeadlineUnconfirmed") }
            var value: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(child, kAXIdentifierAttribute as CFString, &value)
            if result == .success {
                guard let identifier = value as? String else { return (.unknown, "unexpectedChildIdentifierType") }
                if let overview = MissionControlVisibility.overviewChild(identifier: identifier) {
                    states.append(overview); overviewIdentifier = identifier; continue
                }
            } else if result != .noValue && result != .attributeUnsupported { return (.unknown, "childIdentifierReadFailed") }
            var role: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &role) == .success,
                  let name = role as? String else { return (.unknown, "childRoleReadFailed") }
            states.append(name == kAXListRole ? .dockList : .other)
        }
        var endCount = 0
        var endChildren: CFArray?
        guard AXUIElementGetAttributeValueCount(root, attribute, &endCount) == .success, endCount == count,
              AXUIElementCopyAttributeValues(root, attribute, 0, count, &endChildren) == .success,
              let raw, let endChildren, CFEqual(raw, endChildren), ContinuousClock.now - began < .milliseconds(300), (try? OrdinaryProcessImage.read(pid)) == image else { return (.unknown, "dockTreeGenerationOrDeadlineChanged") }
        switch MissionControlVisibility.classify(states) {
        // Keep the ordinary receipt tag compatible with existing admission
        // consumers; both overview identifiers have been excluded above.
        case .ordinary: return (.ordinary, "signedDockAXListWithoutMC")
        case .exposed: return (.exposed, overviewIdentifier == "appexpose" ? "signedDockAppExposeIdentifier" : "signedDockMCIdentifier")
        case .unknown: return (.unknown, "ambiguousOrUnrecognizedDockTree")
        }
    }

    static func mayRecheck(_ pids: [pid_t], original: pid_t) -> Bool {
        original > 1 && (pids.isEmpty || pids == [original])
    }

    private static func owned(_ element: AXUIElement, by pid: pid_t) -> Bool {
        var owner: pid_t = 0
        return AXUIElementGetPid(element, &owner) == .success && owner == pid
    }

    private static func appleDockSignature(_ pid: pid_t) -> OSStatus {
        var code: SecCode?, requirement: SecRequirement?
        let guest = SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &code)
        guard guest == errSecSuccess, let code else { return guest == errSecSuccess ? errSecInternalComponent : guest }
        let rule = SecRequirementCreateWithString("anchor apple and identifier \"com.apple.dock\"" as CFString, [], &requirement)
        guard rule == errSecSuccess, let requirement else { return rule == errSecSuccess ? errSecInternalComponent : rule }
        return SecCodeCheckValidity(code, [], requirement)
    }

    static func isOriginalRegistrationGap(first: [pid_t], second: [pid_t], sameReceiver: Bool) -> Bool {
        sameReceiver && first.isEmpty && second.isEmpty
    }

    struct RegistrationGap: Sendable {
        let prior: OrdinaryProcessImage
        let pollBegan: TimeInterval
        private(set) var stage = "originalDockImageUnavailable"
        private(set) var openingImageRead = false
        private var imageError: String?
        var sameOpeningImage: Bool? { before.map { $0 == prior } }
        private var before, after: OrdinaryProcessImage?
        private var signatureStatus: OSStatus?
        private var openingPIDs, closingPIDs: [pid_t]?
        private var rootStatus: Int32?, rootPID: pid_t?, rootSame: Bool?
        private var openingEnd: TimeInterval?, closingEnd: TimeInterval?
        var openingConfirmed: Bool { stage == "originalDockIdentityConfirmed" }

        init(prior: OrdinaryProcessImage, pollBegan: TimeInterval) {
            self.prior = prior; self.pollBegan = pollBegan
        }
        private mutating func inTime(_ now: TimeInterval) -> Bool {
            guard now >= pollBegan, now - pollBegan < 0.3 else { stage = "originalDockRegistrationDeadline"; return false }
            return true
        }
        mutating func checkOpening(now: () -> TimeInterval, readImage: (pid_t) throws -> OrdinaryProcessImage,
                                   signature: (pid_t) -> OSStatus, registered: () -> [pid_t]) {
            defer { openingEnd = now() }
            guard inTime(now()), prior.pid > 1, prior.executable.path == MissionControlVisibilityReader.executable else { return }
            openingImageRead = true
            do { before = try readImage(prior.pid) }
            catch { imageError = error.localizedDescription; return }
            guard before == prior, inTime(now()) else { return }
            stage = "originalDockAppleSignatureUnconfirmed"
            signatureStatus = signature(prior.pid)
            guard signatureStatus == errSecSuccess, inTime(now()) else { return }
            // Missing AppKit registration does not replace a positively matched
            // original kernel image, Apple signature and retained AX receiver.
            // A positive conflicting registration still rejects this original.
            stage = "originalDockRegistrationConflict"
            openingPIDs = registered()
            guard let openingPIDs, MissionControlVisibilityReader.mayRecheck(openingPIDs, original: prior.pid),
                  inTime(now()) else { return }
            stage = "originalDockIdentityConfirmed"
        }
        mutating func observeChildren(_ read: () -> (visibility: MissionControlVisibility, evidence: String),
                                      closing: (inout Self) -> Void) -> (visibility: MissionControlVisibility, evidence: String) {
            guard openingConfirmed else { return (.unknown, stage) }
            // Always obtain the current AX tree. Identity continuity alone
            // cannot declare ordinary: Mission Control/App Exposé still win.
            let observation = read()
            guard observation.visibility != .unknown else { return observation }
            closing(&self)
            return stage == "complete" ? observation : (.unknown, stage)
        }
        mutating func checkClosing(now: () -> TimeInterval, rootError: Int32, rootPID: pid_t, sameRoot: Bool,
                                   registered: () -> [pid_t], readImage: (pid_t) throws -> OrdinaryProcessImage) {
            defer { closingEnd = now() }
            self.rootStatus = rootError; self.rootPID = rootPID; self.rootSame = sameRoot
            guard openingConfirmed, inTime(now()) else { return }
            stage = "originalDockClosingReceiverUnconfirmed"
            guard rootError == AXError.success.rawValue, rootPID == prior.pid, sameRoot else { return }
            stage = "originalDockClosingRegistrationConflict"
            closingPIDs = registered()
            guard let closingPIDs, MissionControlVisibilityReader.mayRecheck(closingPIDs, original: prior.pid),
                  inTime(now()) else { return }
            stage = "originalDockClosingImageUnconfirmed"
            do { after = try readImage(prior.pid) }
            catch { imageError = error.localizedDescription; return }
            guard after == prior, inTime(now()) else { return }
            stage = "complete"
        }
        private static func imageFacts(_ image: OrdinaryProcessImage) -> [String: Any] {
            ["pid": image.pid, "birth": image.launch, "device": image.device, "inode": image.inode, "executable": image.executable.path]
        }
        @MainActor func trace() {
            IndependentStageTrace.record("dock-double-empty-registration", ["stage": stage,
                "pollBegan": pollBegan, "openingEnded": openingEnd as Any? ?? NSNull(), "closingEnded": closingEnd as Any? ?? NSNull(),
                "originalPID": prior.pid, "originalBirth": prior.launch, "originalInode": prior.inode,
                "originalExecutable": prior.executable.path, "originalDevice": prior.device, "openingImageRead": openingImageRead,
                "openingImage": before.map(Self.imageFacts) as Any? ?? NSNull(), "closingImage": after.map(Self.imageFacts) as Any? ?? NSNull(),
                "processImageError": imageError as Any? ?? NSNull(), "appleDockSignatureOSStatus": signatureStatus as Any? ?? NSNull(),
                "openingPIDs": openingPIDs as Any? ?? NSNull(),
                "closingPIDs": closingPIDs as Any? ?? NSNull(), "closingAXError": rootStatus as Any? ?? NSNull(),
                "closingAXPID": rootPID as Any? ?? NSNull(), "closingAXRootMatched": rootSame as Any? ?? NSNull()])
        }
    }
}

/// A boundary worker owns its own serial reader and signature cache. Its
/// synchronous use does not move Dock IPC back onto the main actor.
struct MissionControlVisibilityProbe {
    typealias Reading = MissionControlVisibilityReader.Reading
    private let reader = MissionControlVisibilityReader()
    mutating func read() -> Reading { reader.readSynchronously() }
}
