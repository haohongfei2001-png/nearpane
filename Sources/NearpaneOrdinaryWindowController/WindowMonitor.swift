import AppKit
import ApplicationServices
import CReadOnlySpaces
import NearpaneCore

/// All registrations and callbacks live on the executable's one owning thread/run loop.
func drainWindowEvents(_ seconds: Double) {
    let deadline = ProcessInfo.processInfo.systemUptime + seconds
    repeat {
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        if remaining <= 0 { break }
        CFRunLoopRunInMode(.defaultMode, remaining, false)
    } while ProcessInfo.processInfo.systemUptime < deadline
}

/// Suspend the current MainActor job instead of pumping a nested run loop.
/// The original observer remains on its owning loop; a resumed write must still
/// pass its current permit before entering the shared synchronous AX step.
@MainActor func afterStageWindowWait<Value>(_ seconds: Double, permit: (@MainActor () throws -> Void)? = nil,
                                          operation: @MainActor () throws -> Value) async throws -> Value {
    try await Task.sleep(for: .seconds(seconds))
    try Task.checkCancellation()
    try permit?()
    return try operation()
}

private func checkStageWindowRead(deadline: TimeInterval?, permit: (() throws -> Void)?,
                                  now: () -> TimeInterval) throws {
    guard let deadline, let permit else { return }
    try Task.checkCancellation()
    try permit()
    try require(now() < deadline, "本次调度布局已过期。")
}

private func confirmedWindowPair(_ a: AdmissionSample, _ b: AdmissionSample,
                                 expected: SurfaceRect?) throws -> AdmissionPair {
    try require(a.axFrame == b.axFrame && a.cgFrame == b.cgFrame && a.display == b.display &&
                a.minimum == b.minimum && a.stageManager == b.stageManager &&
                (expected == nil || expected == b.cgFrame), "两次独立观测未确认同一窗口和预期几何。")
    return .init(first: a, second: b)
}

/// A current R4 placement already has an exact-window preflight and a live
/// input permit. Both paths retain independent native reads and the same rules.
func readWindowPair(expected: SurfaceRect?, stageDeadline: TimeInterval? = nil,
                    stageReadPermit: (() throws -> Void)? = nil,
                    now: () -> TimeInterval, wait: (Double) -> Void,
                    read: () throws -> AdmissionSample) throws -> AdmissionPair {
    wait(0.004)
    try checkStageWindowRead(deadline: stageDeadline, permit: stageReadPermit, now: now)
    let a = try read()
    wait(stageDeadline != nil && stageReadPermit != nil ? 0.004 : 0.095)
    try checkStageWindowRead(deadline: stageDeadline, permit: stageReadPermit, now: now)
    let b = try read()
    try checkStageWindowRead(deadline: stageDeadline, permit: stageReadPermit, now: now)
    return try confirmedWindowPair(a, b, expected: expected)
}

/// WindowServer can draw a closing animation after the original AX object is destroyed.
/// Wait once for that transition, then confirm absence with two full AX/CG reads.
func confirmedRemovalTimes(now: () -> TimeInterval, wait: (Double) -> Void,
                           readAbsent: () throws -> Bool) throws -> (TimeInterval, TimeInterval) {
    let deadline = now() + 0.8
    while try !readAbsent() {
        let remaining = deadline - now()
        try require(remaining > 0, "关闭等待结束后 WindowServer 仍保留原窗口编号。")
        wait(min(remaining, 0.08))
    }
    let first = now()
    wait(0.095)
    try require(try readAbsent(), "第二次读回时原窗口编号重新出现。")
    return (first, now())
}

package final class WindowMonitor {
    package let id: ManagedWindowID, bundle: String, element: AXUIElement
    private let owner: OrdinaryOwnerIdentity
    let parent: pid_t
    private let signalParent: Bool
    private var observer: AXObserver?, failure: String?
    private var observerLoop: CFRunLoop?
    private var destroyedAt: TimeInterval?
    private var certifiedClosed = false
    package var canListAgain: Bool { destroyedAt == nil && !certifiedClosed }
    package var hasObserver: Bool { observer != nil }
    private let incarnation = UUID()
    private var baseline: AdmissionSample?
    private var witnessedSizes = OrdinaryWitnessedSizes()
    private var lastPublishedMinimum: SurfaceRect?
    private var expectedFrame: SurfaceRect?, waitingFor: String?, notificationCount = 0
    private var displayWitness: BoundaryDisplayWitness?
    private var changes = BoundaryChangeTracker()
    private var acknowledgedMotion = false
    private var buttonDown: Bool {
        [CGMouseButton.left, .right, .center].contains { CGEventSource.buttonState(.combinedSessionState, button: $0) }
    }

    package init(id: ManagedWindowID, bundle: String, element: AXUIElement, parent: pid_t, owner: OrdinaryOwnerIdentity, signalParent: Bool = true) {
        self.signalParent = signalParent
        self.owner = owner
        self.id = id; self.bundle = bundle; self.element = element; self.parent = parent
    }

    deinit { removeObserver() }

    private func removeObserver() {
        if let observer, let observerLoop {
            CFRunLoopRemoveSource(observerLoop, AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observerLoop = nil
    }

    package func stop() {
        removeObserver()
        observer = nil
        failure = "窗口观察已结束。"
    }

    private func start() throws {
        if observer != nil { return }
        var result: AXObserver?
        let callback: AXObserverCallback = { _, element, notification, context in
            guard let context else { return }
            let owner = Unmanaged<WindowMonitor>.fromOpaque(context).takeUnretainedValue()
            owner.receive(element, notification as String)
        }
        try require(AXObserverCreate(id.pid,callback,&result) == .success, "暂时无法接收窗口变化通知，请稍后重试。")
        guard let result else { throw Refusal("暂时无法接收窗口变化通知，请稍后重试。") }
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXWindowMovedNotification, kAXWindowResizedNotification, kAXUIElementDestroyedNotification] {
            try require(AXObserverAddNotification(result,element,name as CFString,context) == .success,
                        "此应用暂时无法提供窗口变化通知，请在应用中调整窗口。")
        }
        observer = result
        let loop = CFRunLoopGetCurrent()!
        observerLoop = loop
        CFRunLoopAddSource(loop, AXObserverGetRunLoopSource(result), .defaultMode)
    }

    private func receive(_ source: AXUIElement, _ event: String) {
        guard CFEqual(source,element) else {
            failure = "原窗口已经关闭或系统观察对象发生变化。"; return
        }
        if event == kAXUIElementDestroyedNotification {
            if failure == nil, waitingFor == nil { destroyedAt = ProcessInfo.processInfo.systemUptime }
            failure = "原窗口收到销毁通知。"
            return
        }
        if waitingFor == nil, event == kAXWindowMovedNotification || event == kAXWindowResizedNotification {
            let firstNotice = !changes.pending
            changes.received(at: ProcessInfo.processInfo.systemUptime)
            if firstNotice && signalParent {
                // A nonblocking, coalesced wakeup to the verified parent. No window or
                // input data is sent; a missed signal falls back to its regular poll.
                var signal: UInt8 = 0x1E
                _ = Darwin.write(STDERR_FILENO, &signal, 1)
            }
            return
        }
        guard let waitingFor, event == waitingFor, notificationCount == 0 else {
            failure = "发生未经本次操作确认的窗口变化，已暂停并保留恢复记录。"; return
        }
        notificationCount += 1
    }

    private func check() throws {
        if let failure { throw Refusal(failure) }
        try require(getppid() == parent, "窗口管理会话已结束。")
    }

    private func read(boundary: Bool = false) throws -> AdmissionSample {
        try check()
        try require(boundary || !changes.pending, "有待核对的外部窗口变化。")
        var sample = try observation(owner,id,bundle,element, boundaryDisplay: boundary || acknowledgedMotion ? displayWitness : nil)
        sample.liveObservation = incarnation
        sample.recoveryVerified = true
        if let baseline {
            try require(sample.display == baseline.display, "窗口所属显示器已变化。")
        }
        try checkDesktop(sample.display)
        if let published = sample.minimum { lastPublishedMinimum = published }
        else if let frame = sample.axFrame {
            sample.minimum = witnessedSizes.minimum(at: frame)
            sample.usesWitnessedSize = true
        }
        return sample
    }

    private func pair(expected: SurfaceRect?, boundary: Bool = false, stageDeadline: TimeInterval? = nil,
                      stageReadPermit: (() throws -> Void)? = nil) throws -> AdmissionPair {
        try readWindowPair(expected: expected, stageDeadline: stageDeadline, stageReadPermit: stageReadPermit,
            now: { ProcessInfo.processInfo.systemUptime }, wait: drainWindowEvents,
            read: { try read(boundary: boundary) })
    }

    @MainActor private func stagePair(expected: SurfaceRect?, deadline: TimeInterval?,
                                      permit: (@MainActor () throws -> Void)?,
                                      landing: AdmissionSample? = nil) async throws -> AdmissionPair {
        @MainActor func checkRead() throws {
            guard let deadline, let permit else { return }
            try Task.checkCancellation()
            try permit()
            try require(ProcessInfo.processInfo.systemUptime < deadline, "本次调度布局已过期。")
        }
        let a: AdmissionSample
        if let landing {
            // The final setter was already followed by a permitted full read
            // after its exact notification. Keep that first sample local to
            // this final pair and take a new one after yielding the main actor.
            try check()
            try checkRead()
            guard deadline != nil, permit != nil, hasObserver, waitingFor == nil, !changes.pending
            else { throw StageSwitchError.interrupted }
            a = landing
        } else {
            a = try await afterStageWindowWait(0.004, permit: checkRead) { try read() }
        }
        let b = try await afterStageWindowWait(deadline != nil && permit != nil ? 0.004 : 0.095,
                                               permit: checkRead) { try read() }
        try checkRead()
        if landing != nil {
            try check()
            guard hasObserver, waitingFor == nil, !changes.pending, let expected, let desktop
            else { throw StageSwitchError.interrupted }
            return try Self.confirmedStageLanding(a, b, id: id, observer: incarnation,
                                                  frame: expected, desktop: desktop)
        }
        return try confirmedWindowPair(a, b, expected: expected)
    }

    private func retainPreparation(_ p: AdmissionPair) throws -> AdmissionPair {
        if baseline == nil {
            guard let display = p.second.display else { throw Refusal("无法核对原显示器。") }
            displayWitness = try boundaryDisplayWitness(display)
            baseline = p.second
            witnessedSizes.original = p.second.axFrame
            expectedFrame = p.second.cgFrame
        }
        return p
    }

    package func prepare(stageDeadline: TimeInterval? = nil, stageReadPermit: (() throws -> Void)? = nil) throws -> AdmissionPair {
        try check()
        try start()
        return try retainPreparation(pair(expected: expectedFrame, stageDeadline: stageDeadline, stageReadPermit: stageReadPermit))
    }

    @MainActor private func prepareStage(deadline: TimeInterval?, permit: (@MainActor () throws -> Void)?) async throws -> AdmissionPair {
        try check()
        try start()
        let pair = try await stagePair(expected: expectedFrame, deadline: deadline, permit: permit)
        return try retainPreparation(pair)
    }

    package func observeBoundary(_ frame: SurfaceRect) throws -> OrdinaryBoundaryObservation {
        try require(baseline != nil && expectedFrame == frame && displayWitness != nil, "窗口边界基线已失效。")
        try check()
        drainWindowEvents(0.004)
        func waiting() -> OrdinaryBoundaryObservation {
            .init(pair: nil, previous: frame, revision: changes.revision, settled: false)
        }
        if buttonDown { return waiting() }
        let revision = changes.revision
        guard revision == nil || changes.isSettled(at: ProcessInfo.processInfo.systemUptime, buttonDown: buttonDown) else { return waiting() }
        let p: AdmissionPair
        do { p = try pair(expected: revision == nil ? frame : nil, boundary: true) }
        catch {
            if failure == nil && (changes.revision != revision || buttonDown) { return waiting() }
            throw error
        }
        if changes.revision != revision || buttonDown { return waiting() }
        guard revision != nil else { return .init(pair: p, previous: frame, revision: nil, settled: true) }
        guard let actual = p.second.cgFrame else { throw Refusal("当前窗口位置无法确认。") }
        let ticket = try changes.offer(actual, at: ProcessInfo.processInfo.systemUptime, buttonDown: buttonDown)
        return .init(pair: p, previous: frame, revision: ticket, settled: true)
    }

    package func acknowledgeBoundary(from previous: SurfaceRect, current: SurfaceRect, revision: UUID) throws -> AdmissionPair {
        try require(baseline != nil && expectedFrame == previous && displayWitness != nil, "边界观测的原窗口已变化。")
        try changes.validate(revision, frame: current, at: ProcessInfo.processInfo.systemUptime, buttonDown: buttonDown)
        let p = try pair(expected: current, boundary: true)
        try changes.consume(revision, frame: current, at: ProcessInfo.processInfo.systemUptime, buttonDown: buttonDown)
        expectedFrame = current
        acknowledgedMotion = true
        return p
    }

    package func verify(_ frame: SurfaceRect, stageDeadline: TimeInterval? = nil,
                        stageReadPermit: (() throws -> Void)? = nil) throws -> AdmissionPair {
        try require(baseline != nil && expectedFrame == frame, "窗口位置暂时无法确认，本次调整已停止。请重试。")
        do { return try pair(expected: frame, stageDeadline: stageDeadline, stageReadPermit: stageReadPermit) }
        catch { failure = (error as? Refusal)?.message ?? "窗口状态无法核对。"; throw error }
    }

    package func closure(expected: SurfaceRect) throws -> OrdinaryWindowClosure {
        guard hasObserver, baseline != nil, expectedFrame == expected, waitingFor == nil,
              getppid() == parent else { throw Refusal("未取得原窗口的连续关闭见证。") }
        return try certifyAbsence()
    }

    /// An in-process Stage monitor retains the original AX object even without an ordinary layout grant.
    func stageClosure() throws -> OrdinaryWindowClosure {
        guard !signalParent, waitingFor == nil, getppid() == parent else { throw StageSwitchError.ownership }
        return try certifyAbsence()
    }

    private func certifyAbsence() throws -> OrdinaryWindowClosure {
        let notificationTime = destroyedAt
        let evidence: OrdinaryWindowClosure.Evidence = notificationTime == nil ? .invalidAXElement : .notification
        func absent() throws -> Bool {
            try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: bundle)
            if evidence == .invalidAXElement {
                // A timeout, lost permission, or an empty AXWindows list is not invalidation.
                var role: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
                try require(result == .invalidUIElement,
                            "未见原窗口销毁通知，原 AX 对象也未证实失效（\(result.rawValue)）。")
            }
            let current = try windows(id.pid)
            for candidate in current {
                guard !CFEqual(candidate, element), let candidateNumber = number(candidate),
                      candidateNumber != id.number else { throw Refusal("原窗口或编号的归属仍不明确。") }
            }
            let presence = NPReadWindowNumberPresence(id.number)
            try require(presence >= 0, "无法读取 WindowServer 中原窗口编号的状态。")
            try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: bundle)
            return presence == 0
        }
        let (first, second) = try confirmedRemovalTimes(now: { ProcessInfo.processInfo.systemUptime },
                                                        wait: drainWindowEvents, readAbsent: absent)
        certifiedClosed = true
        return .init(id: id, destroyed: notificationTime ?? first, firstAbsent: first, secondAbsent: second, evidence: evidence)
    }

    private(set) var desktop: OrdinaryDesktopIdentity?

    package func bindDesktop(_ value: OrdinaryDesktopIdentity) throws {
        try require(desktop == value || (desktop == nil && !hasObserver), "窗口授权所属桌面已变化。")
        try require(OrdinaryDesktopMembership.contains(id.number, display: value.display, record: value.record, uuid: value.uuid),
                    "未确认窗口唯一属于本屏当前的普通桌面。")
        desktop = value
    }

    private func checkDesktop(_ display: String?) throws {
        if let desktop {
            try require(display == desktop.display && OrdinaryDesktopMembership.contains(id.number,
                display: desktop.display, record: desktop.record, uuid: desktop.uuid), "窗口或显示器已离开获准桌面。")
        }
    }

    static func matchesStagePreparation(_ pair: AdmissionPair, id: ManagedWindowID, observer: UUID,
                                        frame: SurfaceRect, desktop: OrdinaryDesktopIdentity) -> Bool {
        [pair.first, pair.second].allSatisfy {
            $0.id == id && $0.liveObservation == observer && $0.recoveryVerified &&
                $0.axFrame == frame && $0.cgFrame == frame && $0.display == desktop.display
        }
    }

    static func confirmedStageLanding(_ first: AdmissionSample, _ second: AdmissionSample,
                                      id: ManagedWindowID, observer: UUID, frame: SurfaceRect,
                                      desktop: OrdinaryDesktopIdentity) throws -> AdmissionPair {
        let pair = try confirmedWindowPair(first, second, expected: frame)
        guard first.uptime < second.uptime,
              matchesStagePreparation(pair, id: id, observer: observer, frame: frame, desktop: desktop)
        else { throw StageSwitchError.interrupted }
        return pair
    }

    @MainActor private func validateStagePreparation(_ prepared: AdmissionPair, from: SurfaceRect,
        deadline: TimeInterval, permit: @MainActor () throws -> Void, focus: FrontFocus) throws {
        try check()
        guard hasObserver, waitingFor == nil, !changes.pending, baseline != nil, expectedFrame == from,
              let desktop, Self.matchesStagePreparation(prepared, id: id, observer: incarnation,
                                                           frame: from, desktop: desktop) else {
            throw StageSwitchError.interrupted
        }
        try Task.checkCancellation()
        try permit()
        try require(ProcessInfo.processInfo.systemUptime < deadline, "本次调度布局已过期。")
        try focus.check()
    }

    /// The R4 writer retains its monitor and observer while its waits release the
    /// MainActor. It rechecks the live permit before every next setter.
    @MainActor package func writeStage(from: SurfaceRect, to: SurfaceRect, expectedFocus: NativeSpaceWindow?,
        coordinatedReadback: Bool, deadline: TimeInterval, permit: @escaping () throws -> Void,
        readPermit: @escaping @MainActor () throws -> Void,
        confirmedStep: (OrdinaryWindowStep) -> Void) async throws -> AdmissionPair {
        try Task.checkCancellation()
        let start = ProcessInfo.processInfo.systemUptime
        let readPermission: (@MainActor () throws -> Void)? = coordinatedReadback ? readPermit : nil
        let reusePreparation = coordinatedReadback && expectedFocus != nil
        let preparedFocus: FrontFocus?
        if reusePreparation, let expectedFocus {
            try readPermit()
            let focus = try FrontFocus()
            guard focus.pid == expectedFocus.pid, let focused = focus.element,
                  number(focused) == expectedFocus.number,
                  try OrdinaryProcessImage.read(focus.pid).launch == expectedFocus.birth else {
                throw StageSwitchError.interrupted
            }
            preparedFocus = focus
        } else { preparedFocus = nil }
        let prepared = try await prepareStage(deadline: coordinatedReadback ? deadline : nil, permit: readPermission)
        guard prepared.first.cgFrame == from, prepared.second.cgFrame == from else { throw StageSwitchError.interrupted }
        let before: AdmissionPair
        if let preparedFocus {
            try validateStagePreparation(prepared, from: from, deadline: deadline, permit: readPermit, focus: preparedFocus)
            before = prepared
        } else {
            try readPermit()
            try require(baseline != nil && expectedFrame == from, "窗口位置暂时无法确认，本次调整已停止。请重试。")
            do { before = try await stagePair(expected: from, deadline: deadline, permit: readPermission) }
            catch { failure = (error as? Refusal)?.message ?? "窗口状态无法核对。"; throw error }
        }
        let plan = try placementPlan(from: from, to: to, before: before, placement: nil, retainedPeer: nil,
                                     stageDeadline: deadline, stagePermit: permit, preparedFocus: preparedFocus)
        guard let focus = plan.focus else { return before }
        let preparedAt = ProcessInfo.processInfo.systemUptime
        var prior = from, plannedPrior = from
        var landing: AdmissionSample?
        do {
            for planned in plan.route {
                let next = try nextPlacementStep(from: plannedPrior, to: planned, confirmed: prior, stage: plan.stagePlacement)
                if next != prior {
                    try focus.check()
                    let result = try await stageStep(from: prior, to: next, focus: focus, final: to,
                                                     deadline: deadline, permit: permit, readPermit: readPermit,
                                                     mayOpenPair: coordinatedReadback && planned == to)
                    confirmedStep(result.step)
                    prior = result.step.cg
                    landing = result.landing
                }
                plannedPrior = planned
            }
            let stepsEnded = ProcessInfo.processInfo.systemUptime
            let confirmed = try await stagePair(expected: prior, deadline: deadline, permit: readPermission,
                                                landing: landing)
            let result = try finishPlacement(confirmed, frame: prior, focus: focus, fence: nil, recordsSize: true)
            if ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil {
                let end = ProcessInfo.processInfo.systemUptime
                let facts: [String: Any] = ["event": "stagePlacementConfirmed", "uptime": end,
                    "usedFinalStepObservation": landing != nil, "preparationMS": (preparedAt - start) * 1000,
                    "stepsMS": (stepsEnded - preparedAt) * 1000, "confirmationMS": (end - stepsEnded) * 1000,
                    "observationGapMS": (confirmed.second.uptime - confirmed.first.uptime) * 1000]
                if var data = try? JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys]) {
                    data.append(0x0a)
                    try? FileHandle.standardError.write(contentsOf: data)
                }
            }
            return result
        } catch {
            failure = (error as? Refusal)?.message ?? "未能确认窗口操作，已暂停。"
            throw error
        }
    }

    private struct PlacementPlan {
        let route: [SurfaceRect], focus: FrontFocus?, fence: PairPlacementFence?, stagePlacement: Bool
    }

    private func placementPlan(from: SurfaceRect, to: SurfaceRect, before: AdmissionPair,
        placement: OrdinaryWindowPairPlacement?, retainedPeer: AXUIElement?, stageDeadline: TimeInterval?,
        stagePermit: (() throws -> Void)?, preparedFocus: FrontFocus?) throws -> PlacementPlan {
        try checkDesktop(before.second.display)
        guard let floor = before.second.minimum, let display = before.second.display, to.geometry.isValid,
              try displayID(to) == display else { throw Refusal("目标超出可证实的窗口尺寸或显示区域。") }

        let fence: PairPlacementFence?
        let route: [SurfaceRect]
        if let placement {
            try require((desktop == nil || desktop == placement.desktop) && display == placement.desktop.display,
                        "本次双窗操作与原窗口或显示器授权不符。")
            let scope = try PairPlacementFence(placement, member: id, destination: to, retainedPeer: retainedPeer)
            try scope.check(memberFrame: from, memberElement: element)
            try checkExplicitMinimum(to)
            fence = scope
            route = PairPlacementGeometry.steps(from: from, to: to)
        } else if stageDeadline != nil && stagePermit != nil {
            // A selected R4 group has an original AX receiver, durable placement
            // record, exact desktop and a live input permit. As with an explicit
            // pair drop, its previous maximized size is not the app's minimum.
            try checkExplicitMinimum(to)
            fence = nil
            route = PairPlacementGeometry.steps(from: from, to: to)
        } else {
            let usingWitness = before.first.usesWitnessedSize == true && before.second.usesWitnessedSize == true
            let fits = usingWitness ? witnessedSizes.allowsOrdinary(to, currentFloor: floor) : to.width >= floor.width && to.height >= floor.height
            try require(fits, "目标超出可证实的窗口尺寸。")
            if usingWitness, witnessedSizes.latestPair != nil, let known = lastPublishedMinimum {
                try require(to.width >= known.width && to.height >= known.height, "目标小于应用已公布的最小尺寸。")
            }
            fence = nil
            if usingWitness && witnessedSizes.latestPair != nil {
                // Returning from a narrower, taller size must not try a narrow-and-short
                // combination that neither of the two actual size witnesses established.
                route = PairPlacementGeometry.steps(from: from, to: to)
            } else {
                let narrow = SurfaceRect(x:from.x,y:from.y,width:min(from.width,to.width),height:min(from.height,to.height))
                let positioned = SurfaceRect(x:to.x,y:to.y,width:narrow.width,height:narrow.height)
                route = [narrow, positioned, to]
            }
        }
        if from == to { return .init(route: [], focus: nil, fence: fence, stagePlacement: false) }
        let focus: FrontFocus
        if let preparedFocus { focus = preparedFocus }
        else { focus = try FrontFocus() }
        if acknowledgedMotion, let witness = displayWitness {
            for step in route { _ = try boundaryDisplayID(step, witness: witness) }
        }
        return .init(route: route, focus: focus, fence: fence,
                     stagePlacement: placement == nil && stageDeadline != nil && stagePermit != nil)
    }

    private func nextPlacementStep(from: SurfaceRect, to: SurfaceRect, confirmed: SurfaceRect, stage: Bool) throws -> SurfaceRect {
        guard let next = PairPlacementGeometry.nextStep(from: from, to: to, confirmed: confirmed, allowInwardSize: stage)
        else { throw Refusal("写入期间出现其他窗口几何。") }
        return next
    }

    private func finishPlacement(_ confirmed: AdmissionPair, frame: SurfaceRect, focus: FrontFocus,
                                 fence: PairPlacementFence?, recordsSize: Bool) throws -> AdmissionPair {
        try checkDesktop(confirmed.second.display)
        try fence?.check(memberFrame: frame, memberElement: element)
        try focus.check()
        expectedFrame = frame
        acknowledgedMotion = false
        return recordsSize ? recordPairSize(confirmed, frame: frame) : confirmed
    }

    package func write(from: SurfaceRect, to: SurfaceRect, placement: OrdinaryWindowPairPlacement?, retainedPeer: AXUIElement?,
               stageDeadline: TimeInterval? = nil, stagePermit: (() throws -> Void)? = nil,
               stageReadPermit: (() throws -> Void)? = nil, confirmedStep: (OrdinaryWindowStep) -> Void) throws -> AdmissionPair {
        let readPermit = stageDeadline != nil && stagePermit != nil ? stageReadPermit : nil
        let before = try verify(from, stageDeadline: stageDeadline, stageReadPermit: readPermit)
        let plan = try placementPlan(from: from, to: to, before: before, placement: placement, retainedPeer: retainedPeer,
                                     stageDeadline: stageDeadline, stagePermit: stagePermit, preparedFocus: nil)
        guard let focus = plan.focus else { return plan.fence == nil ? before : recordPairSize(before, frame: to) }
        let fence = plan.fence
        var prior = from, plannedPrior = from
        do {
            for planned in plan.route {
                let next = try nextPlacementStep(from: plannedPrior, to: planned, confirmed: prior, stage: plan.stagePlacement)
                if next == prior {
                    plannedPrior = planned
                    continue
                }
                try focus.check()
                let result = try step(from: prior, to: next, focus: focus, fence: fence, final: to,
                                      stageDeadline: stageDeadline, stagePermit: stagePermit)
                confirmedStep(result)
                prior = result.cg
                plannedPrior = planned
            }
            // The R4 resize may have an inward one-point readback before a move.
            // These two observations must exactly match that actual geometry.
            let confirmed = try pair(expected: prior, stageDeadline: stageDeadline, stageReadPermit: readPermit)
            return try finishPlacement(confirmed, frame: prior, focus: focus, fence: fence,
                                       recordsSize: fence != nil || stagePermit != nil)
        } catch {
            failure = (error as? Refusal)?.message ?? "未能确认窗口操作，已暂停。"
            throw error
        }
    }

    // Both AX/CG samples and any submitted primitives confirmed this exact size.
    private func recordPairSize(_ pair: AdmissionPair, frame: SurfaceRect) -> AdmissionPair {
        witnessedSizes.confirmed(frame)
        func measured(_ sample: AdmissionSample) -> AdmissionSample {
            var result = sample
            if sample.usesWitnessedSize == true { result.minimum = witnessedSizes.minimum(at: frame) }
            return result
        }
        return .init(first: measured(pair.first), second: measured(pair.second))
    }

    private func checkExplicitMinimum(_ target: SurfaceRect) throws {
        let current = OrdinaryMinimumEvidence.read(element)
        if case .published(let size) = current { lastPublishedMinimum = .init(width: size.width, height: size.height) }
        try require(current.permits(target, lastPublished: lastPublishedMinimum),
                    "窗口的最小尺寸尚不支持此布局。")
    }

    private func submitStep(from: SurfaceRect, to: SurfaceRect, focus: FrontFocus, fence: PairPlacementFence?,
                      final: SurfaceRect, stageDeadline: TimeInterval?, stagePermit: (() throws -> Void)?) throws -> String {
        let pre = try read()
        let targetDisplay = try acknowledgedMotion ? displayWitness.map { try boundaryDisplayID(to, witness: $0) } : displayID(to)
        try require(pre.cgFrame == from && pre.axFrame == from && pre.display == targetDisplay, "写入前窗口几何或身份变化。")
        let moving = from.x != to.x || from.y != to.y
        let event = moving ? kAXWindowMovedNotification : kAXWindowResizedNotification
        let key = moving ? kAXPositionAttribute : kAXSizeAttribute
        var p = CGPoint(x:to.x,y:to.y), size = CGSize(width:to.width,height:to.height)
        guard let value = moving ? AXValueCreate(.cgPoint,&p) : AXValueCreate(.cgSize,&size) else { throw Refusal("无法构造 AX 几何。") }
        try checkDesktop(pre.display)
        if let fence {
            try checkExplicitMinimum(final)
            try fence.check(memberFrame: from, memberElement: element)
        }
        try check()
        try focus.check()
        // A held button can precede the target's completed drag notification.
        try require(!buttonDown, "鼠标操作尚未结束，暂不调整窗口。")
        try fence?.checkCurrentSpace()
        if let stagePermit {
            try checkExplicitMinimum(final)
            let physicalInput = WindowSelectionInput.counters()
            try stagePermit()
            try checkDesktop(pre.display)
            try focus.check()
            try require(physicalInput == WindowSelectionInput.counters() && !StageManagerPreference.ownsWindowDispatch && !buttonDown,
                        "写入前的原窗口、输入或系统控制状态已改变。")
        }
        waitingFor = event; notificationCount = 0
        if let stageDeadline { try require(ProcessInfo.processInfo.systemUptime < stageDeadline, "本次调度布局已过期。") }
        let rc = AXUIElementSetAttributeValue(element,key as CFString,value)
        if fence != nil && rc != .success {
            let outcome: String
            switch rc {
            case .illegalArgument, .attributeUnsupported, .apiDisabled, .invalidUIElement, .notImplemented:
                outcome = "AX 拒绝了操作"
            default:
                outcome = "AX 未确认操作结果"
            }
            throw Refusal(outcome + "（" + key + "，" + String(rc.rawValue) + "）。已保留恢复记录。")
        }
        try require(rc == .success, "AX 几何操作被拒绝（" + String(rc.rawValue) + "）。")
        return event
    }

    private func readStep(from: SurfaceRect, to: SurfaceRect, focus: FrontFocus, fence: PairPlacementFence?,
                          final: SurfaceRect, stageDeadline: TimeInterval?, stagePermit: (() throws -> Void)?)
        throws -> (step: OrdinaryWindowStep, sample: AdmissionSample)? {
        let moving = from.x != to.x || from.y != to.y
        let event = moving ? kAXWindowMovedNotification : kAXWindowResizedNotification
        let key = moving ? kAXPositionAttribute : kAXSizeAttribute
        try check()
        if let s = try? read(), let ax = s.axFrame, let cg = s.cgFrame {
            let requestedStageResize = fence == nil && !moving &&
                to.width == final.width && to.height == final.height && stageDeadline != nil && stagePermit != nil
            switch OrdinaryGeometryReadback.assess(from: from, to: to, ax: ax, cg: cg,
                notifications: notificationCount, allowInwardSize: requestedStageResize) {
            case .pending: break
            case .unexpected:
                if fence != nil {
                    throw Refusal("AX 已接受 " + key + "，实际 AX/CG 几何为 " +
                                  "(\(cg.x), \(cg.y), \(cg.width), \(cg.height))，与目标不符。已停止并保留恢复记录。")
                }
                throw Refusal("写入期间出现其他窗口几何。")
            case .confirmed:
                try fence?.check(memberFrame: to, memberElement: element)
                try focus.check()
                return (OrdinaryWindowStep(from: from, to: to, ax: ax, cg: cg, notification: event, uptime: s.uptime), s)
            }
        }
        return nil
    }

    private func step(from: SurfaceRect, to: SurfaceRect, focus: FrontFocus, fence: PairPlacementFence?,
                      final: SurfaceRect, stageDeadline: TimeInterval?, stagePermit: (() throws -> Void)?) throws -> OrdinaryWindowStep {
        drainWindowEvents(0.006)
        defer { waitingFor = nil }
        let event = try submitStep(from: from, to: to, focus: focus, fence: fence, final: final,
                                   stageDeadline: stageDeadline, stagePermit: stagePermit)
        let end = ProcessInfo.processInfo.systemUptime + 0.8
        repeat {
            drainWindowEvents(0.025)
            if let result = try readStep(from: from, to: to, focus: focus, fence: fence, final: final,
                                          stageDeadline: stageDeadline, stagePermit: stagePermit) { return result.step }
        } while ProcessInfo.processInfo.systemUptime < end
        throw Refusal("系统未在时限内共同确认 AX、CG 和对应窗口事件（" + event + "，通知 " + String(notificationCount) + "）。")
    }

    @MainActor private func stageStep(from: SurfaceRect, to: SurfaceRect, focus: FrontFocus,
                                      final: SurfaceRect, deadline: TimeInterval, permit: @escaping () throws -> Void,
                                      readPermit: @escaping @MainActor () throws -> Void,
                                      mayOpenPair: Bool) async throws -> (step: OrdinaryWindowStep, landing: AdmissionSample?) {
        defer { waitingFor = nil }
        let event = try await afterStageWindowWait(0.006, permit: readPermit) {
            try submitStep(from: from, to: to, focus: focus, fence: nil, final: final,
                           stageDeadline: deadline, stagePermit: permit)
        }
        let end = ProcessInfo.processInfo.systemUptime + 0.8
        repeat {
            let result = try await afterStageWindowWait(0.025) { () throws -> (OrdinaryWindowStep, AdmissionSample?)? in
                let opening = mayOpenPair && notificationCount == 1 && waitingFor == event
                if opening {
                    try readPermit()
                    try require(ProcessInfo.processInfo.systemUptime < deadline, "本次调度布局已过期。")
                }
                guard let confirmed = try readStep(from: from, to: to, focus: focus, fence: nil, final: final,
                                                   stageDeadline: deadline, stagePermit: permit) else { return nil }
                return (confirmed.step, opening ? confirmed.sample : nil)
            }
            if let result { return result }
        } while ProcessInfo.processInfo.systemUptime < end
        throw Refusal("系统未在时限内共同确认 AX、CG 和对应窗口事件（" + event + "，通知 " + String(notificationCount) + "）。")
    }
}
