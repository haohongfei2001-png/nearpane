// Compiled in the fixture-owned SplitViewHelper. Receivers and menu text stay in this process.
// Only codes, original-object matches and monotonic times enter the diagnostic receipt.
private struct OriginalSplitMenus {
    let pid: pid_t
    let bar: AXUIElement, windowItem: AXUIElement, windowMenu: AXUIElement
    let fullItem: AXUIElement, fullMenu: AXUIElement, left: AXUIElement

    static func title(_ item: AXUIElement, name: String, record: ((String, Any) -> Void)?) -> String? {
        record?("initialReadBoundary", name)
        var raw: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &raw)
        record?(name + "Read", status.rawValue)
        let title = status == .success ? raw as? String : nil
        record?(name + "Present", title?.isEmpty == false)
        return title?.isEmpty == false ? title : nil
    }

    static func match(root: AXUIElement, left: AXUIElement, pid: pid_t, record: ((String, Any) -> Void)? = nil) -> Self? {
        func exact(_ item: AXUIElement, _ role: String) -> Bool {
            var owner: pid_t = 0
            return AXUIElementGetPid(item, &owner) == .success && owner == pid &&
                value(item, kAXRoleAttribute) as? String == role
        }
        func parent(_ item: AXUIElement, role: String, name: String) -> AXUIElement? {
            record?("initialReadBoundary", name + "Parent")
            var raw: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(item, kAXParentAttribute as CFString, &raw)
            record?(name + "ParentError", status.rawValue)
            guard status == .success, let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
            let parent = raw as! AXUIElement
            let originalRole = exact(parent, role)
            record?(name + "OriginalOwnerAndRole", originalRole)
            guard originalRole else { return nil }
            record?("initialReadBoundary", name + "Children")
            var childrenRaw: CFTypeRef?
            let childrenStatus = AXUIElementCopyAttributeValue(parent, kAXChildrenAttribute as CFString, &childrenRaw)
            record?(name + "ChildrenRead", childrenStatus.rawValue)
            guard childrenStatus == .success, let children = childrenRaw as? [AXUIElement] else { return nil }
            record?(name + "Children", children.count)
            guard children.count <= 128 else { return nil }
            let matches = children.filter { CFEqual($0, item) }.count
            record?(name + "OriginalChildCount", matches)
            return matches == 1 ? parent : nil
        }
        record?("initialReadBoundary", "leftOwnerAndRole")
        guard exact(left, kAXMenuItemRole),
              let fullMenu = parent(left, role: kAXMenuRole, name: "fullMenu"),
              let fullItem = parent(fullMenu, role: kAXMenuItemRole, name: "fullItem"),
              let name = title(fullItem, name: "fullTitle", record: record),
              name.localizedCaseInsensitiveContains("full screen") || name.contains("全屏"),
              let windowMenu = parent(fullItem, role: kAXMenuRole, name: "windowMenu"),
              let windowItem = parent(windowMenu, role: kAXMenuBarItemRole, name: "windowItem"),
              let windowTitle = title(windowItem, name: "windowTitle", record: record),
              ["Window", "窗口", "視窗"].contains(windowTitle),
              let bar = parent(windowItem, role: kAXMenuBarRole, name: "bar") else { return nil }
        record?("initialReadBoundary", "rootMenuBar")
        var raw: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(root, kAXMenuBarAttribute as CFString, &raw)
        record?("rootMenuBarRead", status.rawValue)
        let matches = status == .success && raw.map { CFGetTypeID($0) == AXUIElementGetTypeID() && CFEqual($0, bar) } == true
        record?("rootMenuBarOriginalMatches", matches)
        guard matches else { return nil }
        return Self(pid: pid, bar: bar, windowItem: windowItem, windowMenu: windowMenu,
                    fullItem: fullItem, fullMenu: fullMenu, left: left)
    }

}

private final class SplitMenuWatch {
    private var observer: AXObserver?
    private var objects: [(String, AXUIElement)]
    private let pid: pid_t, birth: UInt64
    private var events = [Object](), registrations = [Object]()
    private let mutex = NSLock()
    private let stopSignal = DispatchSemaphore(value: 0)
    private var truncated = false
    private(set) var started = false
    var overflow: Bool { mutex.withLock { truncated } }

    init(root: AXUIElement, source: AXUIElement, menus: OriginalSplitMenus, birth: UInt64) {
        self.pid = menus.pid; self.birth = birth
        objects = [("windowMenu", menus.windowMenu), ("fullMenu", menus.fullMenu),
                   ("windowItem", menus.windowItem), ("fullItem", menus.fullItem),
                   ("left", menus.left), ("source", source)]
        var observer: AXObserver?
        let error = AXObserverCreate(pid, { _, element, note, context in
            guard let context else { return }
            let watch = Unmanaged<SplitMenuWatch>.fromOpaque(context).takeUnretainedValue()
            watch.received(element, note as String)
        }, &observer)
        registrations.append(["receiver":"originalApp", "creation": error.rawValue])
        guard error == .success, let observer else { return }
        self.observer = observer
        let context = Unmanaged.passUnretained(self).toOpaque()
        for (receiver, name, event) in [
            (root, "originalApp", kAXMenuOpenedNotification),
            (root, "originalApp", kAXMenuClosedNotification),
            (root, "originalApp", kAXMenuItemSelectedNotification),
            (source, "originalSource", kAXWindowResizedNotification)
        ] {
            let result = AXObserverAddNotification(observer, receiver, event as CFString, context)
            registrations.append(["receiver":name, "notification":event, "status":result.rawValue])
        }
        // Menu AXPress can wait for AppKit. Its caller stays on MainActor and validates
        // authority immediately before writing; only this read-only observer runs elsewhere.
        let ready = DispatchSemaphore(value: 0)
        DispatchQueue(label: "nearpane.fixture.split.menu-observer").async { [self] in
            let loop = CFRunLoopGetCurrent()
            let source = AXObserverGetRunLoopSource(observer)
            CFRunLoopAddSource(loop, source, .defaultMode)
            ready.signal()
            let end = ProcessInfo.processInfo.systemUptime + 10
            while stopSignal.wait(timeout: .now()) == .timedOut && ProcessInfo.processInfo.systemUptime < end {
                CFRunLoopRunInMode(.defaultMode, 0.025, true)
            }
            CFRunLoopRemoveSource(loop, source, .defaultMode)
        }
        started = ready.wait(timeout: .now() + 0.25) == .success
    }

    func stop() { stopSignal.signal() }
    func bind(_ menus: OriginalSplitMenus) {
        mutex.withLock {
            for (name, receiver) in [("fullItem", menus.fullItem), ("fullMenu", menus.fullMenu), ("left", menus.left)] {
                if let i = objects.firstIndex(where: { $0.0 == name }), !CFEqual(objects[i].1, receiver) {
                    objects[i] = (name, receiver)
                }
            }
        }
    }
    private func received(_ element: AXUIElement, _ name: String) {
        let when = ProcessInfo.processInfo.systemUptime
        var owner: pid_t = 0
        let ownerStatus = AXUIElementGetPid(element, &owner)
        let original = ownerStatus == .success && owner == pid && OverviewProcess.kernelBirth(pid) == birth
        mutex.withLock {
            guard let pair = objects.first(where: { CFEqual($0.1, element) }) else { return }
            guard events.count < 24 else { truncated = true; return }
            events.append(["receiver": pair.0, "notification": name, "uptime": when,
                           "ownerStatus": ownerStatus.rawValue, "pid": owner, "original": original])
        }
    }
    func state(_ name: String, since start: Double) -> String? {
        mutex.lock()
        defer { mutex.unlock() }
        let last = events.last { row in
            row["original"] as? Bool == true && row["receiver"] as? String == name &&
                (row["uptime"] as? Double ?? 0) >= start &&
                [kAXMenuOpenedNotification,kAXMenuClosedNotification].contains(row["notification"] as? String ?? "")
        }
        return truncated ? nil : last?["notification"] as? String
    }
    var receipt: Object {
        mutex.withLock { ["registrations": registrations, "events": events, "overflow": truncated, "started": started] }
    }
}

@MainActor private final class OriginalSplitMenuTracker {
    private(set) var menus: OriginalSplitMenus
    let watch: SplitMenuWatch
    private let initial: OriginalSplitMenus
    private let windowTitle: String, fullTitle: String, leftTitle: String
    private var lastChainRead = Object()

    let root: AXUIElement
    private var attempts = [Object]()
    private var attemptedLevels = [Int]()
    private var latest = [Object]()
    private var opened = [Object]()
    private var transitionReads = [Object]()
    private var before = [Object]()
    init?(root: AXUIElement, source: AXUIElement, left: AXUIElement, pid: pid_t, birth: UInt64,
          record: @escaping (String, Any) -> Void) {
        guard let menus = OriginalSplitMenus.match(root: root, left: left, pid: pid, record: record) else { return nil }
        guard let windowTitle = OriginalSplitMenus.title(menus.windowItem, name: "retainedWindowTitle", record: record),
              let fullTitle = OriginalSplitMenus.title(menus.fullItem, name: "retainedFullTitle", record: record),
              let leftTitle = OriginalSplitMenus.title(menus.left, name: "retainedLeftTitle", record: record) else { return nil }
        self.windowTitle = windowTitle; self.fullTitle = fullTitle; self.leftTitle = leftTitle
        self.initial = menus; self.menus = menus; self.root = root
        watch = SplitMenuWatch(root: root, source: source, menus: menus, birth: birth)
    }

    /// Initial AX reads can briefly omit a known menu bar or title. Retry only
    /// the complete read, before any menu input, while its original scope holds.
    static func prepare(root: AXUIElement, source: AXUIElement, left: AXUIElement, pid: pid_t, birth: UInt64,
                        scope: () -> Bool, record: (Object) -> Void) async -> OriginalSplitMenuTracker? {
        let began = ProcessInfo.processInfo.systemUptime, deadline = began + 0.4
        for attempt in 1...3 {
            var last: Object = ["initialReadAttempt": attempt, "initialReadBegan": began, "initialReadDeadline": deadline]
            guard !Task.isCancelled, scope() else {
                last["initialReadResult"] = "originalScopeUnavailableBeforeRead"
                record(last)
                return nil
            }
            let tracker = OriginalSplitMenuTracker(root: root, source: source, left: left, pid: pid, birth: birth) { last[$0] = $1 }
            let sameScope = scope()
            let ended = ProcessInfo.processInfo.systemUptime
            last["initialReadEnded"] = ended
            guard !Task.isCancelled, sameScope else {
                tracker?.watch.stop()
                last["initialReadResult"] = "originalScopeUnavailableAfterRead"
                record(last)
                return nil
            }
            let retry = tracker == nil && attempt < 3 && ended + 0.025 < deadline
            last["initialReadResult"] = tracker != nil ? "matched" : (retry ? "retryingRead" : "readBudgetEnded")
            record(last)
            if let tracker { return tracker }
            guard retry else { return nil }
            do { try await Task.sleep(for: .milliseconds(25)) }
            catch {
                last["initialReadResult"] = "cancelledBeforeRetry"
                record(last)
                return nil
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                last["initialReadResult"] = "readBudgetEnded"
                record(last)
                return nil
            }
        }
        return nil
    }

    var receipt: Object { ["actions": attempts, "before": before, "latest": latest, "confirmedOpen": opened,
                           "transitionReads": transitionReads, "lastChainRead": lastChainRead, "observer": watch.receipt] }
    private func originalChain(level: Int) -> Bool {
        var proof: Object = ["level": level]
        defer { lastChainRead = proof }
        func read(_ receiver: AXUIElement, _ key: String, _ detail: String) -> CFTypeRef? {
            var raw: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(receiver, key as CFString, &raw)
            proof[detail + "Read"] = error.rawValue
            return error == .success ? raw : nil
        }
        func same(_ raw: CFTypeRef?, _ receiver: AXUIElement) -> Bool {
            raw.map { CFGetTypeID($0) == AXUIElementGetTypeID() && CFEqual($0, receiver) } == true
        }
        func child(_ parent: AXUIElement, role: String, title: String? = nil, name: String,
                   original: AXUIElement, fixed: Bool = false) -> AXUIElement? {
            guard let children = read(parent, kAXChildrenAttribute, name + "Children") as? [AXUIElement],
                  children.count <= 128 else { return nil }
            let matches = children.filter { element in
                var pid: pid_t = 0
                return AXUIElementGetPid(element, &pid) == .success && pid == initial.pid &&
                    value(element, kAXRoleAttribute) as? String == role &&
                    (title == nil || value(element, kAXTitleAttribute) as? String == title)
            }
            proof[name + "Count"] = matches.count
            proof[name + "IncludesInitial"] = children.contains { CFEqual($0, original) }
            if matches.count != 1 {
                proof[name + "InitialRole"] = read(original, kAXRoleAttribute, name + "InitialRole") as? String ?? "unavailable"
            }
            guard matches.count == 1, let found = matches.first else { return nil }
            let unchanged = CFEqual(found, original)
            proof[name + "Initial"] = unchanged
            guard !fixed || unchanged else { return nil }
            let rawParent = read(found, kAXParentAttribute, name + "Parent")
            let correctParent = same(rawParent, parent)
            proof[name + "ParentMatches"] = correctParent
            if correctParent { return found }
            // A shown AXMenu can also expose its live parent through the owning item's
            // AXShownMenuUIElement. The same menu must remain its unique original child.
            guard role == kAXMenuRole, same(read(parent, kAXShownMenuUIElementAttribute, name + "Shown"), found)
            else { return nil }
            return found
        }
        guard same(read(root, kAXMenuBarAttribute, "bar"), initial.bar),
              let windowItem = child(initial.bar, role: kAXMenuBarItemRole, title: windowTitle, name: "windowItem",
                                     original: initial.windowItem, fixed: true),
              let windowMenu = child(windowItem, role: kAXMenuRole, name: "windowMenu",
                                     original: initial.windowMenu, fixed: true),
              let fullItem = child(windowMenu, role: kAXMenuItemRole, title: fullTitle, name: "fullItem",
                                   original: initial.fullItem)
        else { return false }
        var fullMenu = menus.fullMenu, left = menus.left
        if level >= 1 {
            guard let submenu = child(fullItem, role: kAXMenuRole, name: "fullMenu", original: initial.fullMenu),
                  let leftItem = child(submenu, role: kAXMenuItemRole, title: leftTitle, name: "left",
                                       original: initial.left) else { return false }
            fullMenu = submenu; left = leftItem
        }
        // Replaced descendants can only be accepted under the opened, retained Window menu.
        // Never swap its submenu or action receiver after that submenu has been pressed.
        if !CFEqual(fullItem, menus.fullItem) || !CFEqual(fullMenu, menus.fullMenu) || !CFEqual(left, menus.left) {
            guard let start = attempts.first?["began"] as? Double,
                  watch.state("windowMenu", since: start) == kAXMenuOpenedNotification,
                  !attemptedLevels.contains(1) || (CFEqual(fullItem, menus.fullItem) && CFEqual(fullMenu, menus.fullMenu))
            else { return false }
            menus = .init(pid: initial.pid, bar: initial.bar, windowItem: windowItem, windowMenu: windowMenu,
                          fullItem: fullItem, fullMenu: fullMenu, left: left)
            watch.bind(menus)
        }
        return true
    }
    private func elements(_ level: Int) -> (item: AXUIElement, menu: AXUIElement, child: AXUIElement, name: String) {
        level == 0 ? (menus.windowItem, menus.windowMenu, menus.fullItem, "windowMenu") :
            (menus.fullItem, menus.fullMenu, menus.left, "fullMenu")
    }

    private func observation(_ level: Int, since start: Double) -> (open: Bool, closed: Bool) {
        let e = elements(level)
        func read(_ item: AXUIElement, _ attribute: String) -> (AXError, CFTypeRef?) {
            var raw: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(item, attribute as CFString, &raw)
            return (error, raw)
        }
        let (selectionError, rawSelection) = read(e.item, kAXSelectedAttribute)
        let selected = selectionError == .success && rawSelection.map(CFGetTypeID) == CFBooleanGetTypeID() ? rawSelection as? Bool : nil
        let (childrenError, rawChildren) = read(level == 0 ? menus.bar : menus.windowMenu, kAXSelectedChildrenAttribute)
        let selectedChildren = childrenError == .success ? rawChildren as? [AXUIElement] : nil
        let selectedHere = selectedChildren.map { items in items.count == 1 && CFEqual(items[0], e.item) }
        let otherSelected = selectedChildren?.contains { !CFEqual($0, e.item) } == true
        let itemShown = read(e.item, kAXShownMenuUIElementAttribute)
        let appShown = read(root, kAXShownMenuUIElementAttribute)
        func shown(_ sample: (AXError, CFTypeRef?), _ receiver: AXUIElement) -> Bool {
            sample.0 == .success && sample.1.map { CFGetTypeID($0) == AXUIElementGetTypeID() && CFEqual($0, receiver) } == true
        }
        let shownHere = shown(itemShown, e.menu) || shown(appShown, e.menu)
        let otherMenuShown = [itemShown, appShown].contains { sample in
            guard sample.0 == .success, let raw = sample.1 else { return false }
            return CFGetTypeID(raw) != AXUIElementGetTypeID() ||
                (!CFEqual(raw, e.menu) && !(level == 1 && CFEqual(raw, menus.windowMenu)))
        }
        var hit: AXUIElement?, hitError = AXError.noValue
        if let rect = splitFrame(e.child) {
            hitError = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(rect.midX), Float(rect.midY), &hit)
        }
        let hitKnown = hitError == .success && hit != nil
        let exactHit = hitKnown && hit.map { hasAncestor($0, e.child, owner: menus.pid) } == true
        let lastEvent = watch.state(e.name, since: start)
        let state = SplitMenuPresentation.classify(
            reliable: watch.started && !watch.overflow && !otherSelected && !otherMenuShown,
            selected: selected, selectedByParent: selectedHere,
            shown: shownHere, knownNoMenu: itemShown.0 == .noValue || appShown.0 == .noValue,
            hitKnown: hitKnown, exactHit: exactHit,
            openedEvent: lastEvent == kAXMenuOpenedNotification, closedEvent: lastEvent == kAXMenuClosedNotification)
        let row: Object = ["level": level, "uptime": ProcessInfo.processInfo.systemUptime, "selectionError": selectionError.rawValue,
            "selected": selected as Any? ?? NSNull(), "selectedChildrenError": childrenError.rawValue,
            "selectedByParent": selectedHere as Any? ?? NSNull(), "otherSelected": otherSelected,
            "itemShownError": itemShown.0.rawValue, "appShownError": appShown.0.rawValue, "otherMenuShown": otherMenuShown,
            "shown": shownHere, "hitError": hitError.rawValue, "exactChildHit": exactHit,
            "lastMenuNotification": lastEvent as Any? ?? NSNull(), "presentation": state.rawValue]
        if latest.count == level { latest.append(row) } else if latest.count > level { latest[level] = row }
        return (state == .open, state == .closed)
    }

    func send(_ receiver: AXUIElement, _ action: String, level: Int, scope: () -> Bool) -> AXError? {
        guard AXUIElementSetMessagingTimeout(receiver, 0.45) == .success, scope() else { return nil }
        let start = ProcessInfo.processInfo.systemUptime
        let error = AXUIElementPerformAction(receiver, action as CFString)
        let end = ProcessInfo.processInfo.systemUptime
        attempts.append(["level": level, "action": action, "began": start, "ended": end, "error": error.rawValue])
        return error
    }

    var lastDispatch: Object? { attempts.last }

    private func parentMenuStillOpen(_ level: Int) -> Bool {
        guard level == 1 else { return true }
        guard let start = attempts.first?["began"] as? Double else { return false }
        return observation(0, since: start).open
    }

    func enter(scope: () -> Bool, onOpen: (Int) -> Void) async -> Bool {
        for level in 0...1 {
            guard scope(), originalChain(level: level), !watch.overflow else { return false }
            let e = elements(level)
            guard value(e.item, kAXEnabledAttribute) as? Bool == true, supportedPress(e.item) else { return false }
            let start = ProcessInfo.processInfo.systemUptime
            let first = observation(level, since: start)
            before.append(latest[level])
            guard first.closed else { return false }
            guard let error = send(e.item, kAXPressAction, level: level, scope: {
                originalChain(level: level) && CFEqual(e.item, elements(level).item) && parentMenuStillOpen(level) &&
                    observation(level, since: start).closed && !watch.overflow && scope()
            }) else { return false }
            attemptedLevels.append(level)
            guard error == .success else { return false }
            let until = ProcessInfo.processInfo.systemUptime + 0.65
            var verified = false
            while ProcessInfo.processInfo.systemUptime < until {
                guard !watch.overflow else { return false }
                // AppKit can acknowledge AXPress before the original menu starts tracking.
                // Only observe here. No second AXPress or extra settlement deadline is issued.
                let scopeValid = scope()
                let chainValid = originalChain(level: level)
                let open = chainValid && observation(level, since: start).open
                let observedAt = ProcessInfo.processInfo.systemUptime
                var row: Object = ["level": level, "uptime": observedAt, "scope": scopeValid, "chain": chainValid, "relations": lastChainRead]
                if chainValid { row["menu"] = latest[level] }
                transitionReads.append(row)
                if scopeValid && open && observedAt <= until && !watch.overflow {
                    opened.append(latest[level])
                    onOpen(level)
                    verified = true
                    break
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
            guard verified else { return false }
        }
        return true
    }

    func sendLeft(scope: () -> Bool) -> AXError? {
        let receiver = menus.left
        return send(receiver, kAXPressAction, level: 2) {
            mayChooseLeft(scope: scope) && CFEqual(receiver, menus.left) && scope()
        }
    }

    func mayChooseLeft(scope: () -> Bool) -> Bool {
        guard attemptedLevels == [0, 1], scope(), originalChain(level: 1), !watch.overflow,
              let start = attempts.last?["began"] as? Double, observation(1, since: start).open,
              supportedPress(menus.left), value(menus.left, kAXEnabledAttribute) as? Bool == true else { return false }
        return true
    }

    func cancelOwnedMenus(scope: () -> Bool) async -> String {
        guard !attemptedLevels.isEmpty else { return "noMenuInputIssued" }
        for level in attemptedLevels.reversed() {
            guard scope(), originalChain(level: level), !watch.overflow,
                  let begin = attempts.first(where: { $0["level"] as? Int == level })?["began"] as? Double else { return "unverified" }
            let e = elements(level)
            let sample = observation(level, since: begin)
            if sample.closed {
                guard opened.contains(where: { $0["level"] as? Int == level }) ||
                        watch.state(e.name, since: begin) == kAXMenuClosedNotification else { return "unverified" }
                continue
            }
            guard sample.open, watch.state(e.name, since: begin) == kAXMenuOpenedNotification else { return "unverified" }
            var actions: CFArray?
            guard AXUIElementCopyActionNames(e.menu, &actions) == .success,
                  (actions as? [String])?.contains(kAXCancelAction) == true,
                  send(e.menu, kAXCancelAction, level: level, scope: {
                      observation(level, since: begin).open && watch.state(e.name, since: begin) == kAXMenuOpenedNotification &&
                          originalChain(level: level) && CFEqual(e.menu, elements(level).menu) && !watch.overflow && scope()
                  }) == AXError.success else { return "unverified" }
            let until = ProcessInfo.processInfo.systemUptime + 0.4
            var closed = false
            while ProcessInfo.processInfo.systemUptime < until {
                guard scope() else { return "unverified" }
                if observation(level, since: begin).closed { closed = true; break }
                try? await Task.sleep(for: .milliseconds(25))
            }
            guard closed else { return "unverified" }
        }
        return "originalMenusClosed"
    }
}
