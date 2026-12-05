import AppKit
import ApplicationServices
import CReadOnlySpaces
import NearpaneCore

/// A bound forced raise always reaches permitWrite's complete post-grant read.
/// Front/focus observations in between do not write or authorize the raise.
func validateFocusAfterActivation(scope: OrdinaryFocusScope?, requireRaise: Bool,
                                  validate: () throws -> Void) throws {
    if scope == nil || !requireRaise { try validate() }
}

/// A direct, single user selection. No frame setters, keyboard shortcuts or Space actions.
package func focusCurrentWindow(id: ManagedWindowID, element: AXUIElement, owner: OrdinaryOwnerIdentity,
                        bundle: String, frame: SurfaceRect, display: String, deadline: TimeInterval, space: String? = nil,
                        scope: OrdinaryFocusScope? = nil, timing: WindowFocusTiming? = nil, windowlessHelper: Bool = true,
                        requireRaise: Bool = false, raiseResult: ((AXError) -> Void)? = nil, permit: () throws -> Void) throws {
    let tracing = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil
    let began = tracing ? ProcessInfo.processInfo.systemUptime : nil
    let attempt = tracing ? (timing?.id ?? UUID()).uuidString : nil
    var phase = "initial-focus", completed = false
    var setters = [[String: Any]](), waits = [[String: Any]]()
    var frontReads = 0, rejectedFrontReads = 0, frontResultOverflow = 0
    var frontResults = [String: Int](), frontRejections = [String: Int]()
    var firstFrontRead: [String: Any]?, lastFrontRead: [String: Any]?, lastFrontRejection: [String: Any]?
    defer {
        if let began, let attempt {
            let ended = ProcessInfo.processInfo.systemUptime
            let facts: [String: Any] = ["event": "stageCurrentWindowFocus", "attempt": attempt,
                "pid": id.pid, "birth": id.launch, "window": id.number, "requiresRaise": requireRaise,
                "phase": phase, "completed": completed, "setters": setters, "waits": waits,
                "frontPIDReads": frontReads, "rejectedFrontPIDReads": rejectedFrontReads,
                "frontPIDResults": frontResults, "frontPIDResultOverflow": frontResultOverflow,
                "frontPIDRejections": frontRejections,
                "firstFrontRead": firstFrontRead.map { $0 as Any } ?? NSNull(),
                "lastFrontRead": lastFrontRead.map { $0 as Any } ?? NSNull(),
                "lastFrontRejection": lastFrontRejection.map { $0 as Any } ?? NSNull(),
                "began": began, "uptime": ended, "durationMS": (ended - began) * 1000]
            if var data = try? JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys]) {
                data.append(0x0a); try? FileHandle.standardError.write(contentsOf: data)
            }
        }
    }
    func observedWrite(_ action: WindowFocusTiming.Write, _ write: () -> AXError) -> AXError {
        guard tracing else { return write() }
        let began = ProcessInfo.processInfo.systemUptime
        let result = write()
        let ended = ProcessInfo.processInfo.systemUptime
        setters.append(["action": action.rawValue, "executed": true, "returned": true,
                        "axError": result.rawValue, "began": began, "uptime": ended,
                        "durationMS": (ended - began) * 1000])
        return result
    }
    let app = AXUIElementCreateApplication(id.pid)
    var writes = WindowFocusTiming.Writes(timing, .worker)
    try require(AXUIElementSetMessagingTimeout(app, 0.18) == .success, "无法及时核对应用。")
    func activeNumbers() -> Set<UInt32> {
        // The worker services its command pipe on the main CFRunLoop.
        MainActor.assumeIsolated {
            Set((NSWindow.windowNumbers(options: .allApplications) ?? []).compactMap { UInt32(exactly: $0.int64Value) })
        }
    }
    func exact(_ key: String) -> Bool {
        guard let value = attribute(app, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
        return CFEqual(value, element)
    }
    if space != nil {
        try require(NPReadOnlySpacesOpen() == 1, "系统无法确认这个后台窗口所属的桌面。")
    }
    func isMember(_ number: UInt32) -> Bool {
        guard let space else { return false }
        return OrdinaryDesktopMembership.contains(number, display: display, record: space)
    }
    func validate(presented: Bool = false, allowMinimized: Bool = false) throws {
        let now = ProcessInfo.processInfo.systemUptime
        try require(deadline >= now && deadline - now <= 12, "桌面已变化，请重新选择。")
        try checkOwner(owner, pid: id.pid, launch: id.launch, bundle: bundle)
        if let scope {
            let trace = CurrentFocusScope.Trace()
            let evidence = CurrentFocusScope.inspect(scope, number: id.number, trace: trace, windowlessHelper: windowlessHelper) {
                CurrentFocusScope.original(id, element: element, frame: frame, display: display, trace: trace)
            }
            if evidence != .confirmed { timing?.scopeFindings(trace.findings, from: .worker) }
            try require(evidence == .confirmed, "已绑定的窗口、可见位置或当前桌面已变化。")
            return
        }
        let matches = try windows(id.pid).filter { number($0) == id.number }
        guard matches.count == 1 && CFEqual(matches[0], element), let fields = OrdinaryFocusAttributes(element),
              allowMinimized || fields.minimized == false else { throw Refusal("原窗口已关闭、重建或进入其他状态。") }
        let rect = fields.frame
        let ax = SurfaceRect(x: rect.origin.x, y: rect.origin.y, width: rect.width, height: rect.height)
        let screen = try displayID(ax)
        guard screen == display, space == nil || isMember(id.number),
              let row = WindowSurfaceRecord(number: id.number), row.pid == id.pid, row.layer == 0 else {
            throw Refusal("窗口已离开当前桌面，或其显示位置已改变。")
        }
        if space == nil || presented {
            try require((space != nil || ax == frame) && activeNumbers().contains(id.number) &&
                        row.isOnscreen && ax == row.frame,
                        "系统尚未确认这扇窗口在当前桌面置前。")
        }
    }
    func permitWrite() throws {
        guard scope != nil else { return try permit() }
        try CurrentFocusScope.authorizeStep(permit: permit) {
            try validate()
            try require(ProcessInfo.processInfo.systemUptime < deadline, "原选窗操作已超时。")
        }
    }
    // The exact front application's AX window and process birth are observable even
    // when global AXFocusedApplication fails. Keep pumping the main run loop below
    // so NSWorkspace also observes a newly activated application.
    func frontPID() -> pid_t? {
        guard tracing else { return try? FrontFocus.verifiedPID() }
        return try? FrontFocus.verifiedPID { observed in
            frontReads += 1
            if firstFrontRead == nil { firstFrontRead = observed }
            lastFrontRead = observed
            let result = (observed["verifiedPID"] as? pid_t).map { String($0) } ?? "unverified"
            if frontResults[result] != nil || frontResults.count < 16 { frontResults[result, default: 0] += 1 }
            else { frontResultOverflow += 1 }
            if let reason = observed["rejection"] as? String {
                rejectedFrontReads += 1; frontRejections[reason, default: 0] += 1
                lastFrontRejection = observed
            }
        }
    }
    func waitFor(_ seconds: Double, phase waitPhase: String, until condition: () -> Bool) -> Bool {
        let started = ProcessInfo.processInfo.systemUptime
        let end = min(deadline, started + seconds)
        let readsBefore = frontReads, rejectionsBefore = rejectedFrontReads
        var attempts = 0, matched = false
        var conditionDuration = 0.0, runLoopDuration = 0.0, longestCondition = 0.0, longestRunLoop = 0.0
        defer {
            if tracing {
                waits.append(["phase": waitPhase, "budgetMS": seconds * 1000, "attempts": attempts,
                    "matched": matched, "durationMS": (ProcessInfo.processInfo.systemUptime - started) * 1000,
                    "conditionDurationMS": conditionDuration * 1000, "runLoopDurationMS": runLoopDuration * 1000,
                    "maxConditionMS": longestCondition * 1000, "maxRunLoopMS": longestRunLoop * 1000,
                    "frontPIDReads": frontReads - readsBefore, "rejectedFrontPIDReads": rejectedFrontReads - rejectionsBefore,
                    "lastVerifiedPID": frontReads > readsBefore ? lastFrontRead?["verifiedPID"] ?? NSNull() : NSNull(),
                    "lastRejection": frontReads > readsBefore ? lastFrontRead?["rejection"] ?? NSNull() : NSNull()])
            }
        }
        while true {
            attempts += 1
            let conditionBegan = tracing ? ProcessInfo.processInfo.systemUptime : 0
            let satisfied = condition()
            if tracing {
                let elapsed = ProcessInfo.processInfo.systemUptime - conditionBegan
                conditionDuration += elapsed; longestCondition = max(longestCondition, elapsed)
            }
            if satisfied { matched = true; return true }
            let remaining = end - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return false }
            // The command pipe is re-enabled only after this handler returns.
            let runLoopBegan = tracing ? ProcessInfo.processInfo.systemUptime : 0
            // A bound R4 activation rechecks the real frontmost receiver after
            // each handled source, within the same original wait budget.
            CFRunLoopRunInMode(.defaultMode, min(0.018, remaining),
                scope != nil && requireRaise && waitPhase == "frontmost")
            if tracing {
                let elapsed = ProcessInfo.processInfo.systemUptime - runLoopBegan
                runLoopDuration += elapsed; longestRunLoop = max(longestRunLoop, elapsed)
            }
        }
    }
    func focused() -> Bool { frontPID() == id.pid && exact(kAXFocusedWindowAttribute) }
    if scope == nil, space != nil, attribute(element, kAXMinimizedAttribute) as? Bool == true {
        phase = "unminimize"
        try validate(allowMinimized: true)
        try permitWrite()
        writes.before(.unminimize)
        try require(observedWrite(.unminimize) { AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) } == .success &&
                    waitFor(0.7, phase: "unminimize") { attribute(element, kAXMinimizedAttribute) as? Bool == false },
                    "应用未能展开这扇最小化的窗口。")
        try validate()
    }
    if focused() {
        phase = "already-focused-validation"
        try validate(presented: true)
        try require(focused(), "焦点已离开所选窗口。")
        if !requireRaise {
            timing?.confirmed(.worker)
            completed = true; phase = "confirmed"
            return
        }
    }
    phase = "origin"
    guard let origin = frontPID() else { throw Refusal("系统未提供当前前台应用。") }
    if origin != id.pid {
        if !exact(kAXMainWindowAttribute) {
            phase = "main-window-setter"
            // The scoped permit performs the same complete read after the Host
            // grant, including input continuity. A second read before that
            // read-only handshake cannot make the later write proof fresher.
            if scope == nil { try validate() }
            try permitWrite()
            try require(frontPID() == origin, "前台已变化，请重新选择。")
            writes.before(.main)
            try require(observedWrite(.main) { AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue) } == .success,
                        "应用未允许选中这扇窗口。")
        }
        phase = "main-window-wait"
        let mainIsTarget = waitFor(0.35, phase: "main-window") { exact(kAXMainWindowAttribute) }
        // A bound forced raise still has a complete post-grant read before
        // either remaining setter. This checkpoint itself only observes state.
        try validateFocusAfterActivation(scope: scope, requireRaise: requireRaise) { try validate() }
        // Admission binds this window. A sibling on a different Space neither authorizes
        // the selected window nor prevents selecting it after its desktop is current.
        try require(mainIsTarget && exact(kAXMainWindowAttribute) &&
                    (isMember(id.number) || activeNumbers().contains(id.number)),
                    "无法确认置前会留在当前桌面。")
        let before = frontPID()
        try require(before == origin || before == id.pid, "前台已变化，请重新选择。")
        if before != id.pid {
            phase = "frontmost-setter"
            if scope == nil { try validate() }
            try permitWrite()
            try require(frontPID() == origin && exact(kAXMainWindowAttribute), "前台已变化，请重新选择。")
            writes.before(.frontmost)
            try require(observedWrite(.frontmost) { AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue) } == .success,
                        "系统未允许所选应用成为前台。")
        }
        phase = "frontmost-wait"
        try require(waitFor(0.9, phase: "frontmost") { frontPID() == id.pid }, "macOS 未将所选应用带到前台。")
    }
    // Activation can restore the app's previous key window. Select the requested
    // window after activation and never substitute a sibling.
    phase = "post-activation-validation"
    try validateFocusAfterActivation(scope: scope, requireRaise: requireRaise) { try validate() }
    try require(frontPID() == id.pid, "前台已变化，请重新选择。")
    // A Stage focus also repairs stacking. Keyboard focus, including focus
    // obtained by activating the app, does not replace the exact AX raise.
    if requireRaise || !focused() {
        phase = "raise"
        try permitWrite()
        try require(frontPID() == id.pid, "前台已变化，请重新选择。")
        // A retained Stage window uses a 180 ms AX receiver and a subsequent
        // 120 ms focus observation. Give this single write the unused portion of
        // that same interval, since AX can apply a raise before acknowledging it.
        // The ordinary path and the retained receiver's subsequent read timeout stay separate.
        let stageRaise = requireRaise && scope != nil
        let started = ProcessInfo.processInfo.systemUptime
        let raiseDeadline = min(deadline, started + 0.30)
        if stageRaise {
            let remaining = Float(raiseDeadline - started)
            try require(remaining > 0 && AXUIElementSetMessagingTimeout(element, remaining) == .success,
                        "无法核对原窗口的置前时限。")
        }
        writes.before(.raise)
        let result = observedWrite(.raise) { AXUIElementPerformAction(element, kAXRaiseAction as CFString) }
        let restored = !stageRaise || AXUIElementSetMessagingTimeout(element, 0.18) == .success
        raiseResult?(result)
        try require(restored, "无法恢复原窗口的读取时限。")
        try require(result == .success, "原窗口未确认置前操作。")
        let focusWait = stageRaise ? min(0.12, max(0, raiseDeadline - ProcessInfo.processInfo.systemUptime)) : 0.12
        if !waitFor(focusWait, phase: "raised-focus", until: focused) {
            try validate()
            try require(frontPID() == id.pid, "前台已变化，请重新选择。")
            var writable = DarwinBoolean(false)
            if AXUIElementIsAttributeSettable(app, kAXFocusedWindowAttribute as CFString, &writable) == .success && writable.boolValue {
                phase = "focused-window-setter"
                if scope == nil { try validate() }
                try permitWrite()
                try require(frontPID() == id.pid, "前台已变化，请重新选择。")
                writes.before(.focusedWindow)
                try require(observedWrite(.focusedWindow) { AXUIElementSetAttributeValue(app, kAXFocusedWindowAttribute as CFString, element) } == .success,
                            "应用拒绝将焦点交给所选窗口。")
            } else if !exact(kAXMainWindowAttribute) {
                phase = "fallback-main-window-setter"
                if scope == nil { try validate() }
                try permitWrite()
                try require(frontPID() == id.pid, "前台已变化，请重新选择。")
                writes.before(.main)
                try require(observedWrite(.main) { AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue) } == .success,
                            "应用未允许选中这扇窗口。")
            }
        }
    }
    phase = "final-focus-wait"
    let confirmed = waitFor(0.65, phase: "final-focus", until: focused)
    let presented = confirmed && scope == nil && space != nil && waitFor(0.8, phase: "presented") { (try? validate(presented: true)) != nil }
    if !presented { try validate(presented: true) }
    try require(confirmed && focused(), "应用已在前台，但系统未确认这扇窗口获得焦点。")
    timing?.confirmed(.worker)
    completed = true; phase = "confirmed"
}
