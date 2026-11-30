import AppKit
import ApplicationServices
import NearpaneCore
import Security

/// AppKit has no Mission Control entry/exit notification. These are observations of the
/// signed Dock's direct AX children, not assertions about another app's foreground state.
enum MissionControlVisibility: String, Sendable {
    case ordinary, exposed, unknown

    enum Child { case overview, dockList, other }

    static func classify(_ children: [Child]) -> Self {
        let overviews = children.filter { $0 == .overview }.count
        if overviews == 1 { return .exposed }
        if overviews == 0 && children.contains(.dockList) { return .ordinary }
        return .unknown
    }
}

/// Only the fixed "mc" identifier and the ordinary Dock list role are used. Never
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

    private func sampleDock() -> (visibility: MissionControlVisibility, evidence: String) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard AXIsProcessTrusted() else { return (.unknown, "accessibilityUnavailable") }
        func registered() -> [pid_t] {
            NSRunningApplication.runningApplications(withBundleIdentifier: Self.identifier).map(\.processIdentifier)
        }
        let pids = registered()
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
            if fresh == [prior.pid] {
                do {
                    let current = try OrdinaryProcessImage.read(prior.pid)
                    if current == prior { image = current }
                    else { failure = "originalDockImageChanged" }
                } catch { failure = error.localizedDescription }
            }
            let reason = failure, recovered = image != nil, observedOwner = owner
            Task { @MainActor in
                IndependentStageTrace.record("dock-original-registration-recheck", [
                    "originalPID": prior.pid, "originalBirth": prior.launch, "originalInode": prior.inode,
                    "firstCount": pids.count, "freshCount": fresh.count, "receiverResult": ax.rawValue,
                    "receiverPID": observedOwner, "sameReceiver": sameReceiver, "sameLiveImage": recovered,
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
            guard Self.isAppleDock(pid) else { verifiedDock = nil; return (.unknown, "dockSignatureUnconfirmed") }
            verifiedDock = image
        }
        let root = AXUIElementCreateApplication(pid)
        guard AXUIElementSetMessagingTimeout(root, 0.12) == .success, Self.owned(root, by: pid) else { return (.unknown, "dockAXRootUnconfirmed") }
        verifiedRoot = root
        let began = ContinuousClock.now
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
        for child in children {
            guard Self.owned(child, by: pid), ContinuousClock.now - began < .milliseconds(240) else { return (.unknown, "childOwnerOrDeadlineUnconfirmed") }
            var value: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(child, kAXIdentifierAttribute as CFString, &value)
            if result == .success {
                guard let identifier = value as? String else { return (.unknown, "unexpectedChildIdentifierType") }
                if identifier == "mc" { states.append(.overview); continue }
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
        case .ordinary: return (.ordinary, "signedDockAXListWithoutMC")
        case .exposed: return (.exposed, "signedDockMCIdentifier")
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

    private static func isAppleDock(_ pid: pid_t) -> Bool {
        var code: SecCode?, requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &code) == errSecSuccess,
              let code, SecRequirementCreateWithString("anchor apple and identifier \"com.apple.dock\"" as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
