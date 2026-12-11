import AppKit
import ApplicationServices
import CReadOnlySpaces
import NearpaneCore
import NearpaneOrdinaryWindowRuntime

/// A menu closing can precede AppKit's first full-screen state change. Reuse
/// successive directory observations for cancellation settlement; repeated
/// checks of one snapshot cannot turn that gap into a confirmed ordinary home.
struct NativeSplitResumeStability {
    enum Source: Equatable, Sendable { case unavailable, ordinary, minimized, closed, exited }
    private var ordinaryObservation: UInt64?
    private var confirmed = false

    mutating func permits(_ source: Source, observation: UInt64) -> Bool {
        guard source == .ordinary else {
            ordinaryObservation = nil; confirmed = false
            return source == .minimized || source == .closed || source == .exited
        }
        guard let earlier = ordinaryObservation, observation >= earlier else {
            ordinaryObservation = observation; confirmed = false
            return false
        }
        if observation > earlier { confirmed = true }
        return confirmed
    }
}

/// Give AppKit its documents before it enumerates the Split View chooser.
/// Retain the original source (and menu, when present) until it has returned
/// home so an ordinary focus refresh cannot hide the chooser's companions.
@MainActor struct NativeSplitMenuHandoff {
    let key: DesktopWindowKey
    let source: AXUIElement
    struct Selection {
        let windowItem: AXUIElement
        let windowMenu: AXUIElement
        let fullItem: AXUIElement
        let submenu: AXUIElement

        enum Action: Equatable { case prepare, handoff, discard }
        func action(for element: AXUIElement, notification: String) -> Action? {
            switch notification {
            case kAXMenuOpenedNotification:
                if CFEqual(element, windowMenu) { return .prepare }
                if CFEqual(element, submenu) { return .handoff }
            case kAXMenuItemSelectedNotification:
                if CFEqual(element, fullItem) { return .handoff }
            case kAXMenuClosedNotification:
                if CFEqual(element, windowMenu) { return .discard }
            default: break
            }
            return nil
        }

        func matches(_ other: Self) -> Bool {
            CFEqual(windowItem, other.windowItem) && CFEqual(windowMenu, other.windowMenu) &&
                CFEqual(fullItem, other.fullItem) && CFEqual(submenu, other.submenu)
        }
    }
    let selection: Selection?
    private final class ResumeState { var stability = NativeSplitResumeStability() }
    private let resume = ResumeState()

    init(key: DesktopWindowKey, source: AXUIElement, selection: Selection?) {
        self.key = key; self.source = source; self.selection = selection
    }

    private static func value(_ element: AXUIElement, _ name: String, preservingTimeout: Bool = false) -> CFTypeRef? {
        var result: CFTypeRef?
        guard preservingTimeout || AXUIElementSetMessagingTimeout(element, 0.06) == .success,
              AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func hasRole(_ item: AXUIElement, _ role: String, pid: pid_t, preservingTimeout: Bool = false) -> Bool {
        var owner: pid_t = 0
        return AXUIElementGetPid(item, &owner) == .success && owner == pid &&
            value(item, kAXRoleAttribute, preservingTimeout: preservingTimeout) as? String == role
    }

    private static func title(_ title: String?, matches keys: [String]) -> Bool {
        guard let title else { return false }
        let appKit = Bundle(for: NSApplication.self)
        return keys.contains { key in
            key == title || appKit.localizedString(forKey: key, value: key, table: "MenuCommands") == title
        }
    }

    static func hasNativeTileChoices(_ options: [String?]) -> Bool {
        guard options.count == 2 else { return false }
        let pairs = [("Left of Screen", "Right of Screen"), ("Tile Window to Left of Screen", "Tile Window to Right of Screen"),
                     ("Left", "Right")]
        return pairs.contains { left, right in
            options.filter { title($0, matches: [left]) }.count == 1 && options.filter { title($0, matches: [right]) }.count == 1
        }
    }

    /// Opening Window only prepares the original command chain. Ownership is
    /// yielded only when its Full Screen item is actually selected or that
    /// submenu opens, including applications that materialize it lazily.
    static func opened(_ menu: AXUIElement, pid: pid_t) -> Selection? {
        guard hasRole(menu, kAXMenuRole, pid: pid) else { return nil }
        func enabledAction(_ option: AXUIElement) -> Bool {
            var actions: CFArray?
            return hasRole(option, kAXMenuItemRole, pid: pid) &&
                value(option, kAXEnabledAttribute) as? Bool == true &&
                AXUIElementCopyActionNames(option, &actions) == .success &&
                (actions as? [String])?.contains(kAXPressAction) == true
        }
        guard let bar = element(value(AXUIElementCreateApplication(pid), kAXMenuBarAttribute)),
              hasRole(bar, kAXMenuBarRole, pid: pid) else { return nil }
        func selected(_ parent: AXUIElement, role: String, titles: [String]) -> AXUIElement? {
            guard let selected = value(parent, kAXSelectedChildrenAttribute) as? [AXUIElement], selected.count == 1,
                  let item = selected.first, hasRole(item, role, pid: pid),
                  title(value(item, kAXTitleAttribute) as? String, matches: titles),
                  let children = value(parent, kAXChildrenAttribute) as? [AXUIElement],
                  children.filter({ CFEqual($0, item) }).count == 1 else { return nil }
            return item
        }
        func onlyMenu(_ item: AXUIElement) -> AXUIElement? {
            guard let children = value(item, kAXChildrenAttribute) as? [AXUIElement],
                  children.count == 1, let only = children.first, hasRole(only, kAXMenuRole, pid: pid) else { return nil }
            return only
        }
        guard let window = selected(bar, role: kAXMenuBarItemRole, titles: ["Window", "窗口", "視窗"]),
              let windowMenu = onlyMenu(window),
              let entries = value(windowMenu, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        let fullscreen = entries.filter {
            title(value($0, kAXTitleAttribute) as? String, matches: ["Full Screen", "Full Screen Tile"]) &&
                hasRole($0, kAXMenuItemRole, pid: pid)
        }
        guard fullscreen.count == 1, let full = fullscreen.first, let current = onlyMenu(full),
              CFEqual(menu, windowMenu) || CFEqual(menu, current),
              let options = value(current, kAXChildrenAttribute) as? [AXUIElement], options.count == 2,
              options.allSatisfy(enabledAction),
              hasNativeTileChoices(options.map { value($0, kAXTitleAttribute) as? String }) else { return nil }
        return Selection(windowItem: window, windowMenu: windowMenu, fullItem: full, submenu: current)
    }

    static func selected(_ item: AXUIElement, pid: pid_t, prepared: Selection) -> Selection? {
        guard prepared.action(for: item, notification: kAXMenuItemSelectedNotification) == .handoff,
              let current = opened(prepared.windowMenu, pid: pid), current.matches(prepared),
              let selected = value(current.windowMenu, kAXSelectedChildrenAttribute) as? [AXUIElement],
              selected.count == 1, selected.first.map({ CFEqual($0, current.fullItem) }) == true else { return nil }
        return current
    }

    func stillFocusedInMenu() -> Bool {
        guard let selection,
              let focus = try? FrontFocus(), focus.pid == key.pid, let current = focus.element, CFEqual(current, source),
              Self.value(selection.windowItem, kAXSelectedAttribute) as? Bool == true,
              let selected = Self.value(selection.windowMenu, kAXSelectedChildrenAttribute) as? [AXUIElement],
              selected.count == 1, selected.first.map({ CFEqual($0, selection.fullItem) }) == true,
              let menus = Self.value(selection.fullItem, kAXChildrenAttribute) as? [AXUIElement], menus.count == 1,
              let live = menus.first else { return false }
        return CFEqual(live, selection.submenu)
    }

    /// The retained original's resize notice also covers a real full-screen
    /// transition initiated by the green button or a keyboard command. This
    /// only yields our existing ownership; it never invokes a native command.
    static func fullScreenTransition(_ key: DesktopWindowKey, source: AXUIElement) -> Self? {
        // The original Host binding already fixed this receiver's timeout.
        guard value(source, "AXFullScreen", preservingTimeout: true) as? Bool == true,
              hasRole(source, kAXWindowRole, pid: key.pid, preservingTimeout: true),
              (try? OrdinaryProcessImage.read(key.pid))?.launch == key.birth,
              NPReadAXWindowNumber(source) == key.number,
              value(source, kAXMinimizedAttribute, preservingTimeout: true) as? Bool == false else { return nil }
        return .init(key: key, source: source, selection: nil)
    }

    func originalHome(in scope: StageGroupScope) -> UInt64? {
        guard let spaces = NPReadWindowSpacesIncludingHidden(key.number) as? [UInt64],
              spaces.count == 1, let home = spaces.first, ordinary(home: home, scope: scope) else { return nil }
        return home
    }

    private func ordinary(home: UInt64, scope: StageGroupScope) -> Bool {
        guard (try? OrdinaryProcessImage.read(key.pid))?.launch == key.birth,
              NPReadAXWindowNumber(source) == key.number,
              Self.value(source, "AXFullScreen", preservingTimeout: true) as? Bool == false,
              Self.value(source, kAXMinimizedAttribute, preservingTimeout: true) as? Bool == false,
              let rows = NPReadInventory() as? [[String: Any]] else { return false }
        guard Self.currentOrdinaryHome(rows, home: home, scope: scope),
              NPReadWindowSpacesIncludingHidden(key.number) as? [UInt64] == [home],
              (NPReadCatalogSpaceWindowNumbers(home) as? [UInt32])?.filter({ $0 == key.number }).count == 1
        else { return false }
        return true
    }

    static func currentOrdinaryHome(_ rows: [[String: Any]], home: UInt64, scope: StageGroupScope) -> Bool {
        let displays = rows.filter { ($0["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)) == scope.display }
        guard home > 0, displays.count == 1, let display = displays.first,
              let current = display["Current Space"] as? [String: Any], current["id64"] as? UInt64 == home,
              current["type"] as? Int == 0, let spaces = display["Spaces"] as? [[String: Any]] else { return false }
        let original = spaces.filter { $0["id64"] as? UInt64 == home }
        return original.count == 1 && original.first?["type"] as? Int == 0 &&
            (original.first?["uuid"] as? String).flatMap(UUID.init(uuidString:)) == scope.nativeSpace
    }

    private func resumeSource(home: UInt64, scope: StageGroupScope) -> NativeSplitResumeStability.Source {
        // A reused PID cannot retain this menu. An unreadable owner alone is
        // insufficient to discard the hold on automatic scheduling.
        if kill(key.pid, 0) == -1 && errno == ESRCH { return .exited }
        guard let image = try? OrdinaryProcessImage.read(key.pid) else { return .unavailable }
        if image.launch != key.birth { return .exited }
        let application = AXUIElementCreateApplication(key.pid)
        if selection != nil {
            // Read the current application menu bar, not a possibly retired
            // AXSelected attribute on an old item after AppKit rebuilt menus.
            guard let bar = Self.element(Self.value(application, kAXMenuBarAttribute)),
                  Self.hasRole(bar, kAXMenuBarRole, pid: key.pid),
                  let selected = Self.value(bar, kAXSelectedChildrenAttribute) as? [AXUIElement], selected.isEmpty
            else { return .unavailable }
        }
        // A document can also close normally while all companions are returned.
        guard let windows = Self.value(application, kAXWindowsAttribute) as? [AXUIElement] else { return .unavailable }
        if !windows.contains(where: { CFEqual($0, source) }) {
            guard NPReadWindowNumberPresence(key.number) == 0,
                  (try? OrdinaryProcessImage.read(key.pid)) == image else { return .unavailable }
            return .closed
        }
        guard Self.hasRole(source, kAXWindowRole, pid: key.pid, preservingTimeout: true), NPReadAXWindowNumber(source) == key.number,
              Self.value(source, "AXFullScreen", preservingTimeout: true) as? Bool == false,
              let minimized = Self.value(source, kAXMinimizedAttribute, preservingTimeout: true) as? Bool,
              let rows = NPReadInventory() as? [[String: Any]], Self.currentOrdinaryHome(rows, home: home, scope: scope)
        else { return .unavailable }
        // Positive native minimization ends this split intent. The ordinary
        // resume path independently chooses the actual remaining focused group;
        // it does not restore or focus this minimized source.
        if minimized { return .minimized }
        guard NPReadWindowSpacesIncludingHidden(key.number) as? [UInt64] == [home],
              (NPReadCatalogSpaceWindowNumbers(home) as? [UInt32])?.filter({ $0 == key.number }).count == 1
        else { return .unavailable }
        return .ordinary
    }

    func permitsResume(home: UInt64, scope: StageGroupScope, observation: UInt64) -> Bool {
        resume.stability.permits(resumeSource(home: home, scope: scope), observation: observation)
    }
}
