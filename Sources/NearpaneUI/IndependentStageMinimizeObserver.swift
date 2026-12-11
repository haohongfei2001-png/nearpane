import AppKit
import ApplicationServices
import CReadOnlySpaces
import NearpaneCore
import NearpaneOrdinaryWindowRuntime

/// A miniaturized window present before observation is not an instruction to Nearpane.
/// A snapshot never creates a minimize instruction. A real AX notice and a
/// separately proven whole-state transition retain distinct sources.
struct IndependentStageMinimizeOrder {
    enum Event: Equatable, Sendable { case snapshot, miniaturized, deminiaturized }
    private var armed = Set<DesktopWindowKey>()

    mutating func observe(_ key: DesktopWindowKey, event: Event, minimized: Bool, onscreen: Bool) -> Bool {
        switch event {
        case .snapshot:
            // A roster read may beat delivery of the corresponding AX notice. A
            // minimized snapshot must not consume the prior visible observation.
            if !minimized && onscreen { armed.insert(key) }
            return false
        case .deminiaturized:
            // The Spaces transaction clears AXMinimized while offscreen. That is
            // our own acknowledgment, not a newly visible user window.
            if !minimized && onscreen { armed.insert(key) }
            else { armed.remove(key) }
            return false
        case .miniaturized:
            guard minimized, !onscreen else { return false }
            return armed.remove(key) != nil
        }
    }

    mutating func remove(_ key: DesktopWindowKey) { armed.remove(key) }
    mutating func retain(_ keys: Set<DesktopWindowKey>) { armed.formIntersection(keys) }
    func hasVisibleOriginal(_ key: DesktopWindowKey) -> Bool { armed.contains(key) }

    /// Consumed only after the coordinator's two complete physical witnesses.
    /// This is not an AX notification and does not make a snapshot authoritative.
    mutating func confirmPhysicalTransition(_ key: DesktopWindowKey) { armed.remove(key) }
}

/// Uses ordinary per-window Accessibility notifications even when Apple Stage Manager
/// is off. It does not intercept clicks or write AXMinimized. The Rust/C Spaces
/// transaction moves the real window first and clears native minimization while hidden.
@MainActor final class IndependentStageMinimizeObserver {
    typealias Minimized = @MainActor (DesktopWindowKey) -> Void
    typealias Changed = @MainActor () -> Void
    typealias NoticeRead = @MainActor (DesktopWindowKey, UUID, Bool?) -> Void
    struct Target: @unchecked Sendable, Equatable {
        let key: DesktopWindowKey, lifetime: UUID, element: AXUIElement
        nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.key == rhs.key && lhs.lifetime == rhs.lifetime && CFEqual(lhs.element, rhs.element)
        }
    }
    private let queue = DispatchQueue(label: "Nearpane.IndependentStage.minimize", qos: .userInitiated)
    private var desired = [pid_t: [DesktopWindowKey: Target]]()
    private var registrations = [pid_t: Registration]()
    private var preparing = [pid_t: UUID]()
    private var sampling = Set<pid_t>()
    private var order = IndependentStageMinimizeOrder()
    private var preparedSplitMenus = [pid_t: NativeSplitMenuHandoff.Selection]()
    var nativeSplitMenuOpened: ((NativeSplitMenuHandoff) -> Void)?
    var nativeFullScreenEntered: ((NativeSplitMenuHandoff) -> Void)?
    var windowCreated: ((CreatedWindow) -> Void)?
    var focusedOriginalChanged: ((DesktopWindowKey?, AXUIElement?) -> Void)?
    private var minimized: Minimized?, changed: Changed?
    private var noticeRead: NoticeRead?
    private var pendingNotices = [DesktopWindowKey: UUID]()
    private var preparationWaiters = [UUID: CheckedContinuation<Void, Never>]()
    private static let tracing = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil
    private static func keyFacts(_ key: DesktopWindowKey) -> [String: Any] {
        ["pid": key.pid, "birth": key.birth, "window": key.number]
    }
    private static func keysFacts(_ keys: [DesktopWindowKey]) -> [String: Any] {
        ["count": keys.count, "values": keys.prefix(16).map { keyFacts($0) }, "truncated": keys.count > 16]
    }
    private static func trace(_ phase: String, _ fields: @autoclosure () -> [String: Any]) {
        guard tracing else { return }
        IndependentStageTrace.record(phase, fields())
    }

    fileprivate struct Reading: Sendable { let minimized, onscreen: Bool }
    // This observer's source is installed only on the main run loop. Retain the
    // immutable callback references as one notice before entering MainActor.
    private struct Notice: @unchecked Sendable { let observer: AXObserver, element: AXUIElement, name: String }
    fileprivate final class Registration: @unchecked Sendable {
        let observer: AXObserver
        let targets: [DesktopWindowKey: Target]
        let keys: Set<DesktopWindowKey>
        let elements: [DesktopWindowKey: AXUIElement]
        let existingNumbers: Set<UInt32>?
        var createdNumbers = Set<UInt32>()
        init(observer: AXObserver, targets: [DesktopWindowKey: Target],
             existingNumbers: Set<UInt32>?) {
            self.observer = observer; self.targets = targets
            self.keys = Set(targets.keys); self.elements = targets.mapValues(\.element)
            self.existingNumbers = existingNumbers
        }
    }
    /// Retains the exact registered receiver; a recycled window number or a new
    /// registration cannot satisfy a read that began with this token.
    struct Original: @unchecked Sendable {
        let key: DesktopWindowKey
        fileprivate let registration: Registration, element: AXUIElement
    }
    struct CreatedWindow {
        let key: DesktopWindowKey, element: AXUIElement, received: TimeInterval
        fileprivate let registration: Registration
        func original(_ key: DesktopWindowKey) -> AXUIElement? { registration.elements[key] }
    }
    private final class Destination { weak var value: IndependentStageMinimizeObserver? }
    private static var destinations = [ObjectIdentifier: Destination]()

    isolated deinit { stop() }

    nonisolated static func admitted(_ targets: [Target], ownPID: pid_t) -> [pid_t: [DesktopWindowKey: Target]] {
        let admitted = AppleStageMinimizeObserver.admitted(targets.map(\.key), ownPID: ownPID)
        var result = [pid_t: [DesktopWindowKey: Target]](), conflicted = Set<pid_t>()
        for target in targets.prefix(256) {
            let key = target.key
            guard admitted[key.pid]?.contains(key) == true, !conflicted.contains(key.pid) else { continue }
            if let previous = result[key.pid]?[key], previous != target {
                result.removeValue(forKey: key.pid); conflicted.insert(key.pid)
            } else { result[key.pid, default: [:]][key] = target }
        }
        return result
    }

    func update(targets: [Target], minimized: @escaping Minimized, changed: @escaping Changed,
                noticeRead: NoticeRead? = nil) {
        Self.trace("minimize-observer-update", ["targets": Self.keysFacts(targets.map(\.key))])
        guard !targets.isEmpty, AXIsProcessTrusted(), !StageManagerPreference.ownsWindowDispatch else { stop(); return }
        let previous = desired
        desired = Self.admitted(targets, ownPID: getpid())
        Self.trace("minimize-observer-desired", ["targets": Self.keysFacts(desired.values.flatMap { $0.keys })])
        self.minimized = minimized; self.changed = changed; self.noticeRead = noticeRead
        order.retain(Set(desired.values.flatMap { $0.keys }))
        for (pid, existing) in registrations where existing.targets != desired[pid] { detach(pid) }
        for pid in preparing.keys where previous[pid] != desired[pid] { preparing.removeValue(forKey: pid) }
        for (pid, originals) in desired {
            if let existing = registrations[pid] { refresh(existing, pid: pid); continue }
            guard preparing[pid] == nil else { continue }
            let token = UUID(); preparing[pid] = token
            queue.async { @Sendable [weak self] in
                let (prepared, failure) = Self.prepare(pid, targets: originals)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    defer { self.preparationChanged() }
                    guard self.preparing[pid] == token else {
                        Self.trace("minimize-registration-discarded", ["pid": pid, "preparation": token.uuidString,
                            "reason": "preparation-changed", "targets": Self.keysFacts(Array(originals.keys))])
                        return
                    }
                    self.preparing.removeValue(forKey: pid)
                    let desiredMatches = self.desired[pid] == originals
                    Self.trace("minimize-registration-prepared", ["pid": pid, "preparation": token.uuidString,
                        "desiredMatches": desiredMatches, "prepared": prepared != nil,
                        "reason": failure.map { $0 as Any } ?? NSNull(),
                        "targets": Self.keysFacts(Array(originals.keys))])
                    guard desiredMatches, let prepared else { return }
                    self.registrations[pid] = prepared
                    let destination = Destination(); destination.value = self
                    Self.destinations[ObjectIdentifier(prepared.observer)] = destination
                    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(prepared.observer), .commonModes)
                    Self.trace("minimize-registration-completed", ["pid": pid, "preparation": token.uuidString,
                        "targets": Self.keysFacts(Array(originals.keys)), "registered": Self.keysFacts(Array(prepared.elements.keys))])
                }
            }
        }
        if previous != desired { preparationChanged() }
    }

    func observes(_ key: DesktopWindowKey) -> Bool {
        guard let target = registrations[key.pid]?.targets[key] else { return false }
        return desired[key.pid]?[key] == target
    }

    func original(_ key: DesktopWindowKey) -> Original? {
        guard let registration = registrations[key.pid], let element = registration.elements[key],
              desired[key.pid]?[key] == registration.targets[key] else { return nil }
        return .init(key: key, registration: registration, element: element)
    }

    /// A directory can observe a native transition before AXResized arrives.
    /// Use only the original registered receiver, while it is still retained.
    func fullScreenTransition(for key: DesktopWindowKey) -> NativeSplitMenuHandoff? {
        guard let original = original(key) else { return nil }
        return Self.readFullScreenTransition(current: { self.retains(original) }) {
            NativeSplitMenuHandoff.fullScreenTransition(key, source: original.element)
        }
    }

    static func readFullScreenTransition(current: () -> Bool,
                                        read: () -> NativeSplitMenuHandoff?) -> NativeSplitMenuHandoff? {
        guard current(), let transition = read(), current() else { return nil }
        return transition
    }

    func retains(_ original: Original) -> Bool {
        registrations[original.key.pid] === original.registration &&
            desired[original.key.pid]?[original.key] == original.registration.targets[original.key] &&
            original.registration.elements[original.key].map { CFEqual($0, original.element) } == true
    }

    func retains(_ notice: CreatedWindow) -> Bool {
        registrations[notice.key.pid] === notice.registration &&
            desired[notice.key.pid] == notice.registration.targets &&
            notice.registration.createdNumbers.contains(notice.key.number)
    }

    static func acceptsCreatedWindow(_ key: DesktopWindowKey, registered: Set<DesktopWindowKey>,
                                     existing: Set<UInt32>?, seen: Set<UInt32>) -> Bool {
        guard key.pid > 1, key.birth > 0, key.number > 0, !registered.isEmpty,
              registered.allSatisfy({ $0.pid == key.pid && $0.birth == key.birth && $0.number != key.number }),
              let existing, !existing.contains(key.number), seen.count < 512, !seen.contains(key.number) else { return false }
        return true
    }

    /// Only a positive role read of the still-retained original can dismiss an
    /// arrival. An unavailable role or changed identity keeps the normal path.
    static func confirmsNonordinaryCreation(current: () -> Bool, read: () throws -> Bool) -> Bool {
        guard current(), (try? read()) == false, current() else { return false }
        return true
    }

    /// A cue for read-only full-state revalidation, never a write permit. The
    /// caller captured its owner/navigation/input context before this await.
    enum TransitionProbe: Equatable, Sendable { case minimized, unavailable, rejected }

    func probeMinimized(_ original: Original, deadline: TimeInterval,
                        current: @escaping @MainActor () -> Bool) async -> TransitionProbe {
        guard retains(original), order.hasVisibleOriginal(original.key), current(), !Task.isCancelled,
              ProcessInfo.processInfo.systemUptime < deadline else { return .rejected }
        var observed: Reading?
        let result = await Self.readTransitionCandidate(current: {
            current() && self.retains(original) && ProcessInfo.processInfo.systemUptime < deadline
        }) {
            observed = await withCheckedContinuation { continuation in
                self.queue.async { @Sendable in
                    let state = Self.readMinimizationOriginal(original.key, element: original.element, deadline: deadline)
                    continuation.resume(returning: state)
                }
            }
            guard let observed else { return .unavailable }
            return observed.minimized && !observed.onscreen ? .minimized : .rejected
        }
        Self.trace("minimize-physical-transition-probe", ["key": Self.keyFacts(original.key),
            "candidate": result == .minimized, "result": String(describing: result), "deadline": deadline,
            "observed": observed != nil,
            "minimized": observed.map { $0.minimized as Any } ?? NSNull(),
            "onscreen": observed.map { $0.onscreen as Any } ?? NSNull()])
        return result
    }

    /// Both the Host's captured epoch and the original registration are checked
    /// before submitting IPC and after it resumes. A good late reply cannot
    /// recreate authority that changed during the read.
    static func readTransitionCandidate(current: @MainActor () -> Bool,
                                        read: @MainActor () async -> TransitionProbe) async -> TransitionProbe {
        guard !Task.isCancelled, current() else { return .rejected }
        let observed = await read()
        guard !Task.isCancelled, current() else { return .rejected }
        return observed
    }

    /// One read of each retained receiver. A screen notification alone cannot keep the lease.
    /// No input, compositor wait or second attempt runs on the notification turn.
    func readsNaturalHandoff(from original: Original, to sibling: Original, deadline: TimeInterval) -> Bool {
        let target = original.key, other = sibling.key
        guard target.pid == other.pid, target.birth == other.birth, target.number != other.number,
              retains(original), retains(sibling), order.hasVisibleOriginal(target),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid,
              let mini = Self.read(target, element: original.element, allowMinimizedWithoutDescription: true),
              mini.minimized, !mini.onscreen, ProcessInfo.processInfo.systemUptime < deadline,
              let visible = Self.read(other, element: sibling.element),
              !visible.minimized, visible.onscreen, ProcessInfo.processInfo.systemUptime < deadline,
              let focus = try? FrontFocus(), focus.pid == other.pid, let focused = focus.element,
              CFEqual(focused, sibling.element), ProcessInfo.processInfo.systemUptime < deadline else { return false }
        return true
    }

    /// An idle screen change can precede the original AX notice. This read
    /// keeps its registration eligible to receive that notice without consuming
    /// the visible arm or starting a retirement.
    func readsFocuslessMinimization(_ original: Original, deadline: TimeInterval) -> Bool {
        let key = original.key
        let owner = StageFocuslessApplication(pid: key.pid, birth: key.birth)
        return Self.confirmsFocuslessMinimization(current: {
            deadline.isFinite && ProcessInfo.processInfo.systemUptime < deadline && !Task.isCancelled &&
                retains(original) && order.hasVisibleOriginal(key) &&
                NSWorkspace.shared.frontmostApplication?.processIdentifier == key.pid
        }, originalIsMinimized: {
            guard let state = Self.read(key, element: original.element, allowMinimizedWithoutDescription: true)
            else { return false }
            return state.minimized && !state.onscreen
        }, originalOwnerIsFocusless: {
            guard let focus = try? FrontFocus() else { return false }
            return focus.focuslessApplication == owner
        })
    }

    static func confirmsFocuslessMinimization(current: () -> Bool, originalIsMinimized: () -> Bool,
                                             originalOwnerIsFocusless: () -> Bool) -> Bool {
        guard current(), originalIsMinimized(), current(), originalOwnerIsFocusless(),
              current(), originalIsMinimized(), current(), originalOwnerIsFocusless() else { return false }
        return current()
    }

    func confirmPhysicalTransition(_ original: Original) -> Bool {
        guard retains(original) else { return false }
        // A concurrent real AX notice may already have consumed the same arm.
        // The coordinator still requires its two independent complete samples.
        order.confirmPhysicalTransition(original.key)
        return true
    }

    /// The same owner's complete physical witness may observe SHOW before the
    /// next background snapshot. Preserve that prior visible fact only for the
    /// same registered original receiver, for either independently proven source.
    func rememberVisibleOriginal(_ key: DesktopWindowKey) {
        guard observes(key) else { return }
        _ = order.observe(key, event: .snapshot, minimized: false, onscreen: true)
    }

    /// The first visibility write must not outrun original-object notification
    /// registration. Hidden members retain this same registration across choices.
    func prepare(targets: [Target], minimized: @escaping Minimized, changed: @escaping Changed,
                 noticeRead: @escaping NoticeRead, current: @escaping @MainActor () -> Bool) async -> Bool {
        guard current(), !Task.isCancelled else { return false }
        let expected = Self.admitted(targets, ownPID: getpid())
        let complete = !expected.isEmpty && Set(expected.values.flatMap { $0.keys }) == Set(targets.map(\.key))
        if complete, desired == expected, expected.allSatisfy({ registrations[$0.key]?.targets == $0.value }),
           AXIsProcessTrusted(), !StageManagerPreference.ownsWindowDispatch {
            self.minimized = minimized; self.changed = changed; self.noticeRead = noticeRead
            return true
        }
        update(targets: targets, minimized: minimized, changed: changed, noticeRead: noticeRead)
        guard complete else { return false }
        while current(), !Task.isCancelled, desired == expected {
            if expected.allSatisfy({ registrations[$0.key]?.targets == $0.value }) { return true }
            guard !preparing.isEmpty else { return false }
            let id = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { preparationWaiters[id] = $0 }
            } onCancel: {
                Task { @MainActor [weak self] in self?.preparationWaiters.removeValue(forKey: id)?.resume() }
            }
        }
        return false
    }

    private func preparationChanged() {
        let waiting = preparationWaiters; preparationWaiters.removeAll()
        for waiter in waiting.values { waiter.resume() }
    }

    func stop(source: String = #function, file: StaticString = #fileID, line: UInt = #line) {
        Self.trace("minimize-observer-stopped", [
            "source": ["function": source, "file": String(describing: file), "line": line],
            "desired": Self.keysFacts(desired.values.flatMap { $0.keys }),
            "registered": Self.keysFacts(registrations.values.flatMap { Array($0.elements.keys) }),
            "preparingCount": preparing.count, "samplingCount": sampling.count])
        desired.removeAll(); preparing.removeAll(); sampling.removeAll(); preparedSplitMenus.removeAll()
        for pid in Array(registrations.keys) { detach(pid) }
        order = IndependentStageMinimizeOrder(); minimized = nil; changed = nil; noticeRead = nil
        pendingNotices.removeAll(); preparationChanged()
    }

    private func detach(_ pid: pid_t) {
        preparedSplitMenus.removeValue(forKey: pid)
        guard let old = registrations.removeValue(forKey: pid) else { return }
        Self.trace("minimize-registration-detached", ["pid": pid,
            "registered": Self.keysFacts(Array(old.elements.keys))])
        sampling.remove(pid)
        Self.destinations.removeValue(forKey: ObjectIdentifier(old.observer))
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(old.observer), .commonModes)
        for key in old.keys { order.remove(key) }
    }

    private func observe(_ key: DesktopWindowKey, event: IndependentStageMinimizeOrder.Event,
                         state: Reading, source: String) -> Bool {
        let requested = order.observe(key, event: event, minimized: state.minimized, onscreen: state.onscreen)
        Self.trace("minimize-observation", ["key": Self.keyFacts(key), "source": source,
            "eventKind": String(describing: event), "minimized": state.minimized, "onscreen": state.onscreen,
            "visibleArmObservation": event != .miniaturized && !state.minimized && state.onscreen,
            "requested": requested])
        return requested
    }

    private nonisolated static func number(_ element: AXUIElement) -> UInt32 {
        let direct = NPReadAXWindowNumber(element)
        if direct > 0 { return direct }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXWindowNumber" as CFString, &value) == .success,
              let value, CFGetTypeID(value) == CFNumberGetTypeID(), let n = value as? NSNumber else { return 0 }
        return UInt32(exactly: n.int64Value) ?? 0
    }

    private nonisolated static func onscreenNumbers() -> [UInt32]? {
        var numbers = [UInt32](repeating: 0, count: 16_384)
        let count = numbers.withUnsafeMutableBufferPointer { NPReadOnscreenWindowNumbers($0.baseAddress!, Int32($0.count)) }
        guard count >= 0, Int(count) <= numbers.count else { return nil }
        let result = Array(numbers.prefix(Int(count)))
        guard result.allSatisfy({ $0 > 0 }), Set(result).count == result.count else { return nil }
        return result
    }

    private nonisolated static func readMinimizationOriginal(_ key: DesktopWindowKey, element: AXUIElement,
                                                            deadline: TimeInterval? = nil) -> Reading? {
        guard deadline.map({ ProcessInfo.processInfo.systemUptime < $0 }) != false else { return nil }
        var state = read(key, element: element, allowMinimizedWithoutDescription: true)
        // Reuse the existing notification path's bounded compositor settling.
        // Only positive actual minimization can wait for its onscreen animation;
        // nil/identity failure and non-minimized observations are never retried.
        let end = deadline ?? (ProcessInfo.processInfo.systemUptime + 0.5)
        while state?.minimized == true && state?.onscreen == true && ProcessInfo.processInfo.systemUptime < end {
            Thread.sleep(forTimeInterval: 0.02)
            state = read(key, element: element, allowMinimizedWithoutDescription: true)
        }
        return state
    }

    private nonisolated static func read(_ key: DesktopWindowKey, element: AXUIElement,
                                         allowMinimizedWithoutDescription: Bool = false) -> Reading? {
        guard let image = try? OrdinaryProcessImage.read(key.pid), image.launch == key.birth else { return nil }
        var pid: pid_t = 0, value: CFTypeRef?
        guard AXUIElementGetPid(element, &pid) == .success, pid == key.pid, number(element) == key.number,
              AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == CFBooleanGetTypeID(),
              let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, key.number) as? [[String: Any]] else { return nil }
        let minimized = CFBooleanGetValue((value as! CFBoolean))
        if rows.isEmpty {
            // Only a previously registered original AX receiver reaches this
            // branch. Missing CG data alone is never a minimized observation.
            guard allowMinimizedWithoutDescription, minimized,
                  let opening = onscreenNumbers(), !opening.contains(key.number),
                  AXUIElementGetPid(element, &pid) == .success, pid == key.pid, number(element) == key.number else { return nil }
            var closingMinimized: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &closingMinimized) == .success,
                  let closingMinimized, CFGetTypeID(closingMinimized) == CFBooleanGetTypeID(),
                  CFBooleanGetValue((closingMinimized as! CFBoolean)),
                  let closingRows = CGWindowListCopyWindowInfo(.optionIncludingWindow, key.number) as? [[String: Any]],
                  closingRows.isEmpty, let closing = onscreenNumbers(), !closing.contains(key.number),
                  (try? OrdinaryProcessImage.read(key.pid)) == image else { return nil }
            return Reading(minimized: true, onscreen: false)
        }
        guard rows.count == 1, let row = rows.first,
              (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value == key.number,
              (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == key.pid,
              let screen = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]],
              (try? OrdinaryProcessImage.read(key.pid)) == image else { return nil }
        let onscreen = screen.contains { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == key.number }
        return Reading(minimized: minimized, onscreen: onscreen)
    }

    private nonisolated static func prepare(_ pid: pid_t, targets: [DesktopWindowKey: Target]) -> (Registration?, String?) {
        let keys = Set(targets.keys)
        guard let birth = keys.first?.birth else { return (nil, "empty-targets") }
        let image: OrdinaryProcessImage
        do { image = try OrdinaryProcessImage.read(pid) }
        catch { return (nil, "owner-opening: \(error)") }
        guard image.launch == birth else { return (nil, "owner-birth: expected=\(birth), observed=\(image.launch)") }
        let app = AXUIElementCreateApplication(pid)
        let appTimeout = AXUIElementSetMessagingTimeout(app, 0.08)
        guard appTimeout == .success else { return (nil, "app-timeout: status=\(appTimeout.rawValue)") }
        // Preserve the pre-subscription inventory once. A later catalogue row,
        // repeated AX event or an old surface becoming accessible is not creation.
        var numbers = [UInt32](repeating: 0, count: 4096)
        let numberCount = Int(NPReadExistingWindowNumbers(&numbers, Int32(numbers.count)))
        let existingNumbers: Set<UInt32>? = numberCount > 0 && numberCount <= numbers.count &&
            keys.allSatisfy({ numbers.prefix(numberCount).contains($0.number) })
            ? Set(numbers.prefix(numberCount)) : nil
        let callback: AXObserverCallback = { observer, element, event, _ in
            let notice = Notice(observer: observer, element: element, name: event as String)
            MainActor.assumeIsolated {
                guard let destination = IndependentStageMinimizeObserver.destinations[ObjectIdentifier(notice.observer)]?.value else {
                    if notice.name == kAXWindowMiniaturizedNotification {
                        IndependentStageMinimizeObserver.trace("minimize-notice-discarded", ["reason": "destination-not-registered",
                            "observerMatchEvaluated": false, "originalMatchEvaluated": false])
                    }
                    return
                }
                destination.receive(notice.observer, element: notice.element, event: notice.name)
            }
        }
        var observer: AXObserver?
        let created = AXObserverCreate(pid, callback, &observer)
        guard created == .success, let observer else { return (nil, "observer-create: status=\(created.rawValue)") }
        for (key, target) in targets {
            let element = target.element
            guard key == target.key, key.pid == pid, key.birth == birth else { return (nil, "target-identity") }
            var observedPID: pid_t = 0
            let ownerStatus = AXUIElementGetPid(element, &observedPID)
            guard ownerStatus == .success, observedPID == pid else {
                return (nil, "window-owner: window=\(key.number), status=\(ownerStatus.rawValue), observedPID=\(observedPID)")
            }
            // Subscription retains the exact receiver; it does not grant a
            // window write. The following Witness supplies the visible baseline,
            // and a real notice still needs its own fresh AX/CG minimization read.
            // The bind owns this receiver's timeout; observation never changes it.
            let subscribed = AXObserverAddNotification(observer, element, kAXWindowMiniaturizedNotification as CFString, nil)
            guard subscribed == .success else {
                return (nil, "mini-subscribe: window=\(key.number), status=\(subscribed.rawValue)")
            }
            for notification in [kAXWindowDeminiaturizedNotification, kAXUIElementDestroyedNotification,
                                 kAXWindowMovedNotification, kAXWindowResizedNotification] {
                _ = AXObserverAddNotification(observer, element, notification as CFString, nil)
            }
        }
        for notification in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification,
                             kAXMenuOpenedNotification, kAXMenuClosedNotification, kAXMenuItemSelectedNotification] {
            _ = AXObserverAddNotification(observer, app, notification as CFString, nil)
        }
        do {
            guard try OrdinaryProcessImage.read(pid) == image else { return (nil, "owner-closing-image-changed") }
        } catch { return (nil, "owner-closing: \(error)") }
        return (Registration(observer: observer, targets: targets, existingNumbers: existingNumbers), nil)
    }

    private func refresh(_ registration: Registration, pid: pid_t) {
        guard sampling.insert(pid).inserted else { return }
        queue.async { @Sendable [weak self] in
            var sampled = [DesktopWindowKey: Reading]()
            for (key, element) in registration.elements {
                if let state = Self.read(key, element: element, allowMinimizedWithoutDescription: true) { sampled[key] = state }
            }
            let observations = sampled
            DispatchQueue.main.async { [weak self] in
                guard let self, self.registrations[pid] === registration else { return }
                self.sampling.remove(pid)
                for (key, state) in observations {
                    _ = self.observe(key, event: .snapshot, state: state, source: "refresh")
                }
            }
        }
    }

    private func receive(_ observer: AXObserver, element: AXUIElement, event: String) {
        let miniaturized = event == kAXWindowMiniaturizedNotification
        guard !StageManagerPreference.ownsWindowDispatch else {
            if miniaturized {
                Self.trace("minimize-notice-discarded", ["reason": "native-stage-owner",
                    "observerMatchEvaluated": false, "originalMatchEvaluated": false])
            }
            return
        }
        guard let registration = registrations.values.first(where: { $0.observer === observer }) else {
            if miniaturized {
                Self.trace("minimize-notice-discarded", ["reason": "observer-not-registered",
                    "observerMatchEvaluated": true, "matchedObserver": false, "originalMatchEvaluated": false,
                    "registeredProcessCount": registrations.count])
            }
            return
        }
        if [kAXMenuOpenedNotification, kAXMenuClosedNotification, kAXMenuItemSelectedNotification].contains(event) {
            guard let pid = registration.keys.first?.pid else { return }
            if event == kAXMenuClosedNotification {
                if preparedSplitMenus[pid]?.action(for: element, notification: event) == .discard {
                    preparedSplitMenus.removeValue(forKey: pid)
                }
                return
            }
            guard let opened = nativeSplitMenuOpened,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            let selection: NativeSplitMenuHandoff.Selection
            if event == kAXMenuOpenedNotification {
                guard let observed = NativeSplitMenuHandoff.opened(element, pid: pid) else { return }
                preparedSplitMenus[pid] = observed
                selection = observed
            } else {
                guard let prepared = preparedSplitMenus[pid],
                      let observed = NativeSplitMenuHandoff.selected(element, pid: pid, prepared: prepared) else { return }
                selection = observed
            }
            // Merely browsing Window (including Minimize, Zoom and its document
            // list) leaves normal dispatch and its original observers running.
            guard selection.action(for: element, notification: event) == .handoff,
                  let focus = try? FrontFocus(), focus.pid == pid, let source = focus.element,
                  let (key, original) = registration.elements.first(where: { CFEqual($0.value, source) }),
                  desired[pid]?[key] == registration.targets[key],
                  (try? OrdinaryProcessImage.read(pid))?.launch == key.birth,
                  let read = Self.read(key, element: original), read.onscreen, !read.minimized else { return }
            Self.trace("native-split-menu-original-focused", ["original": Self.keyFacts(key), "notification": event])
            opened(.init(key: key, source: original, selection: selection))
            return
        }
        if event == kAXWindowCreatedNotification || event == kAXFocusedWindowChangedNotification {
            Self.trace("minimize-application-notice", ["notification": event,
                "registered": Self.keysFacts(Array(registration.elements.keys))])
            if event == kAXWindowCreatedNotification, let original = registration.keys.first {
                var pid: pid_t = 0
                let key = DesktopWindowKey(pid: original.pid, birth: original.birth, number: Self.number(element))
                if AXUIElementGetPid(element, &pid) == .success, pid == key.pid,
                   let image = try? OrdinaryProcessImage.read(pid), image.launch == key.birth,
                   Self.acceptsCreatedWindow(key, registered: registration.keys,
                       existing: registration.existingNumbers, seen: registration.createdNumbers) {
                    registration.createdNumbers.insert(key.number)
                    let created = CreatedWindow(key: key, element: element,
                        received: ProcessInfo.processInfo.systemUptime, registration: registration)
                    let nonordinary = AXUIElementSetMessagingTimeout(element, 0.06) == .success &&
                        Self.confirmsNonordinaryCreation(current: {
                            var observedPID: pid_t = 0
                            return self.retains(created) &&
                                AXUIElementGetPid(element, &observedPID) == .success && observedPID == key.pid &&
                                Self.number(element) == key.number && (try? OrdinaryProcessImage.read(key.pid)) == image
                        }, read: { try StageHostAccess.role(element) })
                    if nonordinary {
                        Self.trace("created-window-notice-nonordinary", ["key": Self.keyFacts(key)])
                    } else {
                        windowCreated?(created)
                    }
                }
            } else if event == kAXFocusedWindowChangedNotification {
                let focus = try? FrontFocus()
                let original = registration.elements.first { key, original in
                    focus?.pid == key.pid && focus?.element.map { CFEqual($0, original) } == true &&
                        (try? OrdinaryProcessImage.read(key.pid))?.launch == key.birth
                }
                focusedOriginalChanged?(original?.key, original?.value)
            }
            changed?(); return
        }
        let original = registration.elements.first(where: { CFEqual($0.value, element) })
        guard let (key, _) = original, desired[key.pid]?[key] == registration.targets[key] else {
            if miniaturized {
                Self.trace("minimize-notice-discarded", ["reason": original == nil ? "original-not-registered" : "target-no-longer-desired",
                    "observerMatchEvaluated": true, "matchedObserver": true,
                    "originalMatchEvaluated": true, "exactOriginalMatch": original != nil,
                    "registered": Self.keysFacts(Array(registration.elements.keys))])
            }
            return
        }
        Self.trace("minimize-window-notice", ["key": Self.keyFacts(key), "notification": event])
        if event == kAXUIElementDestroyedNotification { detach(key.pid); changed?(); return }
        let kind: IndependentStageMinimizeOrder.Event
        switch event {
        case kAXWindowMiniaturizedNotification: kind = .miniaturized
        case kAXWindowDeminiaturizedNotification: kind = .deminiaturized
        case kAXWindowMovedNotification: changed?(); return
        case kAXWindowResizedNotification:
            if let entered = nativeFullScreenEntered,
               let handoff = NativeSplitMenuHandoff.fullScreenTransition(key, source: element) {
                Self.trace("native-fullscreen-original-transition", ["original": Self.keyFacts(key)])
                entered(handoff)
            }
            changed?(); return
        default: return
        }
        let notice: UUID?
        if kind == .miniaturized {
            guard pendingNotices[key] == nil else { return }
            let token = UUID(); pendingNotices[key] = token; notice = token
            // The original registered AX object delivered this notice. Close
            // idle observation now; only the later independent read may retire.
            noticeRead?(key, token, nil)
        } else { notice = nil }
        queue.async { @Sendable [weak self] in
            guard let target = registration.elements[key] else { return }
            let observed = kind == .miniaturized ? Self.readMinimizationOriginal(key, element: target)
                : Self.read(key, element: target, allowMinimizedWithoutDescription: true)
            DispatchQueue.main.async { [weak self] in
                Self.trace("minimize-notice-read", ["key": Self.keyFacts(key), "eventKind": String(describing: kind),
                    "observed": observed != nil, "minimized": observed.map { $0.minimized as Any } ?? NSNull(),
                    "onscreen": observed.map { $0.onscreen as Any } ?? NSNull()])
                guard let self else { return }
                var requested = false
                defer {
                    if let notice, self.pendingNotices[key] == notice {
                        self.pendingNotices.removeValue(forKey: key)
                        self.noticeRead?(key, notice, requested)
                    }
                }
                guard self.registrations[key.pid] === registration, self.desired[key.pid]?[key] == registration.targets[key],
                      !StageManagerPreference.ownsWindowDispatch, let observed else { return }
                requested = self.observe(key, event: kind, state: observed, source: "notification")
                self.changed?()
                if requested { self.minimized?(key) }
            }
        }
    }
}
