#if DEBUG && canImport(SaytileKit) && canImport(RiftletCore)
import AppKit
import Foundation
import NearpaneCore
import NearpaneUI

/// A short settings-only pass through the retained production window. No player,
/// screenshot, window-control, permission-request or update action is performed.
@MainActor
enum SettingsExperienceAcceptance {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func run(session: NativeAcceptanceSession, host: HostSession,
                    modules: EmbeddedModules, navigation: SettingsNavigation,
                    window: NSWindow, openMainWindow: () -> NSWindow?) async throws {
        let output = session.directory.appendingPathComponent("settings-experience", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let originalNumber = window.windowNumber
        let configFile = session.support.appendingPathComponent("Nearpane/host-configuration.json")
        var checks: [[String: Any]] = []
        var pictures: [[String: Any]] = []

        func check(_ name: String, _ passed: Bool, _ detail: String) {
            checks.append(["check": name, "passed": passed, "detail": detail])
        }
        func singleWindow() -> Bool {
            let windows = NSApp.windows.filter { $0.identifier?.rawValue == "nearpane-main-window" }
            return windows.count == 1 && windows.first === window && window.windowNumber == originalNumber
        }
        func picture(_ name: String, size: NSSize = .init(width: 920, height: 660),
                     appearance: NSAppearance.Name = .aqua) async throws {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(size)
            window.center()
            var image = try await UnifiedWorkbenchAcceptance.capture(window, name: name, to: output)
            image["page"] = navigation.selectedPageIdentifier
            image["module"] = navigation.moduleID ?? ""
            pictures.append(image)
            let accessibility = UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window)
            try JSONSerialization.data(withJSONObject: accessibility, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent(name + "-accessibility.json"), options: .atomic)
        }
        func input(_ id: String, _ name: String, expected: () -> Bool, fallback: (() -> Void)? = nil) async throws {
            let identity = controlIdentity(id)
            let sent = try await UnifiedWorkbenchAcceptance.press(id, in: window, diagnostics: output,
                named: identity?.titles ?? [], roles: identity?.roles ?? [])
            let passed = sent && expected()
            checks.append(["check": name, "passed": passed, "identifier": id,
                "actionDispatched": sent, "evidenceKind": "native-accessibility",
                "detail": "Native control action and resulting product state; a visual fallback cannot pass this check."])
            if !passed, let fallback {
                fallback()
                try await Task.sleep(for: .milliseconds(180))
            }
        }
        func visible(_ id: String, _ name: String) {
            let present: Bool
            if let identity = controlIdentity(id) {
                present = UnifiedWorkbenchAcceptance.containsAccessibilityControl(id, named: identity.titles,
                    roles: identity.roles, in: window)
            } else {
                present = UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier(id, in: window)
            }
            check(name, present,
                  "The native page exposes its actual content control: " + id)
        }
        func receipt(_ status: String, error: String? = nil) {
            var value: [String: Any] = ["schema": 1, "status": status,
                "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String ?? "unknown",
                "platform": ProcessInfo.processInfo.operatingSystemVersionString,
                "scope": "Production native settings window, Stable catalog, disposable data, native AX actions and durable preferences",
                "excluded": "Release signing, installation, system permission grants, real players, screenshots and window avoidance",
                "publicReleaseHost": host.isPublicRelease,
                "checks": checks, "screenshots": pictures]
            if let error { value["error"] = error }
            if let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) {
                try? bytes.write(to: output.appendingPathComponent("native-settings-receipt.json"), options: .atomic)
            }
        }

        do {
            check("stable-catalog", host.isPublicRelease && Set(host.registry.manifests.map(\.id)).isSubset(of: PublicReleasePreset.hostModuleIDs),
                  "This fixture uses the Stable product catalog and does not qualify or display Beta modules.")
            check("single-window-initial", window.isVisible && singleWindow(), "The production retained main window is visible.")
            navigation.showGeneral()
            try await picture("01-general-light")
            visible("settings-login-item", "general-content-loaded")
            let originalMenu = host.configuration.showsMenuBarIcon
            try await input("settings-menu-bar-icon", "menu-icon-preference", expected: {
                host.configuration.showsMenuBarIcon != originalMenu
            })
            let savedGeneral = try FileConfigurationStore(url: configFile).load()
            check("menu-icon-saved", savedGeneral.showsMenuBarIcon == host.configuration.showsMenuBarIcon && savedGeneral.showsMenuBarIcon != originalMenu,
                  "The actual switch result was read back from the isolated on-disk configuration.")
            try await picture("02-general-compact-dark", size: .init(width: 740, height: 520), appearance: .darkAqua)

            try await input("settings-nav-dimensions", "appearance-navigation", expected: {
                navigation.selectedPageIdentifier == "dimensions"
            }, fallback: navigation.showAppearance)
            try await picture("03-appearance-light")
            visible("nearpane-accent", "appearance-content-loaded")
            try await picture("04-appearance-compact-dark", size: .init(width: 740, height: 520), appearance: .darkAqua)

            try await input("settings-nav-displays", "position-navigation", expected: {
                navigation.selectedPageIdentifier == "displays"
            }, fallback: navigation.showDisplays)
            try await picture("05-position-light")
            visible("sidebar-position", "position-content-loaded")
            visible("sidebar-width", "width-control-loaded")
            if let screen = SystemScreens.geometry().first(where: { $0.id == host.configuration.preferredDisplayID }) ?? SystemScreens.geometry().first {
                let widthBefore = WorkbenchVisualPolicy.width(in: screen.visibleFrame.width,
                    settings: host.configuration.displays[screen.id] ?? DisplaySettings())
                let widthAction = incrementSidebarWidth(in: window)
                try await Task.sleep(for: .milliseconds(180))
                let widthAfter = WorkbenchVisualPolicy.width(in: screen.visibleFrame.width,
                    settings: host.configuration.displays[screen.id] ?? DisplaySettings())
                let widthSaved = try FileConfigurationStore(url: configFile).load()
                let savedWidth = WorkbenchVisualPolicy.width(in: screen.visibleFrame.width,
                    settings: widthSaved.displays[screen.id] ?? DisplaySettings())
                checks.append(["check": "native-width-increment-and-save",
                    "passed": widthAction && widthAfter > widthBefore && savedWidth == widthAfter,
                    "identifier": "sidebar-width", "actionDispatched": widthAction,
                    "evidenceKind": "NSSlider.accessibilityPerformIncrement",
                    "widthBefore": widthBefore, "widthAfter": widthAfter, "widthSaved": savedWidth,
                    "detail": "The actual visible slider increments its bound value; effective Host width and disk configuration must both change. No model setter is called by this test."])
                let before = (host.configuration.displays[screen.id] ?? DisplaySettings()).fullscreenTools.enabled
                try await input("np.fullscreen.enabled", "fullscreen-preference", expected: {
                    (host.configuration.displays[screen.id] ?? DisplaySettings()).fullscreenTools.enabled != before
                })
                let saved = try FileConfigurationStore(url: configFile).load()
                check("fullscreen-preference-saved", saved.displays[screen.id]?.fullscreenTools.enabled == !before,
                      "The display-local preference persists; no real fullscreen or avoidance claim is made.")
            } else { check("display-available", false, "No native display was available for the position page.") }
            try await picture("06-position-compact-dark", size: .init(width: 740, height: 520), appearance: .darkAqua)

            navigation.showPermissions()
            try await picture("07-permissions-light")
            visible("settings-permission-accessibility", "permission-status-loaded")
            navigation.showApplicationServices()
            try await picture("09-about-update-light")
            visible("np.update.status", "update-content-loaded")

            navigation.showScreenshotArchive()
            try await picture("10-screenshot-library")
            let archiveRows = UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window)
            let sample = archiveRows.first { ($0["identifier"] as? String)?.hasPrefix("archive-capture-") == true }
            let sampleID = sample?["identifier"] as? String
            let sampleTitle = (sample?["label"] as? String)?.components(separatedBy: "，").first
            if let sampleID {
                try await input(sampleID, "select-screenshot-before-settings", expected: {
                    UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("screenshot-library-copy", in: window)
                })
                try await picture("10-selected-screenshot")
            } else {
                check("screenshot-fixture-visible", false, "The generated archive fixture did not expose a selectable screenshot.")
            }
            try await input("archive-tray-settings", "archive-to-settings", expected: {
                navigation.selectedPageIdentifier == "tray" && navigation.selectedSectionIdentifier == "settings"
            }, fallback: { navigation.showModule(BuiltinCatalog.screenshots) })
            try await picture("11-screenshot-settings-light")
            visible("settings-tray-mode", "screenshot-mode-loaded")
            visible("settings-tray-duration", "screenshot-duration-loaded")
            check("screenshot-back-origin", navigation.canGoBack, "The archive origin is retained while editing screenshot settings.")
            try await input("main-go-back", "settings-return-to-archive", expected: {
                navigation.selectedPageIdentifier == "screenshotArchive"
            }, fallback: navigation.showScreenshotArchive)
            try await picture("11-returned-screenshot")
            visible("screenshot-library-copy", "archive-selection-survives-settings")
            let returnedRows = UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window)
            check("same-screenshot-after-return", sampleTitle?.hasPrefix("截图 ") == true
                  && returnedRows.contains { row in
                      row["role"] as? String == "AXStaticText"
                          && ["label", "title", "value"].contains { (row[$0] as? String) == sampleTitle }
                  },
                  "The selected screenshot's visible sequence label survives archive session teardown and recreation.")

            navigation.showModule(BuiltinCatalog.files)
            try await picture("12-file-settings-light")
            visible("settings-file-duration", "file-duration-loaded")
            check("file-settings-independent", navigation.moduleID == BuiltinCatalog.files,
                  "File settings have their own destination, independent of screenshots.")
            navigation.showModule(BuiltinCatalog.lyrics)
            try await picture("13-music-settings-light")
            visible("nearpane-lyrics-translation", "music-settings-present-while-stopped")
            try await picture("14-music-settings-compact-dark", size: .init(width: 740, height: 520), appearance: .darkAqua)
            navigation.showModule(BuiltinCatalog.memo)
            try await picture("15-notebook-library")
            check("notebook-opens-its-content", navigation.selectedPageIdentifier == "memoArchive",
                  "A module without dedicated preferences opens its existing content instead of an empty settings page.")
            navigation.showModule(BuiltinCatalog.tasks)
            try await picture("16-task-library")
            check("tasks-open-their-content", navigation.selectedPageIdentifier == "tasksArchive",
                  "Tasks retain a separate content destination.")

            navigation.showModule(BuiltinCatalog.files)
            let page = navigation.selectedPageIdentifier
            let module = navigation.moduleID
            for _ in 0..<3 {
                check("repeat-open-reuses-window", openMainWindow() === window && singleWindow(),
                      "Repeated entry focuses the same management NSWindow.")
            }
            window.performClose(nil)
            check("close-hides-window", !window.isVisible, "Native close completed.")
            let reopened = openMainWindow()
            check("reopen-retains-context", reopened === window && window.isVisible && singleWindow()
                  && navigation.selectedPageIdentifier == page && navigation.moduleID == module,
                  "Closing and reopening preserves the selected file settings page and the same window controller.")
            try await picture("17-reopened-file-settings")
            let noDeveloperNavigation = !UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("settings-nav-diagnostics", in: window)
                && !UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("main-module-nav-" + BuiltinCatalog.desktop, in: window)
                && !UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("main-module-nav-" + BuiltinCatalog.voice, in: window)
            check("consumer-navigation", noDeveloperNavigation, "Stable settings have no diagnostics, Spaces or voice destination.")
            let passed = checks.allSatisfy { $0["passed"] as? Bool == true }
            receipt(passed ? "PASS" : "FAIL")
            if !passed { throw Failure("One or more native settings checks failed; original diagnostics and images were preserved.") }
        } catch {
            receipt("FAIL", error: error.localizedDescription)
            throw error
        }
    }

    /// These names are the production controls' visible titles or explicit AX
    /// labels. Each lookup runs on its selected settings page and requires a
    /// unique control of the declared role when Form omits the SwiftUI ID.
    private static func controlIdentity(_ identifier: String) -> (titles: [String], roles: Set<String>)? {
        let toggle: Set<String> = ["AXButton", "AXCheckBox", "AXSwitch"]
        switch identifier {
        case "settings-login-item": return (["登录时打开 Nearpane"], toggle)
        case "settings-menu-bar-icon": return (["显示 Nearpane 图标"], toggle)
        case "nearpane-accent": return (["强调色"], ["AXPopUpButton"])
        case "sidebar-position": return (["停靠位置"], ["AXRadioGroup"])
        case "sidebar-width": return (["侧栏宽度", "宽度"], ["AXSlider"])
        case "np.fullscreen.enabled": return (["显示小竖栏"], toggle)
        case "settings-tray-mode": return (["默认截图方式"], ["AXPopUpButton"])
        case "settings-tray-duration", "settings-file-duration": return (["自动收起"], ["AXPopUpButton"])
        case "nearpane-lyrics-translation": return (["显示翻译"], toggle)
        default: return nil
        }
    }

    /// Match the existing semantic slider to its visible AppKit control. The
    /// public accessibility action follows the normal control target/binding.
    private static func incrementSidebarWidth(in window: NSWindow) -> Bool {
        guard let content = window.contentView,
              let identity = controlIdentity("sidebar-width"),
              let frame = UnifiedWorkbenchAcceptance.nativeControlFrame("sidebar-width", in: window,
                  named: identity.titles, roles: identity.roles),
              window.frame.contains(frame) else { return false }
        var pending = [content]
        while let view = pending.popLast() {
            pending.append(contentsOf: view.subviews)
            guard let slider = view as? NSSlider, slider.window === window,
                  slider.isEnabled, !slider.isHiddenOrHasHiddenAncestor else { continue }
            let visible = slider.visibleRect.intersection(slider.bounds)
            guard visible.width > 1, visible.height > 1 else { continue }
            let nativeFrame = window.convertToScreen(slider.convert(visible, to: nil))
            guard frame.intersects(nativeFrame) else { continue }
            return slider.accessibilityPerformIncrement()
        }
        return false
    }
}
#endif
