import AppKit
import ApplicationServices
import CReadOnlySpaces
import NearpaneCore
import NearpaneOrdinaryWindowRuntime

/// Give AppKit its documents before it enumerates the Split View chooser.
/// Retain the original source (and menu, when present) until it has returned
/// home so an ordinary focus refresh cannot hide the chooser's companions.
@MainActor struct NativeSplitMenuHandoff {
    let key: DesktopWindowKey
    let source: AXUIElement
    struct Selection {
        let windowItem: AXUIElement
        let fullItem: AXUIElement
        let submenu: AXUIElement
    }
    let selection: Selection?

    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementSetMessagingTimeout(element, 0.06) == .success,
              AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func hasRole(_ item: AXUIElement, _ role: String, pid: pid_t) -> Bool {
        var owner: pid_t = 0
        return AXUIElementGetPid(item, &owner) == .success && owner == pid &&
            value(item, kAXRoleAttribute) as? String == role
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

    /// The Window menu opens before the user reaches its Full Screen submenu.
    /// Validate the original native command chain then, while there is still
    /// time to return companions before AppKit builds its chooser. The submenu
    /// notice remains a fallback for applications that materialize it lazily.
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
        return Selection(windowItem: window, fullItem: full, submenu: current)
    }

    func stillFocusedInMenu() -> Bool {
        guard let selection,
              let focus = try? FrontFocus(), focus.pid == key.pid, let current = focus.element, CFEqual(current, source),
              Self.value(selection.windowItem, kAXSelectedAttribute) as? Bool == true,
              let menus = Self.value(selection.fullItem, kAXChildrenAttribute) as? [AXUIElement], menus.count == 1,
              let live = menus.first else { return false }
        return CFEqual(live, selection.submenu)
    }

    /// The retained original's resize notice also covers a real full-screen
    /// transition initiated by the green button or a keyboard command. This
    /// only yields our existing ownership; it never invokes a native command.
    static func fullScreenTransition(_ key: DesktopWindowKey, source: AXUIElement) -> Self? {
        // Ordinary resizing pays for just this bounded attribute read.
        guard value(source, "AXFullScreen") as? Bool == true,
              hasRole(source, kAXWindowRole, pid: key.pid),
              (try? OrdinaryProcessImage.read(key.pid))?.launch == key.birth,
              NPReadAXWindowNumber(source) == key.number,
              value(source, kAXMinimizedAttribute) as? Bool == false else { return nil }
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
              Self.value(source, "AXFullScreen") as? Bool == false,
              Self.value(source, kAXMinimizedAttribute) as? Bool == false,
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

    func permitsResume(home: UInt64, scope: StageGroupScope) -> Bool {
        // A reused PID cannot retain this menu. An unreadable owner alone is
        // insufficient to discard the hold on automatic scheduling.
        if kill(key.pid, 0) == -1 && errno == ESRCH { return true }
        if let image = try? OrdinaryProcessImage.read(key.pid), image.launch != key.birth { return true }
        if let selection {
            guard Self.value(selection.windowItem, kAXSelectedAttribute) as? Bool == false else { return false }
        }
        // A document can also close normally while all companions are returned.
        guard let windows = Self.value(AXUIElementCreateApplication(key.pid), kAXWindowsAttribute) as? [AXUIElement] else { return false }
        if !windows.contains(where: { CFEqual($0, source) }),
           let forward = NPReadWindowSpacesIncludingHidden(key.number) as? [UInt64], forward.isEmpty { return true }
        return ordinary(home: home, scope: scope)
    }
}
