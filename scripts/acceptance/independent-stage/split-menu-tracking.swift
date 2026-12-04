// Compiled in the fixture-owned SplitViewHelper. Receivers and menu text stay in this process.
// Only codes, original-object matches and monotonic times enter the diagnostic receipt.
private struct OriginalSplitMenus {
    let pid: pid_t
    let bar: AXUIElement, windowItem: AXUIElement, windowMenu: AXUIElement
    let fullItem: AXUIElement, fullMenu: AXUIElement, left: AXUIElement

    static func match(root: AXUIElement, left: AXUIElement, pid: pid_t, record: ((String, Any) -> Void)? = nil) -> Self? {
        func exact(_ item: AXUIElement, _ role: String) -> Bool {
            var owner: pid_t = 0
            return AXUIElementGetPid(item, &owner) == .success && owner == pid &&
                value(item, kAXRoleAttribute) as? String == role
        }
        func parent(_ item: AXUIElement, role: String, name: String) -> AXUIElement? {
            var raw: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(item, kAXParentAttribute as CFString, &raw)
            record?(name + "ParentError", status.rawValue)
            guard status == .success, let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
            let parent = raw as! AXUIElement
            let originalRole = exact(parent, role)
            record?(name + "OriginalOwnerAndRole", originalRole)
            guard originalRole, let children = value(parent, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
            record?(name + "Children", children.count)
            guard children.count <= 128 else { return nil }
            let matches = children.filter { CFEqual($0, item) }.count
            record?(name + "OriginalChildCount", matches)
            return matches == 1 ? parent : nil
        }
        guard exact(left, kAXMenuItemRole),
              let fullMenu = parent(left, role: kAXMenuRole, name: "fullMenu"),
              let fullItem = parent(fullMenu, role: kAXMenuItemRole, name: "fullItem"),
              let name = value(fullItem, kAXTitleAttribute) as? String,
              name.localizedCaseInsensitiveContains("full screen") || name.contains("全屏"),
              let windowMenu = parent(fullItem, role: kAXMenuRole, name: "windowMenu"),
              let windowItem = parent(windowMenu, role: kAXMenuBarItemRole, name: "windowItem"),
              let windowTitle = value(windowItem, kAXTitleAttribute) as? String,
              ["Window", "窗口", "視窗"].contains(windowTitle),
              let bar = parent(windowItem, role: kAXMenuBarRole, name: "bar"),
              let raw = value(root, kAXMenuBarAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID(),
              CFEqual(raw, bar) else { return nil }
        return Self(pid: pid, bar: bar, windowItem: windowItem, windowMenu: windowMenu,
                    fullItem: fullItem, fullMenu: fullMenu, left: left)
    }

    func same(_ other: Self) -> Bool {
        zip([bar, windowItem, windowMenu, fullItem, fullMenu, left],
            [other.bar, other.windowItem, other.windowMenu, other.fullItem, other.fullMenu, other.left])
            .allSatisfy { CFEqual($0, $1) }
    }
}

private final class SplitMenuWatch {
    private var observer: AXObserver?
    private let objects: [(String, AXUIElement)]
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
    private func received(_ element: AXUIElement, _ name: String) {
        let when = ProcessInfo.processInfo.systemUptime
        guard let pair = objects.first(where: { CFEqual($0.1, element) }) else { return }
        var owner: pid_t = 0
        let ownerStatus = AXUIElementGetPid(element, &owner)
        let original = ownerStatus == .success && owner == pid && OverviewProcess.kernelBirth(pid) == birth
        mutex.withLock {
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
    let menus: OriginalSplitMenus, watch: SplitMenuWatch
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
        self.menus = menus; self.root = root
        watch = SplitMenuWatch(root: root, source: source, menus: menus, birth: birth)
    }

    var receipt: Object { ["actions": attempts, "before": before, "latest": latest, "confirmedOpen": opened,
                           "transitionReads": transitionReads, "observer": watch.receipt] }
    func originalChain() -> Bool { OriginalSplitMenus.match(root:root,left:menus.left,pid:menus.pid).map(menus.same) == true }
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

    func enter(scope: () -> Bool, onOpen: (Int) -> Void) async -> Bool {
        for level in 0...1 {
            let e = elements(level)
            guard scope(), originalChain(), !watch.overflow, value(e.item, kAXEnabledAttribute) as? Bool == true,
                  supportedPress(e.item) else { return false }
            let start = ProcessInfo.processInfo.systemUptime
            let first = observation(level, since: start)
            before.append(latest[level])
            guard first.closed else { return false }
            guard let error = send(e.item, kAXPressAction, level: level, scope: {
                observation(level, since: start).closed && originalChain() && !watch.overflow && scope()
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
                let chainValid = originalChain()
                let open = chainValid && observation(level, since: start).open
                let observedAt = ProcessInfo.processInfo.systemUptime
                var row: Object = ["level": level, "uptime": observedAt, "scope": scopeValid, "chain": chainValid]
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

    func mayChooseLeft(scope: () -> Bool) -> Bool {
        guard attemptedLevels == [0, 1], scope(), originalChain(), !watch.overflow,
              let start = attempts.last?["began"] as? Double, observation(1, since: start).open,
              supportedPress(menus.left), value(menus.left, kAXEnabledAttribute) as? Bool == true else { return false }
        return true
    }

    func cancelOwnedMenus(scope: () -> Bool) async -> String {
        guard !attemptedLevels.isEmpty else { return "noMenuInputIssued" }
        for level in attemptedLevels.reversed() {
            guard scope(), originalChain(), !watch.overflow,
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
                          originalChain() && !watch.overflow && scope()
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
