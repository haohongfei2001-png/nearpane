#if DEBUG && canImport(SaytileKit) && canImport(RiftletCore)
import AppKit
import CryptoKit
import Foundation
import NearpaneCore
import NearpaneTray
import NearpaneUI

/// Runs the shipping SwiftUI/AppKit views inside the existing executable-bound,
/// disposable native acceptance profile. Playback fixtures are identified as such;
/// neither an engine model nor a rendered image qualifies real player/Spaces I/O.
@MainActor
enum UnifiedWorkbenchAcceptance {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func run(session: NativeAcceptanceSession, host: HostSession,
                    modules: EmbeddedModules, navigation: SettingsNavigation,
                    window: NSWindow, primarySurface: EdgeWindowController,
                    menu: NSMenu? = nil, openMainWindow: () -> NSWindow?) async throws {
        let output = session.directory.appendingPathComponent("workbench", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        var checks: [[String: Any]] = []
        var pictures: [[String: Any]] = []
        var mainWindowGeometry: [[String: Any]] = []
        let priorTrayEvent = modules.tray.acceptanceEvent
        var cameraPresses = 0
        modules.tray.acceptanceEvent = { event in
            if event == "trayButton" { cameraPresses += 1 }
            priorTrayEvent?(event)
        }
        defer { modules.tray.acceptanceEvent = priorTrayEvent }
        let originalPreferences = host.registry.preferences
        let originalCounts = try CandidateProfile.inspectStores(in: session.support, counts: true)
        let originalNumber = window.windowNumber
        var sidebar: EdgeWindowController?
        var syntheticDesktopSession: UUID?
        defer {
            // Never strand the real selection overlay after a failed check.
            modules.tray.endBoardCapture()
            if let syntheticDesktopSession, host.bus.desktop?.sessionID == syntheticDesktopSession {
                host.bus.resetDesktopSession()
            }
        }

        func check(_ name: String, _ success: Bool, detail: String, required: Bool = false) throws {
            checks.append(["check": name, "passed": success, "detail": detail])
            guard success || !required else { throw Failure(name + ": " + detail) }
        }
        func menuItem(_ id: String) -> NSMenuItem? {
            guard let menu else { return nil }
            menu.delegate?.menuNeedsUpdate?(menu)
            return menu.items.first { $0.representedObject as? String == id }
        }
        func pressMenuEntry(_ id: String) throws {
            guard let item = menuItem(id), let action = item.action,
                  NSApp.sendAction(action, to: item.target, from: item)
            else { throw Failure("The native menu entry was not actionable: " + id) }
        }
        func activateCamera(in panel: NSWindow, name: String) async throws {
            // An already displayed tray still needs an actual camera press.
            if visibleDomainIDs(in: panel) == [BuiltinCatalog.screenshots] {
                try await ExperienceV24Acceptance.click(cameraID, in: panel)
            } else {
                try await selectDomain(BuiltinCatalog.screenshots, in: panel)
            }
            let active = try await cameraControls(.window, in: panel, modules: modules,
                                                  diagnostics: output, name: name)
            try check(name, active,
                      detail: "One camera click must start the fresh profile's default window selection, expose the image tray and replace the selector with three 56 × 56 mode targets. Screen capture preflight: \(CGPreflightScreenCaptureAccess()).",
                      required: true)
        }

        func cancelCamera(in panel: NSWindow, name: String) async throws {
            try await ExperienceV24Acceptance.click("tray-capture-cancel", in: panel)
            let idle = try await cameraControls(nil, in: panel, modules: modules, diagnostics: output, name: name)
            try check(name, idle,
                      detail: "The active slot ends the real session and restores one camera button while leaving the same screenshot workspace open.",
                      required: true)
        }

        func writeReceipt(_ status: String, error: String? = nil) {
            var receipt: [String: Any] = [
                "schema": 2, "status": status,
                "fixtureSession": session.directory.lastPathComponent,
                "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String ?? "unknown",
                "platform": ProcessInfo.processInfo.operatingSystemVersionString,
                "applicationEventLoopRunning": NSApp.isRunning,
                "applicationActive": NSApp.isActive,
                "activationPolicy": NSApp.activationPolicy().rawValue,
                "cameraPresses": cameraPresses,
                "assistiveAccessibilityEnvironmentEnabled": NativeVerificationAccessibility.isEnabled,
                "accessibilityScope": "Public SwiftUI accessibilityEnabled environment on DEBUG CI alpha fixture views; normal product defaults, system permissions and player lease unchanged",
                "accessibilityDispatch": "Public native AX press via NSAccessibilityProtocol or an exact BOOL selector bridge; semantic identifier, role, native enabled state, dispatch return and product-state result are required",
                "evidenceScope": "Packaged Nearpane native UI; isolated generated content; native accessibility actions, physical domain-button clicks and NSTextInputClient editing",
                "playbackScope": "Synthetic snapshots only; does not certify a real music player's controls or metadata",
                "spacesScope": "No real window dispatch was performed; PR 16 remains separately qualified",
                "nativeMenuDispatchAttempted": menu != nil,
                "interactionPolicy": "Failed native input stays FAIL; labelled programmatic routing may continue independent visual inspection",
                "checks": checks, "screenshots": pictures,
                "mainWindowGeometry": mainWindowGeometry,
                "mainWindowGeometryScope": "Real NSWindow resize then independent move, production delegate readback and physical navigation; external AX setters and title-bar dragging are not exercised"
            ]
            if let error { receipt["error"] = error }
            if let data = try? JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: output.appendingPathComponent("native-workbench-receipt.json"), options: .atomic)
            }
        }
        func singleMainWindow() -> Bool {
            let windows = NSApp.windows.filter { $0.identifier?.rawValue == "nearpane-main-window" }
            // Desktop edge panels are borderless. A titled NSPanel is still a
            // management window and must not escape the single-window invariant.
            let management = NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.titled) }
            return windows.count == 1 && windows.first === window && management.count == 1 && management.first === window
        }
        func enabled(_ id: String) -> Bool { host.registry.preferences.contains { $0.id == id && $0.enabled } }
        func enableOnly(_ ids: Set<String>) async {
            for preference in host.registry.preferences where preference.enabled != ids.contains(preference.id) {
                await host.handle(.setEnabled(preference.id, ids.contains(preference.id)))
            }
            await modules.voice.waitForTransition()
            await Task.yield()
        }
        func picture(_ name: String, appearance: NSAppearance.Name = .aqua,
                     size: NSSize = NSSize(width: 920, height: 660)) async throws {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(size)
            window.center()
            pictures.append(try await capture(window, name: name, to: output))
        }
        func input(_ identifier: String, name: String, expected: () -> Bool,
                   fallback: () async -> Void) async throws {
            let dispatched = try await press(identifier, in: window, diagnostics: output)
            if dispatched {
                let deadline = ContinuousClock.now.advanced(by: .seconds(2))
                while !expected(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            }
            let succeeded = dispatched && expected()
            checks.append(["check": name, "passed": succeeded, "evidenceKind": "native-accessibility",
                           "actionDispatched": dispatched, "identifier": identifier,
                           "diagnostic": "ax-" + identifier + ".json",
                           "detail": "Actual native accessibility press and resulting product state; a fallback cannot pass this check."])
            if !succeeded {
                await fallback()
                try await Task.sleep(for: .milliseconds(180))
                checks.append(["check": name + "-visual-route-fallback", "passed": expected(),
                               "evidenceKind": "programmatic-route",
                               "detail": "Programmatic routing only, used to continue independent native screenshots after a failed input check."])
            }
        }

        do {
            try check("native-window-visible", window.isVisible && window.contentView != nil,
                      detail: "The actual retained Nearpane management NSWindow is ordered on the cloud desktop.", required: true)
            try check("single-main-window-initial", singleMainWindow(), detail: "Exactly one standard management window.", required: true)
            // The compact layout is visited after the main-window journeys.
            // Exercise the fresh default, then keep these generated assets
            // current for this isolated run. Expiry has its own timed checks.
            try check("tray-fresh-duration", modules.tray.screenshotDisplaySeconds == 120,
                      detail: "The fresh tray defaults to two minutes.", required: true)
            modules.tray.setScreenshotDisplaySeconds(600)
            try check("tray-layout-input", modules.tray.screenshotDisplaySeconds == 600,
                      detail: "Only this disposable profile keeps the five generated pictures for ten minutes.", required: true)

            navigation.showModules()
            // Preserve the actual UI before probing any accessibility bridge.
            try await picture("01-modules-light")
            try await input("main-nav-modules", name: "modules-navigation",
                            expected: { navigation.selectedPageIdentifier == "modules" }, fallback: navigation.showModules)
            try await picture("02-modules-dark", appearance: .darkAqua)
            try await picture("03-modules-compact", size: NSSize(width: 740, height: 520))

            let screenshotNav = "settings-nav-screenshotArchive"
            let beforeOpen = nativeControlFrame(screenshotNav, in: window)
            try await input("module-open-" + BuiltinCatalog.screenshots, name: "module-content-route",
                            expected: { navigation.selectedPageIdentifier == "screenshotArchive" },
                            fallback: { navigation.showModuleContent(BuiltinCatalog.screenshots) })
            window.contentView?.layoutSubtreeIfNeeded()
            let afterOpen = nativeControlFrame(screenshotNav, in: window)
            try check("library-navigation-stays-in-place", beforeOpen != nil && beforeOpen == afterOpen,
                      detail: "Opening the archive must not move its navigation target when Back appears.")
            try await picture("04-screenshot-workspace")
            try await input("main-go-back", name: "module-content-return",
                            expected: { navigation.selectedPageIdentifier == "modules" }, fallback: navigation.showModules)

            try await input("settings-nav-screenshotArchive", name: "library-navigation",
                            expected: { navigation.selectedSectionIdentifier == "library" }, fallback: navigation.showLibrary)
            navigation.showVoiceArchive()
            try await picture("05-voice-library")
            navigation.showScreenshotArchive()
            try await picture("06-screenshot-library")
            try await picture("07-screenshot-library-dark", appearance: .darkAqua)

            try await input("main-nav-settings", name: "settings-navigation",
                            expected: { navigation.selectedSectionIdentifier == "settings" }, fallback: navigation.showGeneral)
            navigation.showGeneral()
            try await picture("08-settings-general")
            navigation.showAppearance()
            try await picture("09-settings-appearance")
            try await picture("10-settings-compact-dark", appearance: .darkAqua, size: NSSize(width: 740, height: 520))
            navigation.showDisplays()
            try await picture("10-display-placement-settings")
            navigation.showModule(BuiltinCatalog.voice)
            try await picture("10-voice-module-settings")
            navigation.showModule(BuiltinCatalog.desktop)
            try await picture("10-spaces-module-settings")
            navigation.showApplicationServices()
            try await picture("10-about-and-updates")
            try check("about-update-single-window", singleMainWindow(),
                      detail: "About and the embedded updater share the retained Nearpane management window; no network update was requested.")

            for route in [navigation.showModules, navigation.showVoiceArchive,
                          navigation.showScreenshotArchive, navigation.showAppearance,
                          navigation.showWindowManagement, navigation.showGeneral] {
                route()
                let opened = openMainWindow()
                try check("repeated-open-" + navigation.selectedPageIdentifier,
                          opened === window && window.windowNumber == originalNumber && singleMainWindow(),
                          detail: "The production main-window opener reused its NSWindow and window number.")
            }
            if let menu {
                for (selector, expected) in [("openMainWindow", "general"),
                                             ("showGeneralSettings", "general"),
                                             ("checkForUpdates", "app")] {
                    guard let item = menu.items.first(where: { $0.action.map(NSStringFromSelector) == selector }),
                          let action = item.action else { throw Failure("Native menu route missing: " + selector) }
                    let sent = NSApp.sendAction(action, to: item.target, from: item)
                    try await Task.sleep(for: .milliseconds(160))
                    try check("native-menu-" + selector, sent && navigation.selectedPageIdentifier == expected && singleMainWindow(),
                              detail: "The actual menu item's target/action selected its route in the existing management window.")
                }
            }
            guard let moduleRoute = modules.openManagementPage else { throw Failure("Module management navigation was not connected.") }
            // Module pages follow the actual enabled state. The initial fixture
            // enables screenshots and voice, so enable lyrics before exercising
            // its production routes; the original preferences are restored below.
            if !enabled(BuiltinCatalog.lyrics) {
                let result = await host.handle(.setEnabled(BuiltinCatalog.lyrics, true))
                try check("lyrics-module-enabled-for-navigation", result == .accepted && enabled(BuiltinCatalog.lyrics),
                          detail: "The fixture explicitly enables the lyric module before opening its pages.", required: true)
                await Task.yield()
            }
            for (moduleID, page, expected) in [
                (BuiltinCatalog.voice, "library", "voiceArchive"),
                (BuiltinCatalog.screenshots, "library", "screenshotArchive"),
                (BuiltinCatalog.lyrics, "fullLyrics", "lyricReader"),
                (BuiltinCatalog.lyrics, "source", "lyrics"),
                (BuiltinCatalog.desktop, "permissions", "permissions")
            ] {
                moduleRoute(moduleID, page)
                try await Task.sleep(for: .milliseconds(160))
                let expectedSection = page == "library" || page == "fullLyrics" ? "library" : "settings"
                try check("module-entry-" + moduleID + "-" + page,
                          navigation.selectedPageIdentifier == expected && navigation.selectedSectionIdentifier == expectedSection
                          && singleMainWindow() && window.windowNumber == originalNumber,
                          detail: "The production module-to-Host callback reused the same main window.")
                if page == "permissions" {
                    let ready = try await permissionPageReady(in: window)
                    try await picture("10-permissions-explanation")
                    try check("permissions-status-and-actions", ready,
                              detail: "Read-only system status rows and their actions must be visible, not just a loading page.", required: true)
                    try check("permissions-explanation-single-window", singleMainWindow() && window.windowNumber == originalNumber,
                              detail: "The window-access explanation is an internal page of the retained main window; no system authorization button was invoked.")
                }
            }

            navigation.showModules()
            window.setContentSize(NSSize(width: 920, height: 660))
            let memoBefore = enabled(BuiltinCatalog.memo)
            try await input("module-enabled-" + BuiltinCatalog.memo, name: "module-toggle-native-action",
                            expected: { enabled(BuiltinCatalog.memo) != memoBefore },
                            fallback: { await host.handle(.setEnabled(BuiltinCatalog.memo, !memoBefore)) })
            await host.handle(.setEnabled(BuiltinCatalog.memo, memoBefore))

            let moved = await host.moveModule(BuiltinCatalog.screenshots, before: BuiltinCatalog.voice)
            let reordered = host.registry.preferences.map(\.id)
            try check("module-reorder-command", moved && reordered.firstIndex(of: BuiltinCatalog.screenshots)! < reordered.firstIndex(of: BuiltinCatalog.voice)!,
                      detail: "The same move command used by drop handling changed the stored order; this is not a physical drag test.")
            let saved = try await FileConfigurationStore(url: session.support.appendingPathComponent("Nearpane/host-configuration.json")).load()
            try check("module-order-persisted", saved.modules == host.registry.preferences,
                      detail: "A fresh configuration read matches the enabled flags and exact order.")

            if let screen = SystemScreens.geometry().first {
                let edge = primarySurface
                sidebar = edge
                for (name, combination, selected) in [
                    ("11-sidebar-voice", Set([BuiltinCatalog.voice, BuiltinCatalog.screenshots]), BuiltinCatalog.voice),
                    ("12-sidebar-notebook", Set([BuiltinCatalog.screenshots, BuiltinCatalog.memo]), BuiltinCatalog.memo),
                    ("13-sidebar-screenshots", Set([BuiltinCatalog.screenshots]), BuiltinCatalog.screenshots)
                ] {
                    await enableOnly(combination)
                    edge.place(on: screen, primary: screen.id, content: .toolsOnly)
                    edge.presentIfNeeded()
                    guard let panel = edge.window else { throw Failure("The real sidebar panel was not constructed.") }
                    panel.appearance = NSAppearance(named: .aqua)
                    if selected == BuiltinCatalog.screenshots {
                        try check("compact-menu-fixture", Set(modules.tray.visibleIDs).count == 4,
                                  detail: "Four distinct sample images in the disposable tray before camera input.", required: true)
                        try await activateCamera(in: panel, name: "single-camera-starts-default-capture")
                        try await cancelCamera(in: panel, name: "single-camera-cancel-retains-workspace")
                        let previous = host.configuration.displays[screen.id] ?? DisplaySettings()
                        var short = DisplaySettings()
                        short.edge = .bottom
                        short.measures[.panelHeight] = Measure(124)
                        await host.setDisplaySettings(short, id: screen.id)
                        let movedCamera = await host.handle(.setInStatusMenu(selected, true))
                        edge.place(on: screen, primary: screen.id, content: .toolsOnly)
                        try await Task.sleep(for: .milliseconds(180))
                        try check("menu-only-camera", movedCamera == .accepted &&
                                  nativeControlFrame(cameraID, in: panel) == nil &&
                                  visibleDomainIDs(in: panel) == [selected],
                                  detail: "Moving the last key preserves the current image tray and hides the idle selector.", required: true)
                        try pressMenuEntry(selected)
                        let compact = try await cameraControls(.window, in: panel, modules: modules,
                            diagnostics: output, name: "compact-menu-camera", targetSide: 36)
                        try check("compact-menu-camera", compact && abs(panel.frame.height - 124) <= 1,
                                  detail: "A native camera menu action fits three live targets into the two-key height.", required: true)
                        pictures.append(try await capture(panel, name: "13-menu-camera-two-key-height", to: output))
                        let thumbnails = compactTrayGeometry(in: panel)
                        try check("compact-menu-four-thumbnails", thumbnails.complete,
                                  detail: thumbnails.detail, required: true)
                        try await ExperienceV24Acceptance.click("tray-capture-cancel", in: panel, captureTargetSide: 36)
                        await host.setDisplaySettings(previous, id: screen.id)
                        _ = await host.handle(.setInStatusMenu(selected, false))
                        edge.place(on: screen, primary: screen.id, content: .toolsOnly)
                        let idle = try await cameraControls(nil, in: panel, modules: modules,
                            diagnostics: output, name: "menu-camera-restored")
                        try check("menu-camera-restored", idle && menuItem(selected) == nil,
                                  detail: "Cancel and move back leave one camera key, with no duplicate menu entry.", required: true)
                    } else {
                        try await selectDomain(selected, in: panel)
                    }
                    pictures.append(try await capture(panel, name: name, to: output))
                    try check(name + "-unique", NSApp.windows.filter { $0 === panel }.count == 1 && panel.isVisible,
                              detail: "One actual EdgeWindowController panel contains its button board and the single selected domain.")
                    try check(name + "-one-active-domain", visibleDomainIDs(in: panel) == [selected],
                              detail: "Native accessibility and onscreen frames expose only the domain selected by a physical button click.", required: true)
                    if selected == BuiltinCatalog.memo {
                        navigation.showNotebookLibrary()
                        guard openMainWindow() === window else { throw Failure("The notebook must reuse the main window.") }
                        try await picture("12a-notebook-before-sidebar-input")
                        let originalNotebook = modules.quickNotesVerificationState.notebookID
                        let text = "侧栏连续正文\n切换功能后继续编辑。"
                        let typed = try await replaceText(text, identifier: "quick-notes-editor", in: panel, diagnostics: output)
                        try check("sidebar-notebook-native-input", typed,
                                  detail: "An AppKit mouse event focuses the production sidebar NSTextView, then native insertText edits its document.", required: true)
                        // Observe the inactive reader before inspecting its view
                        // hierarchy. A forced draw would conceal a stale body.
                        let frames = try await observeUnforcedFrames(window, name: "sidebar-peer", to: output)
                        pictures.append(contentsOf: frames)
                        let peer = nativeTextEditor("notebook-editor-document", in: window)
                        try check("warehouse-reflects-sidebar-input", peer?.string == text && !window.isKeyWindow,
                                  detail: "The inactive editor reflects sidebar input. Review the unforced window images separately for visible glyphs.")
                        // Give each inactive surface exactly one physical click.
                        // Confirm delivery and focus before using its text client.
                        let fromLibrary = try await replaceText(text + "仓库", identifier: "notebook-editor-document",
                            in: window, diagnostics: output, receipt: "first-click-warehouse")
                        try check("warehouse-edit-on-first-click", fromLibrary && window.isKeyWindow &&
                                  nativeTextEditor("quick-notes-editor", in: panel)?.string == text + "仓库",
                                  detail: "One click returns from the sidebar to the warehouse and the edit reaches its peer.", required: true)
                        try await exerciseNotebookSearch(in: window, peer: panel, expected: text + "仓库", output: output)
                        try check("warehouse-physical-search-owns-first-key", true,
                            detail: "Open, type, close and reopen through real button and keyboard events, with a live selection in the warehouse. Both documents retain their original text.", required: true)
                        let fromSidebar = try await replaceText(text, identifier: "quick-notes-editor",
                            in: panel, diagnostics: output, receipt: "first-click-sidebar")
                        try check("sidebar-edit-on-first-click", fromSidebar && panel.isKeyWindow && peer?.string == text,
                                  detail: "One click returns to the sidebar without refocusing the warehouse.", required: true)
                        let marked = try beginMarkedText("中", identifier: "quick-notes-editor", in: panel, diagnostics: output)
                        try check("sidebar-notebook-native-composition", marked,
                                  detail: "The actual NSTextInputClient has a live marked range when the domain switch begins. This does not claim a real system IME candidate-window test.", required: true)
                        guard let editor = nativeTextEditor("quick-notes-editor", in: panel) else {
                            throw Failure("The visible sidebar editor disappeared after native input.")
                        }
                        let expectedText = text + "中"
                        let selection = editor.selectedRange()
                        try await activateCamera(in: panel, name: "domain-switch-starts-default-capture")
                        try check("domain-switch-releases-editor-focus", panel.firstResponder !== editor &&
                                  visibleDomainIDs(in: panel) == [BuiltinCatalog.screenshots],
                                  detail: "The same native panel switches to screenshots; its hidden notebook no longer receives keyboard input.", required: true)
                        // Window is now covered by Cancel. Switching to Region
                        // must uncover Window and move that same cancel target.
                        try await ExperienceV24Acceptance.click("tray-capture-mode-region", in: panel)
                        let switched = try await cameraControls(.region, in: panel, modules: modules,
                            diagnostics: output, name: "dual-surface-capture-modes")
                        try check("screenshot-domain-has-three-reachable-modes", switched,
                                  detail: "A physical Region press changes the live mode and moves Cancel to the Region slot. Window and Full Screen stay accessible, with the saved default unchanged.", required: true)
                        pictures.append(try await capture(panel, name: "12b-sidebar-switched-to-screenshots", to: output))
                        let beforeCancel = cameraPresses
                        try await cancelCamera(in: panel, name: "capture-cancel-preserves-image-tray")
                        guard let camera = nativeControlFrame(cameraID, in: panel) else {
                            throw Failure("No restored camera after cancel.")
                        }
                        let hovered = await movePointer(to: .init(x: camera.midX, y: camera.midY))
                        try check("cancel-and-hover-do-not-restart-capture", hovered && cameraPresses == beforeCancel
                                  && !modules.tray.captureSessionActive && modules.tray.captureSelection == nil,
                                  detail: "Pointer movement alone must leave the restored camera idle.", required: true)
                        try await activateCamera(in: panel, name: "camera-restarts-default-on-open-tray")
                        try check("one-press-one-capture", cameraPresses == beforeCancel + 1,
                                  detail: "Only the next physical press can reopen window selection.", required: true)
                        try check("capture-replaces-notebook-key",
                                  nativeControlFrame("nearpane-domain-" + BuiltinCatalog.memo, in: panel) == nil,
                                  detail: "Capture owns the whole selector until cancelled.", required: true)
                        try await cancelCamera(in: panel, name: "restore-domain-keys-after-restart")
                        try await selectDomain(BuiltinCatalog.memo, in: panel)
                        try check("domain-switch-after-capture", !modules.tray.captureSessionActive &&
                                  modules.tray.captureSelection == nil && nativeControlFrame(cameraID, in: panel) != nil &&
                                  nativeControlFrame("tray-capture-cancel", in: panel) == nil,
                                  detail: "Once the cover is cancelled the restored notebook key reaches the editor in one click.", required: true)
                        guard let restored = nativeTextEditor("quick-notes-editor", in: panel) else {
                            throw Failure("The original notebook editor did not return after the physical domain switch.")
                        }
                        // Direct setMarkedText does not create a real system IME
                        // candidate session. AppKit may retain its provisional
                        // range; that range must NOT be written to the notebook
                        // before the native text client actually commits it.
                        let stillMarked = restored.hasMarkedText()
                        let restoredModel = modules.quickNotesVerificationState
                        let correctModel = restoredModel.records.contains {
                            $0.kind == "note" && $0.body == (stillMarked ? text : expectedText)
                        }
                        let diagnostic: [String: Any] = [
                            "sameEditor": restored === editor,
                            "visibleTextMatches": restored.string == expectedText,
                            "retainedMarkedRange": stillMarked,
                            "selectionMatches": restored.selectedRange() == selection,
                            "notebookIdentityMatches": restoredModel.notebookID == originalNotebook,
                            "modelMatchesNativeCommitState": correctModel,
                            "realSystemInputMethod": false
                        ]
                        try JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
                            .write(to: output.appendingPathComponent("domain-switch-notebook-composition.json"), options: .atomic)
                        try check("domain-switch-retains-composition-and-notebook",
                                  restored === editor && restored.string == expectedText &&
                                  restored.selectedRange() == selection && restoredModel.notebookID == originalNotebook && correctModel,
                                  detail: "Physical domain switches retain the native editor, selection and document. A synthetic marked range stays provisional until AppKit commits it.", required: true)
                        if stillMarked {
                            try check("restored-notebook-native-focus", panel.makeFirstResponder(restored),
                                      detail: "The restored native text client accepts focus.", required: true)
                            if restored.hasMarkedText() {
                                let committed = try await commitMarkedText("中", identifier: "quick-notes-editor", in: panel, diagnostics: output)
                                try check("restored-notebook-native-composition-commit", committed,
                                          detail: "The retained marked range is committed via NSTextInputClient.insertText, not a model write.", required: true)
                            }
                        }
                        try check("domain-switch-committed-notebook-model",
                                  !restored.hasMarkedText() && restored.string == expectedText &&
                                  modules.quickNotesVerificationState.notebookID == originalNotebook &&
                                  modules.quickNotesVerificationState.records.contains { $0.kind == "note" && $0.body == expectedText },
                                  detail: "The actual native commit is reflected in the same continuous notebook without duplication or loss.", required: true)
                        let middleSelection = NSRange(location: 4, length: 2)
                        restored.setSelectedRange(middleSelection)
                        try await activateCamera(in: panel, name: "selected-text-camera-starts-once")
                        try await cancelCamera(in: panel, name: "selected-text-camera-restores-selector")
                        try await selectDomain(BuiltinCatalog.memo, in: panel)
                        try check("domain-switch-retains-native-selection", !modules.tray.captureSessionActive &&
                                  modules.tray.captureSelection == nil && nativeTextEditor("quick-notes-editor", in: panel)?.selectedRange() == middleSelection,
                                  detail: "An actual NSTextView selection in the middle of the text survives a second physical domain switch without resetting to the end.", required: true)
                        pictures.append(try await capture(panel, name: "12c-sidebar-notebook-restored", to: output))
                        try await ExperienceV24Acceptance.click("nearpane-domain-" + BuiltinCatalog.memo, in: panel)
                        try await waitForDomains([], in: panel)
                        try check("repeated-domain-button-closes-workspace", visibleDomainIDs(in: panel).isEmpty &&
                                  nativeControlFrame("nearpane-domain-" + BuiltinCatalog.memo, in: panel) != nil,
                                  detail: "A second physical click closes only the active workspace and leaves the function buttons available.", required: true)
                    }
                }
                if let panel = edge.window {
                    panel.appearance = NSAppearance(named: .darkAqua)
                    pictures.append(try await capture(panel, name: "13-sidebar-screenshots-dark", to: output))
                }
                await enableOnly(Set(host.registry.manifests.map(\.id)))
                _ = modules.installLyricsVerificationState("playing")
                if let panel = edge.window {
                    try await Task.sleep(for: .milliseconds(180))
                    try check("music-arrival-preserves-manual-domain", visibleDomainIDs(in: panel) == [BuiltinCatalog.screenshots],
                              detail: "A synthetic playback arrival reaches the live UI while screenshots were manually selected; it does not replace the user's workspace.", required: true)
                }
                let spacesMoved = await host.moveModule(BuiltinCatalog.desktop, before: BuiltinCatalog.screenshots)
                let clockMoved = await host.moveModule(BuiltinCatalog.clock, before: BuiltinCatalog.voice)
                let allModuleOrder = host.registry.preferences.map(\.id)
                try check("spaces-clock-reorder-command", spacesMoved && clockMoved &&
                          allModuleOrder.firstIndex(of: BuiltinCatalog.desktop)! < allModuleOrder.firstIndex(of: BuiltinCatalog.screenshots)! &&
                          allModuleOrder.firstIndex(of: BuiltinCatalog.clock)! < allModuleOrder.firstIndex(of: BuiltinCatalog.voice)!,
                          detail: "The same production move command places Spaces and clock at user-selected positions; the following native image records the result. Not a physical drag test.")
                // Move a running module exactly once. A menu action uses the same panel
                // and does not temporarily insert a duplicate button or open Settings.
                let clock = BuiltinCatalog.clock
                let page = navigation.selectedPageIdentifier
                let originalLocation = host.registry.preferences.first { $0.id == clock }?.inStatusMenu == true
                let relocated = await host.handle(.setInStatusMenu(clock, true))
                let menuSnapshot = host.registry.preferences
                edge.place(on: screen, primary: screen.id, content: .full)
                edge.presentIfNeeded()
                guard let panel = edge.window else { throw Failure("No live panel for the native menu.") }
                panel.appearance = NSAppearance(named: .aqua)
                try pressMenuEntry(clock)
                try await waitForDomains([clock], in: panel)
                try check("menu-entry-unique", relocated == .accepted &&
                          !DualSurfacePolicy.buttons(host.registry.preferences).contains { $0.id == clock } &&
                          menuItem(clock)?.state == .on &&
                          nativeControlFrame("nearpane-domain-" + clock, in: panel) == nil &&
                          nativeControlFrame("nearpane-domain-more", in: panel) == nil &&
                          navigation.selectedPageIdentifier == page && singleMainWindow(),
                          detail: "Native NSMenuItem target/action selects only the clock on the existing workspace.", required: true)
                pictures.append(try await capture(panel, name: "13-clock-domain-with-all-tools-enabled", to: output))
                try await selectDomain(BuiltinCatalog.voice, in: panel)
                try check("board-switches-menu-domain", menuItem(clock)?.state == .off && edge.window === panel &&
                          host.registry.preferences == menuSnapshot,
                          detail: "A physical voice key click replaces the menu selection without changing entry placement.", required: true)
                try pressMenuEntry(clock)
                try await waitForDomains([clock], in: panel)
                try pressMenuEntry(clock)
                try await waitForDomains([BuiltinCatalog.lyrics], in: panel)
                try check("menu-entry-repeat-closes", menuItem(clock)?.state == .off &&
                          host.registry.preferences == menuSnapshot && singleMainWindow(),
                          detail: "Repeating the menu selection closes the clock and allows playback to resume.", required: true)
                let restored = await host.handle(.setInStatusMenu(clock, originalLocation))
                edge.place(on: screen, primary: screen.id, content: .full)
                try check("menu-entry-restored", restored == .accepted && (menuItem(clock) != nil) == originalLocation &&
                          host.registry.preferences.map(\.id) == allModuleOrder,
                          detail: "Moving an entry back restores its original position and removes the empty menu group.", required: true)
                if let panel = edge.window {
                    // This acceptance Host deliberately has no real desktop
                    // reader. Supply the same marked, non-actionable observation
                    // used by the native roster tests before expecting cards.
                    guard host.bus.desktop == nil, !host.providerFailed else {
                        throw Failure("The synthetic desktop scene requires the isolated, unavailable desktop reader.")
                    }
                    let now = Date(), uptime = ProcessInfo.processInfo.systemUptime
                    let fixtureWindows = (1...2).map { index in
                        let bounds = SurfaceRect(x: screen.frame.x + screen.frame.width * Double(index) * 0.1,
                            y: screen.frame.y + screen.frame.height * 0.15,
                            width: screen.frame.width * 0.55, height: screen.frame.height * 0.6)
                        return WindowObservation(id: "workbench-synthetic-window-\(index)", displayID: screen.id,
                            bounds: bounds, membership: .unknown, confidence: .unknown,
                            metadata: .init(number: UInt32(index), pid: 100_000, launchMicroseconds: 100,
                                element: nil, globalFrame: bounds, frontToBack: index - 1,
                                minimized: false, fullScreen: false, isOnscreen: true,
                                onActiveDesktop: true, hasCatalogGeometry: true))
                    }
                    let desktopFixture = DesktopSnapshot.observed(.init(session: UUID(), revision: 1,
                        parentPID: getpid(), fixtureWindows: fixtureWindows.compactMap { $0.metadata?.number },
                        anchors: [], experimentalSpaces: false), from: now, to: now, build: "synthetic-workbench",
                        topology: "one-synthetic-display", consistent: true, separateSpaces: true,
                        displays: [.init(id: screen.id, frame: screen.frame, rotationDegrees: 0,
                            backingScale: 1, usable: screen.visibleFrame)], scopes: [], windows: fixtureWindows,
                        evidence: .init(population: .markedFixture, accessibility: .denied, spaces: .unavailable,
                            rows: [], windowLimitReached: false, beganUptime: uptime, endedUptime: uptime))
                    syntheticDesktopSession = desktopFixture.sessionID
                    try check("synthetic-desktop-observation", host.bus.acceptDesktop(desktopFixture),
                              detail: "Two labelled synthetic window observations seed the isolated roster; Accessibility is denied and Spaces is unavailable. No real window is read or dispatched.", required: true)
                    try await selectDomain(BuiltinCatalog.desktop, in: panel)
                    pictures.append(try await capture(panel, name: "13-spaces-domain", to: output))
                    try check("one-domain-with-all-modules-enabled", visibleDomainIDs(in: panel) == [BuiltinCatalog.desktop],
                              detail: "Spaces is selected through its real function button. Other enabled domains are not simultaneously exposed. Synthetic desktop content; no real window dispatch.", required: true)
                    host.bus.resetDesktopSession()
                    syntheticDesktopSession = nil
                }
                // Exercise the real borderless controller on every edge. Model
                // geometry alone cannot verify AppKit placement or native clipping.
                let previousDisplaySettings = host.configuration.displays[screen.id] ?? DisplaySettings()
                await enableOnly([BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics,
                                  BuiltinCatalog.memo, BuiltinCatalog.clock])
                for moduleID in [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics,
                                 BuiltinCatalog.memo, BuiltinCatalog.clock] {
                    _ = await host.moveModule(moduleID, before: nil)
                }
                for side in [SurfaceEdge.left, .right, .top, .bottom] {
                    var displaySettings = DisplaySettings()
                    displaySettings.edge = side
                    await host.setDisplaySettings(displaySettings, id: screen.id)
                    edge.place(on: screen, primary: screen.id, content: .toolsOnly)
                    edge.presentIfNeeded()
                    try await Task.sleep(for: .milliseconds(180))
                    guard let panel = edge.window else { throw Failure("The four-edge sidebar panel was unavailable.") }
                    panel.appearance = NSAppearance(named: .aqua)
                    try await activateCamera(in: panel, name: "sidebar-camera-start-" + side.rawValue)
                    try await cancelCamera(in: panel, name: "sidebar-camera-cancel-" + side.rawValue)
                    let frame = panel.frame
                    let visible = screen.visibleFrame
                    let clearance: Double
                    switch side {
                    case .left: clearance = frame.minX - visible.x
                    case .right: clearance = visible.x + visible.width - frame.maxX
                    case .top: clearance = visible.y + visible.height - frame.maxY
                    case .bottom: clearance = frame.minY - visible.y
                    }
                    // This fixture has one row of keys and the default two-row tray.
                    // Check both axes of the actual window, including the inter-board gap.
                    let width = WorkbenchVisualPolicy.panelWidth
                    let height = WorkbenchVisualPolicy.panelHeight
                    let gap = DualSurfacePolicy.boardGap
                    let strip = WorkbenchVisualPolicy.keyStripThickness
                    let expectedWidth = side.isHorizontal ? strip + gap + width : width
                    let expectedHeight = side.isHorizontal ? width : height + gap + strip
                    let topAnchored = side == .bottom || abs(frame.maxY - visible.y - visible.height) <= 1
                    try check("sidebar-native-edge-" + side.rawValue,
                              panel.isVisible && abs(clearance) <= 1 && topAnchored &&
                              abs(frame.width - expectedWidth) <= 1 && abs(frame.height - expectedHeight) <= 1,
                              detail: "Actual NSPanel frame \(frame); docked outer edge touches visibleFrame, top anchors touch its upper boundary, and expected size is \(expectedWidth) × \(expectedHeight) pt. Isolated content; no ordinary-window reservation qualification.")
                    if side == .left {
                        let originalFrame = window.frame
                        let desktopFrame = NSRect(x: visible.x, y: visible.y, width: visible.width, height: visible.height)
                        let minimumGap = CGFloat(DesktopWorkArea.avoidanceClearance)
                        defer { window.setFrame(originalFrame, display: window.isVisible) }
                        navigation.showModules()
                        window.makeKeyAndOrderFront(nil)

                        func observeMainWindow(_ phase: String, requested: NSRect? = nil) -> Bool {
                            let main = window.frame, sidebarFrame = panel.frame
                            let overlap = main.intersection(sidebarFrame)
                            let clear = window.isVisible && panel.isVisible && singleMainWindow() &&
                                window.windowNumber == originalNumber && !window.inLiveResize && NSEvent.pressedMouseButtons == 0 &&
                                desktopFrame.insetBy(dx: -1, dy: -1).contains(main) &&
                                main.minX >= sidebarFrame.maxX + minimumGap - 1 &&
                                (overlap.isNull || overlap.width <= 1 || overlap.height <= 1)
                            mainWindowGeometry.append([
                                "phase": phase, "uptime": ProcessInfo.processInfo.systemUptime,
                                "windowNumber": window.windowNumber, "mainFrame": NSStringFromRect(main),
                                "contentSize": NSStringFromSize(window.contentRect(forFrameRect: main).size),
                                "contentMinimum": NSStringFromSize(window.contentMinSize),
                                "outerMinimum": NSStringFromSize(window.frameRect(forContentRect:
                                    NSRect(origin: .zero, size: window.contentMinSize)).size),
                                "sidebarFrame": NSStringFromRect(sidebarFrame), "visibleFrame": NSStringFromRect(desktopFrame),
                                "clearance": main.minX - sidebarFrame.maxX, "minimumClearance": minimumGap,
                                "requestedFrame": requested.map(NSStringFromRect) as Any? ?? NSNull(),
                                "liveResize": window.inLiveResize, "pressedMouseButtons": NSEvent.pressedMouseButtons,
                                "clear": clear
                            ])
                            return clear
                        }
                        func waitForMainWindow(_ phase: String) async throws -> Bool {
                            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
                            var previous = window.frame, stable = 0
                            while ContinuousClock.now < deadline {
                                try await Task.sleep(for: .milliseconds(40))
                                let clear = observeMainWindow(phase)
                                stable = clear && window.frame == previous ? stable + 1 : 0
                                if stable >= 2 { return true }
                                previous = window.frame
                            }
                            return false
                        }

                        let enlarged = NSRect(origin: window.frame.origin, size: desktopFrame.size)
                        window.setFrame(enlarged, display: true)
                        _ = observeMainWindow("resize-requested", requested: enlarged)
                        let resizeConverged = try await waitForMainWindow("resize-readback")
                        try check("main-window-resize-clears-sidebar", resizeConverged,
                                  detail: "A real NSWindow size change converged through its production delegate without another open, navigation or placement action. Requested and observed frames are in mainWindowGeometry.", required: true)

                        // Let the resize finish first: its pending callback must
                        // not conceal a missing response to a later move.
                        let resizedFrame = window.frame
                        let moved = NSRect(x: desktopFrame.minX, y: resizedFrame.minY,
                                           width: resizedFrame.width, height: resizedFrame.height)
                        window.setFrameOrigin(moved.origin)
                        _ = observeMainWindow("move-requested", requested: moved)
                        let moveConverged = try await waitForMainWindow("move-readback")
                        try check("main-window-later-move-clears-sidebar", moveConverged &&
                                  abs(window.frame.width - resizedFrame.width) <= 1 && abs(window.frame.height - resizedFrame.height) <= 1,
                                  detail: "An independent same-size move into the actual left sidebar converged without repeating the resize or invoking the constraint directly.", required: true)

                        try await ExperienceV24Acceptance.click("main-nav-settings", in: window)
                        try check("main-window-resize-navigation-hit", navigation.selectedSectionIdentifier == "settings",
                                  detail: "A physical HID click reached the retained main window's Settings control and changed its navigation after geometry had already passed.", required: true)
                        try await ExperienceV24Acceptance.click("main-go-back", in: window)
                        let navigationConverged = try await waitForMainWindow("after-physical-navigation")
                        try check("main-window-resize-navigation-restored", navigation.selectedSectionIdentifier == "modules" && navigationConverged,
                                  detail: "A second physical click restores the existing module page, with the same main window still clear of the sidebar after its navigation layout settles.", required: true)
                        pictures.append(try await capture(window, name: "main-window-resize-clearance", to: output))

                        // AX observations alternated between 550 and 552. Feed
                        // the same outer size to the NSWindow twice, and check
                        // both against the native content minimum independently.
                        let fitted = window.frame
                        let request = NSRect(x: fitted.minX, y: fitted.maxY - 550, width: 740, height: 550)
                        let available = NSSize(width: desktopFrame.maxX - panel.frame.maxX - minimumGap, height: desktopFrame.height)
                        let nativeMinimum = window.frameRect(forContentRect:
                            NSRect(x: 0, y: 0, width: 740, height: 520)).size
                        let expected = NSSize(width: min(available.width, max(request.width, nativeMinimum.width)),
                                              height: min(available.height, max(request.height, nativeMinimum.height)))
                        for attempt in 1...2 {
                            window.setFrame(request, display: true)
                            _ = observeMainWindow("minimum-request-\(attempt)", requested: request)
                            let clear = try await waitForMainWindow("minimum-readback-\(attempt)")
                            try check("main-window-native-minimum-\(attempt)", clear && window.frame.size == expected,
                                      detail: "Requested \(request.size), native minimum \(nativeMinimum), available \(available), actual \(window.frame.size).",
                                      required: true)
                        }
                    }
                    pictures.append(try await capture(panel, name: "sidebar-native-" + side.rawValue, to: output))
                    if side == .bottom {
                        panel.appearance = NSAppearance(named: .darkAqua)
                        pictures.append(try await capture(panel, name: "sidebar-native-bottom-dark", to: output))
                    }
                }
                await host.setDisplaySettings(previousDisplaySettings, id: screen.id)
                await enableOnly([BuiltinCatalog.screenshots, BuiltinCatalog.lyrics])
                for state in ["playing", "paused", "noLyrics"] {
                    try check("lyrics-fixture-" + state, modules.installLyricsVerificationState(state),
                              detail: "A labelled synthetic snapshot was installed into the production lyric model.")
                    edge.place(on: screen, primary: screen.id, content: .toolsOnly)
                    edge.presentIfNeeded()
                    guard let panel = edge.window else { throw Failure("The lyric sidebar panel was unavailable.") }
                    if state == "playing", visibleDomainIDs(in: panel) == [BuiltinCatalog.screenshots] {
                        try await ExperienceV24Acceptance.click("tray-collapse-workspace", in: panel,
                            nativeControlResult: { visibleDomainIDs(in: panel) == [BuiltinCatalog.lyrics] })
                    }
                    try await waitForDomains(state == "paused" ? [] : [BuiltinCatalog.lyrics], in: panel)
                    try check("no-music-button-" + state,
                              nativeControlFrame("nearpane-domain-" + BuiltinCatalog.lyrics, in: panel) == nil,
                              detail: "Music follows playback without occupying a button.", required: true)
                    pictures.append(try await capture(panel, name: "lyrics-" + state + "-sidebar", to: output))
                    let expected = state == "paused" ? 0.0 : (state == "noLyrics" ? 104.0 : 192.0)
                    try check("lyrics-height-" + state, modules.lyricsVerificationHeight == expected,
                              detail: "Playing tracks reserve a music card. Pausing releases its height.", required: true)
                    if state == "paused" {
                        try await Task.sleep(for: .milliseconds(650))
                        try check("paused-card-stays-hidden", modules.lyricsVerificationHeight == 0 && visibleDomainIDs(in: panel).isEmpty,
                                  detail: "An idle playback session stays hidden across refreshes.", required: true)
                    } else if state == "playing" {
                        await enableOnly([BuiltinCatalog.lyrics])
                        edge.place(on: screen, primary: screen.id, content: .toolsOnly)
                        edge.presentIfNeeded()
                        try await waitForDomains([BuiltinCatalog.lyrics], in: panel)
                        _ = await movePointer(to: NSPoint(x: panel.frame.minX - 40, y: panel.frame.midY))
                        let cleared = modules.clearLyricsVerificationControls()
                        guard let lyricFrame = visibleDomainFrame(BuiltinCatalog.lyrics, in: panel) else {
                            throw Failure("The automatic lyric workspace has no visible native frame.")
                        }
                        let moved = await movePointer(to: NSPoint(x: lyricFrame.midX, y: lyricFrame.midY))
                        try check("playing-native-hover-controls", cleared && moved && modules.lyricsVerificationControlsVisible,
                                  detail: "A native cursor move into the actual playing lyric card exercised SwiftUI hover after clearing only fixture controls.")
                        pictures.append(try await capture(panel, name: "lyrics-playing-native-hover", to: output))
                        let playingNodes = accessibilityNodes(in: panel, includeHitTests: true)
                        let playButtons = playingNodes.filter { $0.identifier == "lyric-playback-toggle" }
                        try writeAccessibilityDiagnostics("lyric-playback-toggle", rows: playingNodes, actions: [],
                            dispatched: false, in: panel, to: output)
                        checks.append(["check": "playing-play-control-fixture-scope",
                                       "passed": !playButtons.isEmpty && playButtons.allSatisfy { $0.enabledKnown && !$0.enabled } &&
                                           !modules.lyricsVerificationOwnsSession,
                                       "evidenceKind": "native-accessibility-inspection",
                                       "matchingNodes": playButtons.count,
                                       "enabledNodes": playButtons.filter(\.enabled).count,
                                       "detail": "The playback control is inspected in the real native view. Fixture has no player lease, so disabled input is expected; actual playback commands belong to the separate Music probe."])
                        _ = await movePointer(to: NSPoint(x: panel.frame.minX - 40, y: panel.frame.midY))
                        await enableOnly([BuiltinCatalog.screenshots, BuiltinCatalog.lyrics])
                        for detail in ["settings", "fullLyrics", "source", "adjustment"] {
                            navigation.showLyrics(detail)
                            let opened = openMainWindow()
                            let reader = detail == "fullLyrics"
                            try check("lyrics-internal-page-" + detail, opened === window && singleMainWindow()
                                      && navigation.selectedPageIdentifier == (reader ? "lyricReader" : "lyrics")
                                      && navigation.selectedSectionIdentifier == (reader ? "library" : "settings"),
                                      detail: "The lyric auxiliary page uses the retained Nearpane main window.")
                            try await picture("lyrics-" + detail)
                        }
                    }
                }
                try check("lyrics-exit-fixture", modules.installLyricsVerificationState("exited"),
                          detail: "Synthetic player disappearance was delivered to the same visibility policy.")
                try check("lyrics-exit-releases-space", modules.lyricsVerificationHeight == 0,
                          detail: "The lyric module releases its sidebar height when its session ends.")
                edge.hide()
            } else {
                throw Failure("No native desktop display was available for sidebar verification.")
            }

            await enableOnly([])
            guard openMainWindow() === window else { throw Failure("Missing retained window after sidebar checks.") }
            navigation.showVoiceArchive()
            try await picture("14-voice-library-module-disabled")
            navigation.showScreenshotArchive()
            try await picture("15-screenshot-library-module-disabled")
            let countsAfter = try CandidateProfile.inspectStores(in: session.support, counts: true)
            try check("history-survives-disable", originalCounts == countsAfter,
                      detail: "Voice recording and screenshot asset counts stayed unchanged after all module combinations and disable.")

            for preference in originalPreferences { await host.handle(.setEnabled(preference.id, preference.enabled)) }
            var next: String?
            for preference in originalPreferences.reversed() {
                _ = await host.moveModule(preference.id, before: next)
                next = preference.id
            }
            try check("configuration-restored", host.registry.preferences == originalPreferences,
                      detail: "The fixture returns to the original module preferences after verification.")
            window.performClose(nil)
            try await Task.sleep(for: .milliseconds(180))
            try check("main-window-close", !window.isVisible,
                      detail: "The production retained management window handles a native close action.")
            let reopened = openMainWindow()
            try await Task.sleep(for: .milliseconds(180))
            try check("main-window-reopen", reopened === window && window.isVisible && singleMainWindow(),
                      detail: "After close, the production opener shows the same retained NSWindow object; its WindowServer number may change.")
            try check("single-main-window-final", singleMainWindow(), detail: "No route or module action created a second management window.")
            sidebar?.hide()
            let failures = checks.filter { ($0["passed"] as? Bool) == false }.count
            guard failures == 0 else { throw Failure("\(failures) verification checks failed; native images and separate input diagnostics were preserved.") }
            writeReceipt("PASS")
        } catch {
            // Preserve the live native state before withdrawing the panel. A
            // missing semantic workspace must remain distinguishable from a
            // failed button action or an editor that did not remount.
            if let panel = sidebar?.window, panel.isVisible {
                let editor = nativeTextEditor("quick-notes-editor", in: panel)
                let failure: [String: Any] = [
                    "error": error.localizedDescription,
                    "windowNumber": panel.windowNumber, "windowFrame": NSStringFromRect(panel.frame),
                    "visibleDomainIDs": visibleDomainIDs(in: panel).sorted(),
                    "captureActive": modules.tray.captureSessionActive,
                    "captureMode": modules.tray.captureSelection?.label ?? "none",
                    "savedCaptureMode": modules.tray.defaultCapture.label,
                    "screenCapturePreflight": CGPreflightScreenCaptureAccess(),
                    "nativeNotebookEditorVisible": editor != nil,
                    "nativeNotebookEditorFrame": editor.map {
                        NSStringFromRect(panel.convertToScreen($0.convert($0.bounds, to: nil)))
                    } ?? "unavailable",
                    "nodes": nativeAccessibilityDiagnostics(in: panel)
                ]
                if let data = try? JSONSerialization.data(withJSONObject: failure, options: [.prettyPrinted, .sortedKeys]) {
                    try? data.write(to: output.appendingPathComponent("failed-sidebar-state.json"), options: .atomic)
                }
                if let picture = try? await capture(panel, name: "failed-sidebar-state", to: output) {
                    pictures.append(picture)
                }
            }
            sidebar?.hide()
            writeReceipt("FAIL", error: error.localizedDescription)
            throw error
        }
    }

    private static let cameraID = "nearpane-domain-" + BuiltinCatalog.screenshots

    /// Verify both the live owner and the three hit areas in screen space.
    /// The covered mode is a cancel button, never a fourth control. No image
    /// or full-screen capture is requested during this configuration check.
    private static func cameraControls(_ mode: TrayCapture?, in panel: NSWindow, modules: EmbeddedModules,
                                       diagnostics output: URL, name: String, targetSide: CGFloat = 56) async throws -> Bool {
        let modes: [TrayCapture] = [.window, .region, .fullScreen]
        let cancel = "tray-capture-cancel"
        let modeIDs = modes.map { "tray-capture-mode-" + String(describing: $0) }
        let controls = mode == nil ? [cameraID] : zip(modes, modeIDs).map { $0.0 == mode ? cancel : $0.1 }
        guard try await visibleAccessibilityControls(controls, in: panel, diagnostics: output, name: name),
              modules.tray.captureSessionActive == (mode != nil), modules.tray.captureSelection == mode,
              modules.tray.defaultCapture == .window else { return false }
        let workspaces = visibleDomainFrames(in: panel)
        guard workspaces.count == 1, let tray = workspaces[BuiltinCatalog.screenshots] else { return false }
        let forbidden = Set(modeIDs + [cancel, cameraID, "tray-camera-entry", "screenshot-capture-controls",
                                      "fullscreen-capture-cancel"]).subtracting(controls)
        guard !nativeSemanticFrames(in: panel).contains(where: { row in
            forbidden.contains(row.identifier) && row.frame.map { panel.frame.intersects($0) } == true
        }) else { return false }
        let slot = mode.flatMap { captureSlotFrame($0, in: panel, targetSide: targetSide) }
            ?? (mode == nil ? nativeControlFrame(cameraID, in: panel) : nil)
        guard let slot else { return false }
        return abs(slot.width - targetSide) <= 1 && abs(slot.height - targetSide) <= 1 &&
            panel.frame.insetBy(dx: -1, dy: -1).contains(slot) && !slot.intersects(tray)
    }

    /// Inspect the actual AX frames, independently of the layout calculator.
    /// During capture the selector must expose three nonoverlapping targets.
    static func captureSlotFrame(_ mode: TrayCapture, in window: NSWindow, targetSide: CGFloat = 56) -> CGRect? {
        let modes = TrayCapture.menuCases
        let keys = modes.map { $0 == mode ? "tray-capture-cancel" : "tray-capture-mode-" + String(describing: $0) }
        let frames = keys.compactMap { nativeControlFrame($0, in: window) }
        guard frames.count == 3, let active = modes.firstIndex(of: mode),
              nativeControlFrame(cameraID, in: window) == nil,
              nativeControlFrame("tray-capture-mode-" + String(describing: mode), in: window) == nil else { return nil }
        let workspace = visibleDomainFrame(BuiltinCatalog.screenshots, in: window)
        for (index, frame) in frames.enumerated() {
            guard abs(frame.width - targetSide) <= 1, abs(frame.height - targetSide) <= 1,
                  window.frame.insetBy(dx: -1, dy: -1).contains(frame),
                  workspace?.intersects(frame) != true,
                  !frames.prefix(index).contains(where: { frame.insetBy(dx: 0.5, dy: 0.5).intersects($0) })
            else { return nil }
        }
        return frames[active]
    }

    /// Observe the real selected workspace, excluding clipped or hidden native
    /// accessibility nodes. No model selection is read or changed by these helpers.
    static func visibleDomainFrame(_ moduleID: String, in window: NSWindow) -> NSRect? {
        visibleDomainFrames(in: window)[moduleID]
    }

    static func visibleDomainIDs(in window: NSWindow) -> Set<String> {
        Set(visibleDomainFrames(in: window).keys)
    }

    // Inspect the real page. Never press a permission control or simulate a grant.
    static func permissionPageReady(in window: NSWindow) async throws -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        let identifiers = ["settings-permission-accessibility", "settings-permission-screen-capture"]
        // Give the page a render turn before AX discovery. Start with the
        // semantic tree. Scanning the whole hit-test grid on every poll can
        // starve the asynchronous system readback on a busy desktop.
        var hitTests = false
        repeat {
            try await Task.sleep(for: .milliseconds(80))
            window.contentView?.layoutSubtreeIfNeeded()
            let rows = accessibilityNodes(in: window, includeHitTests: hitTests).filter { node in
                guard node.identifier.hasPrefix("settings-permission-"),
                      let frame = accessibilityFrame(node.object) else { return false }
                return window.isVisible && frame.width > 1 && frame.height > 1 && window.frame.contains(frame)
            }
            if identifiers.allSatisfy({ id in
                rows.contains { $0.identifier == id && !$0.value.isEmpty } &&
                rows.contains { $0.identifier.hasPrefix(id + "-") && $0.role == "AXButton" && $0.enabled }
            }) { return true }
            if hitTests && ContinuousClock.now >= deadline {
                for row in rows {
                    print("PERMISSION_AX", row.identifier, row.role, "hasStatus", !row.value.isEmpty,
                          "enabled", row.enabled, "enabledKnown", row.enabledKnown)
                }
                return false
            }
            hitTests = !rows.isEmpty || ContinuousClock.now >= deadline
        } while true
    }

    private static func mountedTray(in window: NSWindow) -> NSScrollView? {
        var views = window.contentView.map { [$0] } ?? []
        while let view = views.popLast() {
            guard !view.isHiddenOrHasHiddenAncestor, view.alphaValue > 0 else { continue }
            views.append(contentsOf: view.subviews)
            guard let tray = view as? NSScrollView, tray.window === window,
                  tray.identifier?.rawValue == "nearpane-screenshot-scroll",
                  tray.documentView is NSCollectionView else { continue }
            let shown = tray.visibleRect.intersection(tray.bounds)
            if shown.width > 1 && shown.height > 1 { return tray }
        }
        return nil
    }

    /// Four distinct mounted cells must fit the actual clip view, including
    /// the first row. AppKit counts a partially cropped cell as visible.
    private static func compactTrayGeometry(in panel: NSWindow) -> (complete: Bool, detail: String) {
        guard let tray = mountedTray(in: panel), let collection = tray.documentView as? NSCollectionView
        else { return (false, "Missing native screenshot collection.") }
        let clip = tray.contentView
        let viewport = clip.visibleRect.intersection(clip.bounds)
        let tolerance = 1 / panel.backingScaleFactor
        let allowed = viewport.insetBy(dx: -tolerance, dy: -tolerance)
        var identities = Set<String>()
        var cells: [NSRect] = []
        for index in collection.indexPathsForVisibleItems() {
            guard let item = collection.item(at: index), let id = item.representedObject as? String,
                  !item.view.isHiddenOrHasHiddenAncestor, item.view.alphaValue > 0 else { continue }
            let frame = clip.convert(item.view.bounds, from: item.view)
            guard frame.intersects(viewport), frame.width > 1, frame.height > 1 else { continue }
            identities.insert(id)
            cells.append(frame)
        }
        let complete = identities.count == 4 && cells.count == 4 && cells.allSatisfy { allowed.contains($0) }
            && cells.indices.allSatisfy { i in !cells.prefix(i).contains { $0.intersects(cells[i]) } }
        return (complete, "Four full thumbnail cells in clip coordinates. Viewport \(viewport), cells \(cells).")
    }

    private static func visibleDomainFrames(in window: NSWindow) -> [String: NSRect] {
        guard window.isVisible else { return [:] }
        func visible(_ frame: NSRect?) -> Bool {
            guard let frame, frame.origin.x.isFinite, frame.origin.y.isFinite,
                  frame.width.isFinite, frame.height.isFinite else { return false }
            let shown = frame.intersection(window.frame)
            return shown.width > 1 && shown.height > 1
        }
        let rows = nativeSemanticFrames(in: window)
        let prefix = "nearpane-domain-workspace-"
        var frames: [String: NSRect] = [:]
        for row in rows where row.identifier.hasPrefix(prefix) && visible(row.frame) {
            frames[String(row.identifier.dropFirst(prefix.count))] = row.frame
        }
        // The native roster's AXScrollArea can absorb the outer SwiftUI
        // workspace marker. Its actual window/group cards remain exposed.
        // Require those visible contents even if an empty wrapper survives;
        // the function-board button is never evidence of a desktop workspace.
        let desktopCards = rows.compactMap { row -> NSRect? in
            let card = row.role == "AXButton" &&
                (row.identifier.hasPrefix("current-desktop-window:") ||
                 row.identifier.hasPrefix("native-held-group:"))
            let group = row.role == "AXGroup" &&
                (row.identifier.hasPrefix("observed-window-group:") ||
                 row.identifier.hasPrefix("current-split-view:"))
            guard card || group, let frame = row.frame, visible(frame) else { return nil }
            return frame.intersection(window.frame)
        }
        frames.removeValue(forKey: BuiltinCatalog.desktop)
        if let first = desktopCards.first {
            frames[BuiltinCatalog.desktop] = desktopCards.dropFirst().reduce(first) { $0.union($1) }
        }
        // Embedded native scroll surfaces expose their own identities; SwiftUI
        // need not retain a second AX node for the enclosing workspace marker.
        // Require the actual visible editor/lyric viewport, not a selected button.
        if frames[BuiltinCatalog.screenshots] == nil,
           let row = rows.first(where: { $0.identifier == "tray-content" && visible($0.frame) }) {
            frames[BuiltinCatalog.screenshots] = row.frame
        }
        if frames[BuiltinCatalog.screenshots] == nil, let tray = mountedTray(in: window) {
            let frame = window.convertToScreen(tray.convert(tray.visibleRect.intersection(tray.bounds), to: nil))
            if visible(frame) { frames[BuiltinCatalog.screenshots] = frame }
        }
        if frames[BuiltinCatalog.memo] == nil,
           let editor = nativeTextEditor("quick-notes-editor", in: window),
           let viewport = editor.enclosingScrollView, viewport.window === window,
           !viewport.isHiddenOrHasHiddenAncestor {
            let shown = viewport.visibleRect.intersection(viewport.bounds)
            if shown.width > 1 && shown.height > 1 {
                let frame = window.convertToScreen(viewport.convert(shown, to: nil))
                if visible(frame) { frames[BuiltinCatalog.memo] = frame }
            }
        }
        if frames[BuiltinCatalog.lyrics] == nil,
           let row = rows.first(where: {
               $0.identifier == "nearpane-lyrics-card" && $0.role == "AXScrollArea" && visible($0.frame)
           }) {
            frames[BuiltinCatalog.lyrics] = row.frame
        }
        return frames
    }

    static func waitForDomains(_ expected: Set<String>, in window: NSWindow) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < deadline {
            window.contentView?.layoutSubtreeIfNeeded()
            if visibleDomainIDs(in: window) == expected { return }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw Failure("Visible domains did not match \(expected.sorted()): \(visibleDomainIDs(in: window).sorted())")
    }

    /// Use the shipping domain buttons via observed physical CGEvents.
    /// A missing control or an inert click fails; there is no selection fallback.
    static func selectDomain(_ moduleID: String, in window: NSWindow) async throws {
        let identifier = "nearpane-domain-" + moduleID
        let alreadySelected = visibleDomainIDs(in: window) == [moduleID]
        if !alreadySelected {
            // A key outside the selector viewport remains in the accessibility
            // tree. Scroll the live responder before attempting the real click.
            for attempt in 0..<12 {
                let nodes = nativeSemanticFrames(in: window)
                let board = nodes.first { $0.identifier == "nearpane-domain-button-board" }?.frame
                let clip = (board ?? window.frame).intersection(window.frame).insetBy(dx: -1, dy: -1)
                let target = nativeControlFrame(identifier, in: window)
                if let target, clip.contains(target), target.width >= 55, target.height >= 55 { break }
                if attempt > 0, let board, let root = window.contentView {
                    let vertical = board.height > board.width
                    let point = NSPoint(x: board.midX, y: board.midY)
                    let delta: Int32 = attempt < 5 ? -116 : 116
                    if let hit = root.hitTest(root.convert(window.convertPoint(fromScreen: point), from: nil)),
                       let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                           wheel1: vertical ? delta : 0, wheel2: vertical ? 0 : delta, wheel3: 0) {
                        event.location = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
                        if let wheel = NSEvent(cgEvent: event) { hit.scrollWheel(with: wheel) }
                    }
                }
                try await Task.sleep(for: .milliseconds(180))
            }
            try await ExperienceV24Acceptance.click(identifier, in: window)
        }
        try await waitForDomains([moduleID], in: window)
    }

    static func nativeTextEditor(_ identifier: String, in window: NSWindow) -> NSTextView? {
        var pending = window.contentView.map { [$0] } ?? []
        while let view = pending.popLast() {
            if let editor = view as? NSTextView, editor.window === window,
               editor.accessibilityIdentifier() == identifier,
               editor.isEditable, !editor.isHiddenOrHasHiddenAncestor,
               editor.visibleRect.width > 1, editor.visibleRect.height > 1 { return editor }
            pending.append(contentsOf: view.subviews)
        }
        return nil
    }

    static func movePointer(to screenPoint: NSPoint) async -> Bool {
        guard let mainScreen = NSScreen.screens.first else { return false }
        let point = CGPoint(x: screenPoint.x, y: mainScreen.frame.maxY - screenPoint.y)
        guard CGWarpMouseCursorPosition(point) == .success,
              let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                  mouseCursorPosition: point, mouseButton: .left) else { return false }
        event.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(450))
        return true
    }

    private struct AccessibilityNode {
        let object: AnyObject
        var parent: Int?
        let role: String
        let identifier: String
        let label: String
        let title: String
        let value: String
        let titleElementText: String
        let enabled: Bool
        let enabledKnown: Bool
        let bridge: String
        let relation: String
    }

    private struct AccessibilityControlMatch {
        let index: Int
        let route: String
        var titleNode: Int? = nil
        var sectionNode: Int? = nil
        var roleNode: Int? = nil
        var role: String? = nil

        var diagnostic: [String: Any] {
            var value: [String: Any] = ["node": index, "route": route,
                "titleNode": titleNode ?? -1, "sectionNode": sectionNode ?? -1]
            if let roleNode, let role { value["roleNode"] = roleNode; value["role"] = role }
            return value
        }
    }

    /// SwiftUI may vend Objective-C accessibility objects without declaring the
    /// formal NSAccessibilityProtocol. Inspect public selectors as well as native
    /// view children. Public BOOL selectors need a BOOL-returning function bridge,
    /// not NSObject.perform's object-returning convention. A successful dispatch
    /// must still produce the expected product state before an input check passes.
    // Exact-ID and geometry queries need the same roles, parents, ownership
    // and enabled states, but must not fetch every editor's title and value.
    private static func accessibilityNodes(in window: NSWindow, includeHitTests: Bool = false,
                                           includeText: Bool = true, probeCenters: Bool = false) -> [AccessibilityNode] {
        var queue: [(AnyObject, Int?, String)] = [(window, nil, "window")]
        if let view = window.contentView {
            queue.append((view, nil, "contentView"))
            if includeHitTests || probeCenters {
                // Read-only native hit testing can expose SwiftUI scroll contents
                // omitted from a container's children array. EdgePanel's content
                // view is an AppKit wrapper: its inner AXGroup hosting view must
                // receive the query too. No coordinate click is dispatched.
                var views = [view]
                var hitTestRoots: [NSView] = []
                var nativeControlCenters: [NSPoint] = []
                while let candidate = views.popLast() {
                    guard candidate.window === window, !candidate.isHiddenOrHasHiddenAncestor,
                          candidate.alphaValue > 0 else { continue }
                    // Scroll areas may return only the viewport. Its document can
                    // expose virtual controls via its own hit test even with
                    // AXUnknown and an empty AXChildren. Query the visible part
                    // only; the owner, role and enabled checks still apply.
                    let isDocument = (candidate.superview as? NSClipView)?.documentView === candidate
                    if candidate === view || candidate.accessibilityRole() == .group ||
                        candidate is NSScrollView || isDocument {
                        hitTestRoots.append(candidate)
                    }
                    // A 24pt grid can miss a 20pt switch after a legitimate row
                    // reorder. Query the measured native control center as well;
                    // this only discovers its semantic AX node. Press still
                    // requires the exact identifier and real enabled state.
                    if candidate is NSControl, !candidate.isHiddenOrHasHiddenAncestor {
                        let visible = candidate.visibleRect.intersection(candidate.bounds)
                        if visible.width > 1 && visible.height > 1 {
                            nativeControlCenters.append(window.convertPoint(toScreen:
                                candidate.convert(NSPoint(x: visible.midX, y: visible.midY), to: nil)))
                        }
                    }
                    views.append(contentsOf: candidate.subviews)
                }
                let spacing: CGFloat = 24
                for root in hitTestRoots {
                    let bounds = root.visibleRect.intersection(root.bounds)
                    guard !bounds.isEmpty else { continue }
                    for point in nativeControlCenters where bounds.contains(
                        root.convert(window.convertPoint(fromScreen: point), from: nil)) {
                        if let hit = root.accessibilityHitTest(point) {
                            queue.append((hit as AnyObject, nil, "nativeControlCenterHitTest"))
                        }
                    }
                    // Module cards expose virtual siblings through the parent of
                    // a measured AppKit control. Probe those centers first for
                    // exact IDs. A miss still requires the original dense grid.
                    guard includeHitTests else { continue }
                    for y in stride(from: bounds.minY + spacing / 2, to: bounds.maxY, by: spacing) {
                        for x in stride(from: bounds.minX + spacing / 2, to: bounds.maxX, by: spacing) {
                            let point = window.convertPoint(toScreen: root.convert(NSPoint(x: x, y: y), to: nil))
                            if let hit = root.accessibilityHitTest(point) {
                                queue.append((hit as AnyObject, nil, "accessibilityHitTest"))
                            }
                        }
                    }
                }
            }
        }
        var visited = Set<ObjectIdentifier>()
        var result: [AccessibilityNode] = []
        while let (object, parent, relation) = queue.popLast(), visited.count < 2_400 {
            // A hit-test grid may return the same control at hundreds of points.
            // Only accepted nodes enter visited. Keep the full ownership check
            // on every new node, including cells and sheet descendants.
            let identity = ObjectIdentifier(object)
            guard !visited.contains(identity), accessibilityObject(object, belongsTo: window) else { continue }
            visited.insert(identity)
            let node = object as? any NSAccessibilityProtocol
            let role = node?.accessibilityRole()?.rawValue
                ?? objectValue(object, "accessibilityRole") as? String
                ?? legacyValue(object, "AXRole") as? String ?? ""
            let identifier = node?.accessibilityIdentifier()
                ?? objectValue(object, "accessibilityIdentifier") as? String
                ?? legacyValue(object, "AXIdentifier") as? String ?? ""
            let label = includeText ? accessibilityText(object, selector: "accessibilityLabel", legacy: "AXDescription") : ""
            let title = includeText ? accessibilityText(object, selector: "accessibilityTitle", legacy: "AXTitle") : ""
            let value = includeText ? accessibilityText(object, selector: "accessibilityValue", legacy: "AXValue") : ""
            let titleElement = includeText ? (node?.accessibilityTitleUIElement()
                ?? objectValue(object, "accessibilityTitleUIElement") ?? legacyValue(object, "AXTitleUIElement")) : nil
            let titleElementText = titleElement.map { element in
                [accessibilityText(element as AnyObject, selector: "accessibilityLabel", legacy: "AXDescription"),
                 accessibilityText(element as AnyObject, selector: "accessibilityTitle", legacy: "AXTitle"),
                 accessibilityText(element as AnyObject, selector: "accessibilityValue", legacy: "AXValue")]
                    .first(where: { !$0.isEmpty }) ?? ""
            } ?? ""
            let enabled = node?.isAccessibilityEnabled()
                ?? booleanValue(object, "isAccessibilityEnabled")
                ?? legacyValue(object, "AXEnabled") as? Bool
            let index = result.count
            result.append(.init(object: object, parent: parent, role: role, identifier: identifier,
                                label: label, title: title, value: value, titleElementText: titleElementText,
                                enabled: enabled ?? false, enabledKnown: enabled != nil,
                                bridge: node != nil ? "NSAccessibilityProtocol" : "public selectors with typed BOOL bridge",
                                relation: relation))
            if let view = object as? NSView {
                queue.append(contentsOf: view.subviews.map { ($0, index, "NSView.subviews") })
            }
            if let button = object as? NSButton, let cell = button.cell, cell.controlView === button {
                queue.append((cell, index, "NSControl.cell"))
            }
            // These are complementary public AX relationships, not fallbacks:
            // a scroll area may have children=[] but nonempty contents.
            for (selector, legacy) in [
                ("accessibilityChildren", "AXChildren"),
                ("accessibilityContents", "AXContents"),
                ("accessibilityVisibleChildren", "AXVisibleChildren"),
                ("accessibilityChildrenInNavigationOrder", "AXChildrenInNavigationOrder")
            ] {
                let children = objectValue(object, selector) as? [Any]
                    ?? legacyValue(object, legacy) as? [Any] ?? []
                queue.append(contentsOf: children.map { ($0 as AnyObject, index, selector) })
            }
            if relation == "accessibilityHitTest" || relation == "nativeControlCenterHitTest" || relation == "accessibilityParent" {
                if let nativeParent = objectValue(object, "accessibilityParent") {
                    queue.append((nativeParent as AnyObject, nil, "accessibilityParent"))
                }
            }
        }
        // Prefer the platform's semantic parent when an element was reached by
        // hit testing or through more than one public child relationship.
        let indices = Dictionary(uniqueKeysWithValues: result.enumerated().map {
            (ObjectIdentifier($0.element.object), $0.offset)
        })
        for index in result.indices {
            if let nativeParent = objectValue(result[index].object, "accessibilityParent"),
               let parentIndex = indices[ObjectIdentifier(nativeParent as AnyObject)], parentIndex != index {
                result[index].parent = parentIndex
            }
        }
        return result
    }

    private static func accessibilityObject(_ object: AnyObject, belongsTo window: NSWindow) -> Bool {
        // Never climb from the target panel into NSApplication and then collect
        // an unrelated main window's controls or the application's menu bar.
        if object is NSApplication { return false }
        if let owner = object as? NSWindow { return owner === window }
        if let view = object as? NSView { return view.window === window }
        // AXWindow can name the document window for a sheet descendant. A
        // button cell belongs to the actual control, not to the document.
        if let cell = object as? NSButtonCell, let button = cell.controlView as? NSButton,
           button.cell === cell {
            return button.window === window
        }
        if let owner = objectValue(object, "accessibilityWindow") {
            if (owner as AnyObject) === window { return true }
            guard let document = window.sheetParent, document.attachedSheet === window,
                  (owner as AnyObject) === document else { return false }
            // Accept a semantic child only with an unbroken, sheet-specific
            // ownership path. A matching frame or document alone is insufficient.
            if let top = objectValue(object, "accessibilityTopLevelUIElement"), (top as AnyObject) === window {
                return true
            }
            var cursor = object
            var seen = Set<ObjectIdentifier>()
            while seen.insert(ObjectIdentifier(cursor)).inserted, seen.count < 64,
                  let parent = objectValue(cursor, "accessibilityParent") {
                if let view = parent as? NSView { return view.window === window }
                if let owner = parent as? NSWindow { return owner === window }
                if parent is NSApplication { return false }
                cursor = parent as AnyObject
            }
            return false
        }
        // Some semantic nodes omit accessibilityWindow. They are accepted only
        // when reached from the already bounded target tree or its native hit test.
        return true
    }

    private static func booleanValue(_ value: AnyObject, _ name: String) -> Bool? {
        guard let object = value as? NSObject else { return nil }
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector) else { return nil }
        typealias BooleanMethod = @convention(c) (AnyObject, Selector) -> Bool
        let implementation: IMP = object.method(for: selector)
        let method = unsafeBitCast(implementation, to: BooleanMethod.self)
        return method(object, selector)
    }

    private static func accessibilityFrame(_ value: AnyObject) -> NSRect? {
        if let node = value as? any NSAccessibilityProtocol { return node.accessibilityFrame() }
        guard let object = value as? NSObject else { return nil }
        let selector = NSSelectorFromString("accessibilityFrame")
        guard object.responds(to: selector) else { return nil }
        typealias FrameMethod = @convention(c) (AnyObject, Selector) -> NSRect
        let method = unsafeBitCast(object.method(for: selector), to: FrameMethod.self)
        return method(object, selector)
    }

    static func containsAccessibilityIdentifier(_ identifier: String, in window: NSWindow) -> Bool {
        // An exact positive in the window tree is sufficient for an existence
        // query. Absence still requires probing every virtual scroll child.
        if accessibilityNodes(in: window, includeText: false).contains(where: { $0.identifier == identifier }) { return true }
        return accessibilityNodes(in: window, includeHitTests: true, includeText: false).contains { $0.identifier == identifier }
    }

    // One synchronous observation for related presence/absence assertions.
    // Keep both discovery routes: the hit grid can expose virtual controls
    // but also change traversal order before the node cap. Never use the
    // 300-row diagnostic excerpt to assert that a control is absent.
    static func nativeIdentifierSnapshot(in window: NSWindow, includeDiagnostics: Bool = false)
        -> (ids: Set<String>, diagnostics: [[String: Any]]) {
        let semantic = accessibilityNodes(in: window, includeText: false)
        let complete = accessibilityNodes(in: window, includeHitTests: true, includeText: includeDiagnostics)
        let ids = Set(semantic.map(\.identifier)).union(complete.map(\.identifier))
        return (ids, includeDiagnostics ? diagnosticRows(complete) : [])
    }

    /// Form's in-process tree can put a title in a section but its AppKit control
    /// directly in the scroll area. The last route requires the exact visible
    /// title, its semantic section, and one role-matching control in the same
    /// measured row. It never uses a control index or a fixed screen coordinate.
    private static func matchingControlNodes(_ identifier: String, named titles: [String], roles: Set<String>,
                                             rows: [AccessibilityNode], in window: NSWindow) -> [AccessibilityControlMatch] {
        var exact: [Int: AccessibilityControlMatch] = [:]
        for index in rows.indices where rows[index].identifier == identifier {
            // AppKit can expose the button view's identifier/action but the
            // owned NSButtonCell's role. Both modern and legacy view getters
            // may be AXUnknown. Prove the public ownership relation; matching
            // frames or accepting an arbitrary AXUnknown view is insufficient.
            // Keep the view as the action target: the cell can return false
            // after sending the action, bypassing the view's acceptance result.
            if rows[index].role == "AXUnknown", let button = rows[index].object as? NSButton,
               button.window === window, !button.isHiddenOrHasHiddenAncestor,
               let cell = button.cell as? NSButtonCell, cell.controlView === button,
               let cellIndex = rows.firstIndex(where: { $0.object === cell }), roles.contains(rows[cellIndex].role) {
                exact[index] = .init(index: index, route: "identifier-owned-button-cell",
                    roleNode: cellIndex, role: rows[cellIndex].role)
                continue
            }
            var candidate: Int? = index
            var depth = 0
            while let current = candidate, !roles.contains(rows[current].role), depth < 8 {
                candidate = rows[current].parent; depth += 1
            }
            if let candidate, roles.contains(rows[candidate].role) {
                exact[candidate] = .init(index: candidate, route: "identifier")
            }
        }
        if !exact.isEmpty { return exact.keys.sorted().compactMap { exact[$0] } }
        let names = Set(titles.filter { !$0.isEmpty })
        guard !names.isEmpty else { return [] }
        let named = rows.indices.filter { index in
            let row = rows[index]
            return roles.contains(row.role)
                && !names.isDisjoint(with: [row.label, row.title, row.titleElementText])
        }
        if named.count == 1 { return [.init(index: named[0], route: "public-control-title")] }
        guard named.isEmpty, window.isVisible else { return [] }

        func visibleFrame(_ index: Int) -> NSRect? {
            if let view = rows[index].object as? NSView, view.isHiddenOrHasHiddenAncestor { return nil }
            guard let frame = accessibilityFrame(rows[index].object),
                  frame.origin.x.isFinite, frame.origin.y.isFinite, frame.width.isFinite, frame.height.isFinite,
                  frame.width > 1, frame.height > 1, window.frame.contains(frame) else { return nil }
            return frame
        }
        let labels = rows.indices.filter { index in
            let row = rows[index]
            return row.role == "AXStaticText" && visibleFrame(index) != nil
                && !names.isDisjoint(with: [row.label, row.title, row.value])
        }
        guard labels.count == 1, let titleIndex = labels.first,
              let titleFrame = visibleFrame(titleIndex) else { return [] }
        var section = rows[titleIndex].parent
        var depth = 0
        while let current = section, rows[current].role != "AXGroup", depth < 8 {
            section = rows[current].parent; depth += 1
        }
        guard let section, rows[section].role == "AXGroup", !(rows[section].object is NSView),
              let sectionFrame = visibleFrame(section), sectionFrame.contains(titleFrame) else { return [] }
        let rowControls = rows.indices.filter { index in
            guard roles.contains(rows[index].role), let frame = visibleFrame(index),
                  sectionFrame.contains(frame), frame.minX >= titleFrame.maxX else { return false }
            return min(frame.maxY, titleFrame.maxY) > max(frame.minY, titleFrame.minY)
        }
        guard rowControls.count == 1 else { return [] }
        return [.init(index: rowControls[0], route: "form-section-title-row", titleNode: titleIndex, sectionNode: section)]
    }

    /// For timed, read-only navigation use the window's own AX tree first.
    /// A 24 pt grid over every group can block the main actor during rendering.
    /// Only an exact identifier, compatible role and visible frame can succeed
    /// here. Action discovery and the full diagnostics still use the grid.
    static func hasVisibleSettingsControl(_ identifier: String, named titles: [String],
                                          roles: Set<String>, in window: NSWindow) -> Bool {
        guard window.isVisible else { return false }
        let rows = accessibilityNodes(in: window, includeText: false)
        let direct = matchingControlNodes(identifier, named: [], roles: roles, rows: rows, in: window)
        if direct.count == 1, let match = direct.first,
           let frame = accessibilityFrame(rows[match.index].object),
           frame.width > 1, frame.height > 1, window.frame.contains(frame) {
            return true
        }
        return nativeControlObservations(identifier, named: titles, roles: roles, in: window)
            .contains { $0["visible"] as? Bool == true }
    }

    static func nativeControlObservations(_ identifier: String, named titles: [String], roles: Set<String>,
                                           in window: NSWindow) -> [[String: Any]] {
        let rows = accessibilityNodes(in: window, includeHitTests: true)
        return matchingControlNodes(identifier, named: titles, roles: roles, rows: rows, in: window).map { match in
            let row = rows[match.index]
            let semantic = rows[match.roleNode ?? match.index]
            let frame = accessibilityFrame(row.object)
            var value = match.diagnostic
            value["role"] = semantic.role
            if match.roleNode != nil { value["nativeRole"] = row.role }
            value["enabled"] = row.enabled && semantic.enabled
            value["frame"] = frame.map(NSStringFromRect) ?? "unavailable"
            value["visible"] = frame.map { window.isVisible && $0.width > 1 && $0.height > 1 && window.frame.contains($0) } ?? false
            value["titleFrame"] = match.titleNode.flatMap { accessibilityFrame(rows[$0].object) }.map(NSStringFromRect) ?? "unavailable"
            value["sectionFrame"] = match.sectionNode.flatMap { accessibilityFrame(rows[$0].object) }.map(NSStringFromRect) ?? "unavailable"
            return value
        }
    }

    static func nativeAccessibilityDiagnostics(in window: NSWindow, includeHitTests: Bool = true) -> [[String: Any]] {
        diagnosticRows(accessibilityNodes(in: window, includeHitTests: includeHitTests))
    }

    private static func diagnosticRows(_ rows: [AccessibilityNode]) -> [[String: Any]] {
        rows.prefix(300).enumerated().map { index, row in
            ["node": index, "parent": row.parent ?? -1, "relation": row.relation,
             "identifier": row.identifier, "role": row.role, "label": row.label,
             "title": row.title, "value": row.value, "titleElementText": row.titleElementText,
             "class": String(describing: type(of: row.object)),
             "frame": accessibilityFrame(row.object).map(NSStringFromRect) ?? "unavailable"]
        }
    }

    /// Read module/container frames through the same bounded native AX discovery
    /// used for controls. SwiftUI can omit these nodes from its children arrays;
    /// hit tests and semantic parents discover them without performing an action.
    /// The caller must still prove visibility with the actual WindowServer image.
    static func nativeSemanticFrames(in window: NSWindow) -> [(identifier: String, role: String, frame: NSRect?)] {
        guard window.isVisible else { return [] }
        return accessibilityNodes(in: window, includeHitTests: true, includeText: false).compactMap { row in
            guard !row.identifier.isEmpty else { return nil }
            if let view = row.object as? NSView, view.isHiddenOrHasHiddenAncestor { return nil }
            return (row.identifier, row.role, accessibilityFrame(row.object))
        }
    }

    /// Read the frame of the actual semantic control reached from this window's
    /// accessibility tree. No layout, scroll or model state is changed here.
    static func nativeControlFrame(_ identifier: String, in window: NSWindow, named titles: [String] = [],
                                   roles: Set<String> = ["AXButton", "AXCheckBox", "AXRadioButton", "AXSwitch"]) -> NSRect? {
        // Mouse delivery rechecks live geometry inside AppKit's event monitor.
        // Do not scan a whole display on every event when the unique control
        // already exists in the window tree. Virtual rows still need hit tests.
        for hitTests in [false, true] {
            if !hitTests && !titles.isEmpty { continue }
            let rows = accessibilityNodes(in: window, includeHitTests: hitTests, includeText: !titles.isEmpty,
                probeCenters: !hitTests && identifier.hasPrefix("module-"))
            let matches = matchingControlNodes(identifier, named: titles, roles: roles, rows: rows, in: window)
            if !hitTests && matches.count != 1 { continue }
            for match in matches {
                let candidate = match.index
                guard rows[candidate].enabled,
                      let frame = accessibilityFrame(rows[candidate].object),
                      frame.origin.x.isFinite, frame.origin.y.isFinite,
                      frame.width.isFinite, frame.height.isFinite, frame.width > 1, frame.height > 1 else { continue }
                return frame
            }
        }
        return nil
    }

    /// Inspect the actual semantic button frames; this never moves a control or
    /// treats an offscreen accessibility node as a visible interaction target.
    static func visibleAccessibilityControls(_ identifiers: [String], in window: NSWindow,
                                             diagnostics output: URL, name: String) async throws -> Bool {
        let interactive = Set(["AXButton", "AXCheckBox", "AXRadioButton", "AXSwitch"])
        var observations: [[String: Any]] = []
        var passed = false
        for _ in 0..<20 {
            window.contentView?.layoutSubtreeIfNeeded()
            let rows = accessibilityNodes(in: window, includeHitTests: true)
            observations = identifiers.map { identifier in
                var result: [String: Any] = ["identifier": identifier, "present": false, "passed": false]
                for (index, row) in rows.enumerated() where row.identifier == identifier {
                    var candidate: Int? = index
                    var depth = 0
                    while let current = candidate, !interactive.contains(rows[current].role), depth < 8 {
                        candidate = rows[current].parent; depth += 1
                    }
                    guard let candidate, interactive.contains(rows[candidate].role) else { continue }
                    let target = rows[candidate]
                    guard let frame = accessibilityFrame(target.object) else { continue }
                    let valid = frame.origin.x.isFinite && frame.origin.y.isFinite && frame.width.isFinite && frame.height.isFinite
                    let shown = valid && window.isVisible && target.enabled && frame.width > 1 && frame.height > 1 &&
                        window.frame.insetBy(dx: -1, dy: -1).contains(frame)
                    result = ["identifier": identifier, "present": true, "role": target.role,
                        "enabled": target.enabled, "screenFrame": NSStringFromRect(frame), "passed": shown]
                    if shown { break }
                }
                return result
            }
            passed = observations.allSatisfy { $0["passed"] as? Bool == true }
            if passed { break }
            try await Task.sleep(for: .milliseconds(80))
        }
        let diagnostic: [String: Any] = ["passed": passed, "controls": observations,
            "windowNumber": window.windowNumber, "windowFrame": NSStringFromRect(window.frame),
            "evidenceKind": "Public native accessibility control frames within the visible production window",
            "frameOverride": false]
        try JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent(name + ".json"), options: .atomic)
        return passed
    }

    static func clickContentCenter(in window: NSWindow, diagnostics output: URL, name: String) async throws -> Bool {
        guard window.isVisible, let content = window.contentView else { return false }
        let visible = content.visibleRect.intersection(content.bounds)
        guard visible.width > 1, visible.height > 1 else { return false }
        let point = content.convert(NSPoint(x: visible.midX, y: visible.midY), to: nil)
        window.orderFront(nil)
        let moved = await movePointer(to: window.convertPoint(toScreen: point))
        var received = false
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated { if event.window === window { received = true } }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        try await Task.sleep(for: .milliseconds(180))
        let diagnostic: [String: Any] = ["passed": moved && received, "nativeMouseDownObserved": received,
            "windowNumber": window.windowNumber, "windowPoint": NSStringFromPoint(point),
            "evidenceKind": "Real pointer movement and AppKit mouse dispatch into the existing main window"]
        try JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent(name + ".json"), options: .atomic)
        return moved && received
    }

    private static func objectValue(_ value: AnyObject, _ name: String) -> Any? {
        guard let object = value as? NSObject else { return nil }
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector)?.takeUnretainedValue()
    }

    private static func accessibilityText(_ object: AnyObject, selector: String, legacy: String) -> String {
        func read(_ raw: Any?) -> String? {
            let text = raw as? String ?? (raw as? NSAttributedString)?.string ?? (raw as? NSNumber)?.stringValue ?? ""
            return text.isEmpty ? nil : String(text.prefix(200))
        }
        return read(objectValue(object, selector)) ?? read(legacyValue(object, legacy)) ?? ""
    }

    private static func legacyValue(_ value: AnyObject, _ attribute: String) -> Any? {
        guard let object = value as? NSObject else { return nil }
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector, with: attribute)?.takeUnretainedValue()
    }

    static func press(_ identifier: String, in window: NSWindow, diagnostics output: URL,
                      named titles: [String] = [], roles: Set<String> = []) async throws -> Bool {
        var rows: [AccessibilityNode] = []
        var actions: [[String: Any]] = []
        var dispatched = false
        var invokedOwnedButton = false
        var includeHitTests = false
        let interactive: Set<String> = roles.isEmpty
            ? ["AXButton", "AXCheckBox", "AXRadioButton", "AXSwitch", "AXMenuItem"] : roles
        for attempt in 0..<20 {
            window.contentView?.layoutSubtreeIfNeeded()
            // NSViewRepresentable may expose its native view with the right ID
            // but AXUnknown while the actionable semantic node is discoverable
            // only through native hit testing. An ID alone is not a resolved
            // control; retain the exact role, window and enabled checks below.
            if attempt > 0 && matchingControlNodes(identifier, named: titles,
                roles: interactive, rows: rows, in: window).isEmpty { includeHitTests = true }
            rows = accessibilityNodes(in: window, includeHitTests: includeHitTests)
            var attempted = Set<ObjectIdentifier>()
            for match in matchingControlNodes(identifier, named: titles, roles: interactive, rows: rows, in: window) {
                let candidate = match.index
                let target = rows[candidate]
                let semantic = rows[match.roleNode ?? candidate]
                guard attempted.insert(ObjectIdentifier(target.object)).inserted else { continue }
                if !titles.isEmpty {
                    guard let frame = accessibilityFrame(target.object), frame.width > 1, frame.height > 1,
                          window.isVisible, window.frame.contains(frame) else { continue }
                }
                guard target.enabled && semantic.enabled else {
                    if attempt == 0 {
                        actions.append(["pressedNode": candidate, "match": match.diagnostic, "role": target.role,
                                        "identifier": target.identifier, "enabled": target.enabled, "enabledKnown": target.enabledKnown,
                                        "method": "native enabled state is false or unavailable", "returned": false])
                    }
                    continue
                }
                let result: Bool
                let method: String
                if let node = target.object as? any NSAccessibilityProtocol {
                    result = node.accessibilityPerformPress(); method = "NSAccessibilityProtocol.accessibilityPerformPress"
                    invokedOwnedButton = match.roleNode != nil
                } else if let pressed = booleanValue(target.object, "accessibilityPerformPress") {
                    result = pressed; method = "public accessibilityPerformPress selector via typed BOOL IMP"
                } else {
                    result = false; method = "typed accessibility press unavailable"
                }
                actions.append(["attempt": attempt, "pressedNode": candidate, "match": match.diagnostic,
                                "role": target.role, "identifier": target.identifier,
                                "label": target.label, "title": target.title, "titleElementText": target.titleElementText,
                                "method": method, "returned": result])
                if result { dispatched = true; break }
                if invokedOwnedButton { break }
            }
            if dispatched || invokedOwnedButton { try await Task.sleep(for: .milliseconds(180)); break }
            try await Task.sleep(for: .milliseconds(100))
        }
        try writeAccessibilityDiagnostics(identifier, rows: rows, actions: actions, dispatched: dispatched, in: window, to: output,
                                          titles: titles, roles: roles)
        return dispatched
    }

    enum SettingsAction: String {
        case press = "accessibilityPerformPress"
        case increment = "accessibilityPerformIncrement"
    }

    struct SettingsActionObservation {
        let invoked: Bool
        let reportedSuccess: Bool?
        let expectedBeforeAction: Bool
        let observedExpectedResult: Bool
        let actionDurationMilliseconds: Double?
        let resultLatencyMilliseconds: Double?

        var passed: Bool { invoked && !expectedBeforeAction && observedExpectedResult }
        var diagnostic: [String: Any] {
            var value: [String: Any] = ["actionDispatched": invoked, "actionInvoked": invoked,
                "actionInvocationCount": invoked ? 1 : 0, "expectedBeforeAction": expectedBeforeAction,
                "observedExpectedResult": observedExpectedResult]
            if let reportedSuccess { value["actionReportedSuccess"] = reportedSuccess }
            else { value["actionReportedSuccess"] = NSNull() }
            if let actionDurationMilliseconds { value["actionDurationMilliseconds"] = actionDurationMilliseconds }
            if let resultLatencyMilliseconds { value["resultLatencyMilliseconds"] = resultLatencyMilliseconds }
            return value
        }
    }

    /// SwiftUI's native controls can return false after performing the public
    /// action. Wait for an eligible target, invoke once, then observe the real
    /// state transition. A false return must never cause another toggle/increment.
    /// The existing workbench press helper retains its original behavior.
    static func performSettingsAction(_ identifier: String, in window: NSWindow, diagnostics output: URL,
                                      named titles: [String] = [], roles requestedRoles: Set<String> = [],
                                      action: SettingsAction = .press,
                                      expecting expected: () -> Bool) async throws -> SettingsActionObservation {
        let roles: Set<String> = !requestedRoles.isEmpty ? requestedRoles
            : action == .increment ? ["AXSlider"] : ["AXButton", "AXCheckBox", "AXRadioButton", "AXSwitch", "AXMenuItem"]
        var rows: [AccessibilityNode] = []
        var actions: [[String: Any]] = []
        var invoked = false
        var reported: Bool?
        var before = expected()
        var actionStarted: TimeInterval?
        var actionDuration: Double?
        for attempt in 0..<20 {
            window.contentView?.layoutSubtreeIfNeeded()
            // Reuse the semantic tree when the unique, visible target has an
            // exact ID. Resolve virtual rows and label aliases via hit testing.
            // Named controls always require the complete scan. Don't build
            // an unused semantic tree before it.
            rows = accessibilityNodes(in: window, includeHitTests: !titles.isEmpty,
                probeCenters: titles.isEmpty && identifier.hasPrefix("module-"))
            var matches = matchingControlNodes(identifier, named: titles, roles: roles, rows: rows, in: window)
            if titles.isEmpty, matches.count != 1 || rows[matches[0].index].identifier != identifier ||
                accessibilityFrame(rows[matches[0].index].object).map({ window.frame.contains($0) }) != true {
                rows = accessibilityNodes(in: window, includeHitTests: true)
                matches = matchingControlNodes(identifier, named: titles, roles: roles, rows: rows, in: window)
            }
            if matches.count == 1, let match = matches.first,
               rows[match.index].enabled, rows[match.roleNode ?? match.index].enabled,
               let frame = accessibilityFrame(rows[match.index].object),
               window.isVisible, frame.width > 1, frame.height > 1, window.frame.contains(frame) {
                let target = rows[match.index]
                before = expected()
                guard !before else { break }
                let method: String
                let started = ProcessInfo.processInfo.systemUptime
                if let node = target.object as? any NSAccessibilityProtocol {
                    switch action {
                    case .press: reported = node.accessibilityPerformPress()
                    case .increment: reported = node.accessibilityPerformIncrement()
                    }
                    method = "NSAccessibilityProtocol." + action.rawValue
                } else {
                    reported = booleanValue(target.object, action.rawValue)
                    method = "public " + action.rawValue + " selector via typed BOOL IMP"
                }
                if let reported {
                    invoked = true
                    actionStarted = started
                    actionDuration = (ProcessInfo.processInfo.systemUptime - started) * 1000
                    actions.append(["attempt": attempt, "actedNode": match.index, "match": match.diagnostic,
                        "role": target.role, "class": String(reflecting: Swift.type(of: target.object)),
                        "valueBefore": target.value, "expectedBeforeAction": before,
                        "method": method, "invoked": true, "returned": reported])
                    break
                }
            }
            if attempt < 19 { try await Task.sleep(for: .milliseconds(100)) }
        }
        // The first post-action check must yield to AppKit. An immediate AX
        // scan blocks the render and its result would be overwritten below.
        var observed = invoked ? false : expected()
        if invoked {
            for _ in 0..<20 {
                try await Task.sleep(for: .milliseconds(50))
                observed = expected()
                if observed { break }
            }
        }
        let observation = SettingsActionObservation(invoked: invoked, reportedSuccess: reported,
            expectedBeforeAction: before, observedExpectedResult: observed,
            actionDurationMilliseconds: actionDuration,
            resultLatencyMilliseconds: actionStarted.map { (ProcessInfo.processInfo.systemUptime - $0) * 1000 })
        try writeAccessibilityDiagnostics(identifier, rows: rows, actions: actions, dispatched: invoked,
            in: window, to: output, titles: titles, roles: roles, observation: observation)
        return observation
    }

    private static func writeAccessibilityDiagnostics(_ identifier: String, rows: [AccessibilityNode],
                                                     actions: [[String: Any]], dispatched: Bool,
                                                     in window: NSWindow, to output: URL,
                                                     titles: [String] = [], roles: Set<String> = [],
                                                     observation: SettingsActionObservation? = nil) throws {
        var dump: [String: Any] = [
            "identifier": identifier, "actionDispatched": dispatched, "actions": actions,
            "requestedTitles": titles, "requestedRoles": roles.sorted(),
            "resolvedControls": matchingControlNodes(identifier, named: titles,
                roles: roles.isEmpty ? ["AXButton", "AXCheckBox", "AXRadioButton", "AXSwitch", "AXMenuItem"] : roles,
                rows: rows, in: window).map(\.diagnostic),
            "windowNumber": window.windowNumber, "windowVisible": window.isVisible, "targetWindowScoped": true,
            "nodeCount": rows.count, "truncated": rows.count > 400,
            "matchingNodes": rows.enumerated().filter { $0.element.identifier == identifier }.map { $0.offset },
            "nodes": rows.prefix(400).enumerated().map { index, row -> [String: Any] in
                ["node": index, "parent": row.parent ?? -1,
                 "class": String(reflecting: Swift.type(of: row.object)), "bridge": row.bridge, "relation": row.relation,
                 "role": row.role, "identifier": row.identifier, "label": row.label,
                 "frame": accessibilityFrame(row.object).map(NSStringFromRect) ?? "unavailable",
                 "title": row.title, "value": row.value, "titleElementText": row.titleElementText,
                 "enabled": row.enabled, "enabledKnown": row.enabledKnown,
                 "availablePublicSelectors": ["isAccessibilityEnabled", "accessibilityPerformPress", "accessibilityChildren",
                    "accessibilityContents", "accessibilityVisibleChildren", "accessibilityChildrenInNavigationOrder", "accessibilityParent", "accessibilityWindow",
                    "accessibilityTitle", "accessibilityValue", "accessibilityTitleUIElement", "accessibilityPerformIncrement"]
                    .filter { (row.object as? NSObject)?.responds(to: NSSelectorFromString($0)) == true }]
            }
        ]
        if let observation { dump.merge(observation.diagnostic) { _, new in new } }
        let data = try JSONSerialization.data(withJSONObject: dump, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: output.appendingPathComponent("ax-" + identifier + ".json"), options: .atomic)
    }

    /// Native text-system input after an AppKit mouse event reaches the shipping
    /// NSTextView. A missing editor or unsuccessful focus cannot fall back to a
    /// model write and still count as an interaction pass.
    static func replaceText(_ text: String, identifier: String, in window: NSWindow,
                            diagnostics output: URL, receipt: String? = nil) async throws -> Bool {
        let inputReceipt = output.appendingPathComponent("input-" + (receipt ?? identifier) + ".json")
        var editor: NSTextView?
        for _ in 0..<20 {
            window.contentView?.layoutSubtreeIfNeeded()
            var pending = window.contentView.map { [$0] } ?? []
            while let view = pending.popLast() {
                if let candidate = view as? NSTextView, candidate.isEditable,
                   candidate.accessibilityIdentifier() == identifier || candidate.identifier?.rawValue == identifier {
                    editor = candidate
                    break
                }
                pending.append(contentsOf: view.subviews)
            }
            if editor != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        var diagnostic: [String: Any] = ["identifier": identifier,
            "evidenceKind": "Quartz physical mouse event and NSTextInputClient.insertText",
            "windowNumber": window.windowNumber, "editorFound": editor != nil, "keyBeforeClick": window.isKeyWindow,
            "directModelWrite": false]
        guard let editor else {
            let bytes = try JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
            try bytes.write(to: inputReceipt, options: .atomic)
            return false
        }
        let visible = editor.visibleRect.intersection(editor.bounds)
        let windowPoint = editor.convert(NSPoint(x: visible.midX, y: visible.midY), to: nil)
        let screenPoint = window.convertPoint(toScreen: windowPoint)
        let quartzPoint = CGPoint(x: screenPoint.x,
                                  y: (NSScreen.screens.first?.frame.maxY ?? 0) - screenPoint.y)
        let shown = window.isVisible && !editor.isHiddenOrHasHiddenAncestor && visible.width > 1 && visible.height > 1
        diagnostic["nativeEditorVisible"] = shown
        diagnostic["windowPoint"] = NSStringFromPoint(windowPoint)
        diagnostic["screenPoint"] = NSStringFromPoint(screenPoint)
        diagnostic["quartzPoint"] = NSStringFromPoint(NSPoint(x: quartzPoint.x, y: quartzPoint.y))
        guard let witness = editor as? any NotebookNativeMouseWitness else {
            diagnostic["mouseWitnessAvailable"] = false
            let bytes = try JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
            try bytes.write(to: inputReceipt, options: .atomic)
            return false
        }
        let mouseDownBefore = witness.notebookMouseDownCount
        diagnostic["mouseWitnessAvailable"] = true
        func post(_ type: CGEventType) -> Bool {
            guard let event = CGEvent(mouseEventSource: nil, mouseType: type,
                                      mouseCursorPosition: quartzPoint, mouseButton: .left) else { return false }
            event.post(tap: CGEventTapLocation.cghidEventTap)
            return true
        }
        var pressed = false
        defer { if pressed { _ = post(.leftMouseUp) } }
        var delivered = false
        if shown {
            window.orderFront(nil)
            guard await movePointer(to: screenPoint) else {
                diagnostic["pointerReachedEditor"] = false
                let bytes = try JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
                try bytes.write(to: inputReceipt, options: .atomic)
                return false
            }
            diagnostic["pointerReachedEditor"] = true
            try await Task.sleep(for: .milliseconds(60))
            guard window.isOnActiveSpace, editor.window === window,
                  !CGEventSource.buttonState(.combinedSessionState, button: .left),
                  NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0) == window.windowNumber,
                  hypot(NSEvent.mouseLocation.x - screenPoint.x, NSEvent.mouseLocation.y - screenPoint.y) <= 1
            else { throw Failure("Editor lost input ownership before mouse-down: " + identifier) }
            guard post(.leftMouseDown) else { throw Failure("Could not post a physical mouse-down to " + identifier) }
            pressed = true
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while ContinuousClock.now < deadline {
                delivered = witness.notebookMouseDownCount > mouseDownBefore
                if delivered { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            guard post(.leftMouseUp) else { throw Failure("Could not release the physical mouse button for " + identifier) }
            pressed = false
            let releaseDeadline = ContinuousClock.now.advanced(by: .seconds(1))
            while CGEventSource.buttonState(.combinedSessionState, button: .left),
                  ContinuousClock.now < releaseDeadline {
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        let focused = window.firstResponder === editor
        diagnostic["editorFocusedAfterMouseDispatch"] = focused
        diagnostic["nativeMouseDownHitEditor"] = delivered
        diagnostic["actualNotebookMouseDownObserved"] = witness.notebookMouseDownCount > mouseDownBefore
        diagnostic["windowKeyAfterMouseDispatch"] = window.isKeyWindow
        diagnostic["editorFrame"] = NSStringFromRect(editor.frame)
        diagnostic["editorVisibleRect"] = NSStringFromRect(visible)
        diagnostic["clickPoint"] = NSStringFromPoint(windowPoint)
        if shown && focused && delivered {
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            try await Task.sleep(for: .milliseconds(180))
        }
        let succeeded = shown && focused && delivered && editor.string == text
        diagnostic["nativeTextMatches"] = editor.string == text
        diagnostic["passed"] = succeeded
        let bytes = try JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
        try bytes.write(to: inputReceipt, options: .atomic)
        return succeeded
    }

    @MainActor private final class ContextMenuProbe: NSObject {
        var mouseDownHitEditor = false
        var menus: [NSMenu] = []
        var items: [[String: Any]] = []
        var invokedMenu: NSMenu?
        var invokedTitle: String?
        var invokedAction: String?
        var actionNotificationObserved = false
        var finished = false

        // NSMenu posts these synchronously from its main-thread tracking loop.
        // Selector delivery keeps the native menu and item on that same actor;
        // a Sendable NotificationCenter block would cross an isolation boundary.
        @objc func menuDidBeginTracking(_ notification: Notification) {
            guard mouseDownHitEditor, !finished, let menu = notification.object as? NSMenu,
                  menu !== NSApp.mainMenu, !menus.contains(where: { $0 === menu }) else { return }
            menus.append(menu)
        }

        @objc func menuDidSendAction(_ notification: Notification) {
            if let menu = notification.object as? NSMenu, menu === invokedMenu,
               let item = notification.userInfo?["MenuItem"] as? NSMenuItem, item.title == invokedTitle {
                actionNotificationObserved = true
            }
        }
    }

    /// Open the production editor's menu through AppKit input, then invoke an
    /// enabled item from that observed menu through NSMenu's public action API.
    /// This does not construct a menu, call a view closure or write model state.
    static func pressContextMenuItem(_ title: String, editorIdentifier: String, in window: NSWindow,
                                     diagnostics output: URL) async throws -> Bool {
        var editor: NSTextView?
        for _ in 0..<20 {
            window.contentView?.layoutSubtreeIfNeeded()
            var pending = window.contentView.map { [$0] } ?? []
            while let view = pending.popLast() {
                if let candidate = view as? NSTextView, candidate.isEditable,
                   candidate.accessibilityIdentifier() == editorIdentifier { editor = candidate; break }
                pending.append(contentsOf: view.subviews)
            }
            if editor != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        var diagnostic: [String: Any] = ["identifier": editorIdentifier, "requestedTitle": title,
            "evidenceKind": "AppKit right-click, observed NSMenu tracking and public NSMenu.performActionForItem",
            "windowNumber": window.windowNumber, "editorFound": editor != nil,
            "directModelWrite": false, "constructedMenu": false]
        func save(_ passed: Bool) throws {
            diagnostic["passed"] = passed
            let bytes = try JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
            try bytes.write(to: output.appendingPathComponent("context-menu-" + editorIdentifier + ".json"), options: .atomic)
        }
        guard let editor else { try save(false); return false }
        let visible = editor.visibleRect.intersection(editor.bounds)
        let shown = window.isVisible && !editor.isHiddenOrHasHiddenAncestor && visible.width > 1 && visible.height > 1
        diagnostic["nativeEditorVisible"] = shown
        guard shown else { try save(false); return false }
        let point = editor.convert(NSPoint(x: visible.midX, y: visible.midY), to: nil)
        let probe = ContextMenuProbe()
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { event in
            MainActor.assumeIsolated {
                if event.window === window, let content = window.contentView,
                   let hit = content.hitTest(content.convert(event.locationInWindow, from: nil)) {
                    probe.mouseDownHitEditor = hit === editor || hit.isDescendant(of: editor)
                }
            }
            return event
        }
        NotificationCenter.default.addObserver(probe, selector: #selector(ContextMenuProbe.menuDidBeginTracking(_:)),
            name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(probe, selector: #selector(ContextMenuProbe.menuDidSendAction(_:)),
            name: NSMenu.didSendActionNotification, object: nil)
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        // Menu tracking may run a nested AppKit loop. A tracking-mode timer can
        // inspect the actual populated menu without requiring an async actor job
        // to resume while that loop is active.
        let timer = Timer(timeInterval: 0.08, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard !probe.finished else { return }
                probe.items = probe.menus.flatMap { menu in
                    menu.items.enumerated().map { index, item -> [String: Any] in
                        ["index": index, "title": item.title, "enabled": item.isEnabled,
                         "hidden": item.isHidden, "identifier": item.identifier?.rawValue ?? "",
                         "action": item.action.map(NSStringFromSelector) ?? ""]
                    }
                }
                for menu in probe.menus {
                    guard let index = menu.items.firstIndex(where: {
                        $0.title == title && $0.isEnabled && !$0.isHidden && $0.action != nil
                    }) else { continue }
                    let item = menu.items[index]
                    probe.invokedMenu = menu
                    probe.invokedTitle = item.title
                    probe.invokedAction = item.action.map(NSStringFromSelector)
                    probe.finished = true
                    menu.performActionForItem(at: index)
                    menu.cancelTrackingWithoutAnimation()
                    return
                }
                if ProcessInfo.processInfo.systemUptime >= deadline {
                    probe.finished = true
                    for menu in probe.menus { menu.cancelTrackingWithoutAnimation() }
                }
            }
        }
        RunLoop.main.add(timer, forMode: .default)
        RunLoop.main.add(timer, forMode: .eventTracking)
        defer {
            timer.invalidate()
            NotificationCenter.default.removeObserver(probe)
            if let monitor { NSEvent.removeMonitor(monitor) }
            for menu in probe.menus { menu.cancelTrackingWithoutAnimation() }
        }
        window.orderFront(nil)
        for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        while !probe.finished { try await Task.sleep(for: .milliseconds(80)) }
        try await Task.sleep(for: .milliseconds(180))
        diagnostic["nativeRightMouseDownHitEditor"] = probe.mouseDownHitEditor
        diagnostic["menuTrackingObserved"] = !probe.menus.isEmpty
        diagnostic["observedItems"] = probe.items
        diagnostic["invokedTitle"] = probe.invokedTitle ?? ""
        diagnostic["invokedAction"] = probe.invokedAction ?? ""
        diagnostic["actionNotificationObserved"] = probe.actionNotificationObserved
        let passed = probe.mouseDownHitEditor && !probe.menus.isEmpty && probe.invokedTitle == title && probe.actionNotificationObserved
        try save(passed)
        return passed
    }

    /// A native text-input-client composition, not a claim that a real system
    /// Chinese input method or candidate window was exercised on this runner.
    static func beginMarkedText(_ text: String, identifier: String, in window: NSWindow,
                                diagnostics output: URL) throws -> Bool {
        var pending = window.contentView.map { [$0] } ?? []
        var editor: NSTextView?
        while let view = pending.popLast() {
            if let candidate = view as? NSTextView, candidate.isEditable,
               candidate.accessibilityIdentifier() == identifier { editor = candidate; break }
            pending.append(contentsOf: view.subviews)
        }
        var diagnostic: [String: Any] = ["identifier": identifier,
            "evidenceKind": "NSTextInputClient.setMarkedText on the production editor",
            "realSystemInputMethod": false, "editorFound": editor != nil]
        let focused = editor.map { window.firstResponder === $0 } ?? false
        var result = false
        if let editor, focused {
            let original = editor.string
            editor.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0),
                                 replacementRange: NSRange(location: original.utf16.count, length: 0))
            result = editor.hasMarkedText() && editor.string == original + text
            diagnostic["hasMarkedText"] = editor.hasMarkedText()
            diagnostic["visibleTextMatches"] = editor.string == original + text
        }
        diagnostic["editorFocused"] = focused
        diagnostic["passed"] = result
        let bytes = try JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
        try bytes.write(to: output.appendingPathComponent("composition-" + identifier + ".json"), options: .atomic)
        return result
    }

    /// Commit the actual marked range through NSTextInputClient. This exercises
    /// the production editor and delegate, not a system IME candidate window.
    static func commitMarkedText(_ text: String, identifier: String, in window: NSWindow,
                                 diagnostics output: URL) async throws -> Bool {
        var pending = window.contentView.map { [$0] } ?? []
        while let view = pending.popLast() {
            if let editor = view as? NSTextView, editor.accessibilityIdentifier() == identifier,
               window.firstResponder === editor, editor.hasMarkedText() {
                let marked = editor.markedRange()
                let expected = (editor.string as NSString).replacingCharacters(in: marked, with: text)
                editor.insertText(text, replacementRange: marked)
                try await Task.sleep(for: .milliseconds(180))
                let passed = !editor.hasMarkedText() && editor.string == expected
                let receipt: [String: Any] = ["identifier": identifier, "passed": passed,
                    "evidenceKind": "NSTextInputClient marked-range commit", "realSystemInputMethod": false]
                try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys])
                    .write(to: output.appendingPathComponent("composition-commit-" + identifier + ".json"), options: .atomic)
                return passed
            }
            pending.append(contentsOf: view.subviews)
        }
        return false
    }

    /// Inspect real text layout and every native ancestor's clipping after the
    /// normal content-driven resize has had a bounded opportunity to settle.
    /// This never changes the window frame, scroll offset or record contents.
    static func fullyVisibleTextEditors(_ identifiers: [String], in window: NSWindow,
                                        diagnostics output: URL,
                                        diagnosticName: String = "combined-text-visibility.json") async throws -> Bool {
        var observations: [[String: Any]] = []
        var passed = false
        for attempt in 0..<25 {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            var pending = window.contentView.map { [$0] } ?? []
            var editors: [String: NSTextView] = [:]
            while let view = pending.popLast() {
                if let editor = view as? NSTextView, identifiers.contains(editor.accessibilityIdentifier()) {
                    editors[editor.accessibilityIdentifier()] = editor
                }
                pending.append(contentsOf: view.subviews)
            }
            observations = identifiers.map { identifier in
                guard let editor = editors[identifier], let manager = editor.layoutManager,
                      let container = editor.textContainer else {
                    return ["identifier": identifier, "present": false, "passed": false]
                }
                manager.ensureLayout(for: container)
                let used = manager.usedRect(for: container).offsetBy(dx: editor.textContainerInset.width,
                                                                    dy: editor.textContainerInset.height)
                let visible = editor.visibleRect.intersection(editor.bounds)
                let fits = window.isVisible && !editor.isHiddenOrHasHiddenAncestor &&
                    used.width > 0 && used.height > 0 && visible.insetBy(dx: -1, dy: -1).contains(used)
                return ["identifier": identifier, "present": true, "passed": fits,
                        "usedTextRect": NSStringFromRect(used), "visibleRect": NSStringFromRect(visible),
                        "nativeBounds": NSStringFromRect(editor.bounds), "attempt": attempt]
            }
            passed = observations.allSatisfy { $0["passed"] as? Bool == true }
            if passed { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let result: [String: Any] = ["passed": passed,
            "evidenceKind": "Native NSLayoutManager usedRect and NSTextView visibleRect, including ancestor clipping",
            "windowFrame": NSStringFromRect(window.frame), "editors": observations,
            "frameOrScrollOverride": false]
        let bytes = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        try bytes.write(to: output.appendingPathComponent(diagnosticName), options: .atomic)
        return passed
    }

    /// One WindowServer image of the actual display, including the observed
    /// sidebar and other requested native windows. There is no view-render fallback
    /// or compositing: either this desktop capture succeeds or it is unavailable.
    static func captureDesktop(including windows: [NSWindow], name: String,
                               to output: URL) async throws -> [String: Any] {
        let target = output.appendingPathComponent(name + ".png")
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        guard let first = windows.first, let screen = first.screen,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            throw Failure("The native context has no actual desktop display.")
        }
        let displayID = CGDirectDisplayID(number.uint32Value)
        let bounds = CGDisplayBounds(displayID).integral
        guard displayID != kCGNullDirectDisplay, !bounds.isEmpty, !bounds.isInfinite,
              windows.allSatisfy({
                  $0.isVisible && ($0.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == number.uint32Value
              }) else { throw Failure("The native context windows are not visible on one real display.") }
        for window in windows {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        try await Task.sleep(for: .milliseconds(400))
        let visibleRows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
        guard windows.allSatisfy({ window in
            visibleRows.contains { ($0[kCGWindowNumber as String] as? Int) == window.windowNumber &&
                ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }
        }) else { throw Failure("WindowServer did not observe every requested native context window.") }

        let temporary = output.appendingPathComponent("desktop-" + UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let region = "\(Int(bounds.minX)),\(Int(bounds.minY)),\(Int(bounds.width)),\(Int(bounds.height))"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-R" + region, temporary.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: temporary.path) else {
            throw Failure("WindowServer desktop capture was unavailable (exit \(process.terminationStatus)); no rendered substitute was created.")
        }
        let data = try Data(contentsOf: temporary)
        guard let bitmap = NSBitmapImageRep(data: data), bitmap.pixelsWide > 20, bitmap.pixelsHigh > 20 else {
            throw Failure("WindowServer did not produce a valid desktop image.")
        }
        try data.write(to: target, options: .atomic)
        return ["file": target.lastPathComponent, "method": "WindowServer screencapture of actual desktop",
                "evidenceKind": "actual-desktop-screenshot", "windowServerVisible": true,
                "displayID": number.uint32Value, "quartzDisplayBounds": NSStringFromRect(bounds),
                "pixelsWide": bitmap.pixelsWide, "pixelsHigh": bitmap.pixelsHigh,
                "windows": windows.map { ["windowNumber": $0.windowNumber, "frame": NSStringFromRect($0.frame),
                    "appearance": $0.effectiveAppearance.name.rawValue] as [String: Any] },
                "composited": false, "renderFallback": false,
                "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()]
    }

    /// Capture only our own disposable test window, without forcing layout,
    /// activating it, flushing display, or substituting an NSView cache.
    /// Exercise the actual field editor. Never send text to a designated view
    /// or use AXSetValue as a substitute for AppKit keyboard routing.
    private static func exerciseNotebookSearch(in window: NSWindow, peer: NSWindow, expected: String, output: URL) async throws {
        guard let body = nativeTextEditor("notebook-editor-document", in: window) else {
            throw Failure("Missing searchable notebook document")
        }
        func searchField() -> NSTextField? {
            var views = window.contentView.map { [$0] } ?? []
            while let view = views.popLast() {
                if let field = view as? NSTextField, field.accessibilityIdentifier() == "notebook-search",
                   !field.isHiddenOrHasHiddenAncestor { return field }
                views.append(contentsOf: view.subviews)
            }
            return nil
        }
        let selection = NSRange(location: 1, length: 3)
        for turn in 1...2 {
            guard window.isKeyWindow, window.makeFirstResponder(body) else { throw Failure("Cannot prepare notebook selection") }
            body.setSelectedRange(selection)
            try await ExperienceV24Acceptance.click("notebook-show-search", in: window,
                nativeControlResult: { searchField()?.currentEditor() != nil })
            let term = turn == 1 ? "x" : "z"
            let code: CGKeyCode = turn == 1 ? 7 : 6
            guard window.isKeyWindow, NSApp.isActive else { throw Failure("Unexpected keyboard destination during search") }
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else {
                    throw Failure("Missing keyboard event")
                }
                event.flags = []
                event.post(tap: .cghidEventTap)
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while ContinuousClock.now < deadline && searchField()?.stringValue != term && body.string == expected {
                try await Task.sleep(for: .milliseconds(15))
            }
            let focused = searchField()?.currentEditor().map { $0 === window.firstResponder } == true
            let original = body.string == expected && nativeTextEditor("quick-notes-editor", in: peer)?.string == expected
            let saved = body.selectedRange() == selection
            let proof: [String: Any] = ["fieldEditor": focused, "queryMatches": searchField()?.stringValue == term,
                "selectionUnchanged": saved, "bothDocumentsUnchanged": original, "round": turn]
            try JSONSerialization.data(withJSONObject: proof, options: [.sortedKeys, .prettyPrinted])
                .write(to: output.appendingPathComponent("warehouse-search-\(turn).json"))
            guard focused, saved, original, searchField()?.stringValue == term else {
                throw Failure("Keyboard input escaped the current notebook search, round \(turn)")
            }
            try await ExperienceV24Acceptance.click("notebook-close-search", in: window,
                nativeControlResult: { searchField() == nil })
        }
    }

    /// A per-window screenshot omits separate completion windows, so record
    /// overlapping layer-101 windows of this process independently.
    static func observeUnforcedFrames(_ window: NSWindow, name: String, to output: URL) async throws -> [[String: Any]] {
        let start = ProcessInfo.processInfo.systemUptime
        var frames: [[String: Any]] = []
        for second in [0, 1, 2, 4] {
            let delay = start + Double(second) - ProcessInfo.processInfo.systemUptime
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
            let ours = rows.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }
            func rect(_ row: [String: Any]) -> CGRect? {
                guard let bounds = row[kCGWindowBounds as String] as? NSDictionary else { return nil }
                return CGRect(dictionaryRepresentation: bounds)
            }
            guard let index = ours.firstIndex(where: { $0[kCGWindowNumber as String] as? Int == window.windowNumber }),
                  let area = rect(ours[index]) else { throw Failure("The observation window left the screen.") }
            let overlays = ours.prefix(index).compactMap { row -> String? in
                guard row[kCGWindowLayer as String] as? Int == 101, let bounds = rect(row),
                      area.intersects(bounds) else { return nil }
                return NSStringFromRect(bounds)
            }
            let target = output.appendingPathComponent("\(name)-\(second)s.png")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-o", "-l", String(window.windowNumber), target.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            let data = try Data(contentsOf: target)
            guard process.terminationStatus == 0, let image = NSBitmapImageRep(data: data),
                  image.pixelsWide > 20, image.pixelsHigh > 20 else { throw Failure("No window pixels for " + name) }
            // Record our own window and accessibility geometry only. A region
            // capture can include unrelated windows covering the notebook.
            guard let body = nativeTextEditor("notebook-editor-document", in: window) else {
                throw Failure("Missing native body")
            }
            let bodyRect = window.convertToScreen(body.convert(body.visibleRect, to: nil))
            let point = CGPoint(x: bodyRect.midX, y: bodyRect.maxY - min(16, bodyRect.height / 2))
            let hit = window.contentView?.accessibilityHitTest(point) as? NSObject
            let hitRole = (hit as? any NSAccessibilityProtocol)?.accessibilityRole()?.rawValue ?? ""
            let pairing: [String: Any] = ["hostPID": getpid(), "window": window.windowNumber,
                "frontLayer101": overlays, "body": NSStringFromRect(bodyRect),
                "axPoint": NSStringFromPoint(point), "windowAXRole": hitRole,
                "windowAXClass": hit.map { NSStringFromClass(type(of: $0)) } ?? "",
                "sampleDurationMS": (ProcessInfo.processInfo.systemUptime - start - elapsed) * 1000,
                "isolated": target.lastPathComponent]
            try JSONSerialization.data(withJSONObject: pairing, options: [.sortedKeys, .prettyPrinted])
                .write(to: output.appendingPathComponent("\(name)-\(second)s-window-stack.json"))
            frames.append(["file": target.lastPathComponent, "method": "WindowServer screencapture",
                           "windowNumber": window.windowNumber, "windowServerVisible": true,
                           "elapsedSeconds": elapsed, "keyWindow": window.isKeyWindow,
                           "frontLayer101": overlays, "forcedDisplay": false,
                           "captureWidth": window.frame.width, "captureHeight": window.frame.height,
                           "captureScale": window.backingScaleFactor,
                           "pixelsWide": image.pixelsWide, "pixelsHigh": image.pixelsHigh,
                           "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()])
        }
        let report = try JSONSerialization.data(withJSONObject: frames, options: [.prettyPrinted, .sortedKeys])
        try report.write(to: output.appendingPathComponent(name + "-frames.json"), options: .atomic)
        return frames
    }

    static func capture(_ window: NSWindow, name: String, to output: URL) async throws -> [String: Any] {
        guard let view = window.contentView else { throw Failure("Missing native content view.") }
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        // A just-reopened NSWindow can be visible on its active Space
        // before the compositor publishes its ID. Keep the one-second
        // budget including the initial 400 ms layout delay.
        let number = window.windowNumber
        func published() -> Bool {
            let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
            return rows.contains { ($0[kCGWindowNumber as String] as? Int) == number &&
                ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }
        }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(600))
        var observed = published()
        while !observed, window.isVisible, window.windowNumber == number, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(30))
            observed = published()
        }
        guard window.isVisible, window.windowNumber == number, observed else {
            throw Failure("The native window was not visible to WindowServer: " + name)
        }
        let target = output.appendingPathComponent(name + ".png")
        var method = "WindowServer screencapture"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // A sheet's default -l capture can include its full owner window.
        let parent = window.sheetParent
        let attached = parent?.attachedSheet === window
        process.arguments = ["-x", "-o"] + (attached ? ["-a"] : []) + ["-l", String(number), target.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        var unavailable = process.terminationStatus != 0 || !FileManager.default.fileExists(atPath: target.path)
        if attached, let parent {
            guard parent.isVisible, parent.attachedSheet === window, window.sheetParent === parent,
                  window.windowNumber == number, window.isVisible, published() else {
                throw Failure("The sheet changed during capture: " + name)
            }
            if !unavailable, let bitmap = NSBitmapImageRep(data: try Data(contentsOf: target)) {
                func fits(_ surface: NSWindow) -> Bool {
                    abs(CGFloat(bitmap.pixelsWide) / surface.backingScaleFactor - surface.frame.width) <= 2 &&
                    abs(CGFloat(bitmap.pixelsHigh) / surface.backingScaleFactor - surface.frame.height) <= 2
                }
                // Never label a composite of the owner as the sheet. An actual
                // thumbnail or any other dimension mismatch still fails review.
                unavailable = !fits(window) && fits(parent)
            }
        }
        if unavailable {
            method = "Native NSView cacheDisplay of visible NSWindow (screen capture unavailable)"
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw Failure("Unable to obtain a native bitmap: " + name)
            }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else { throw Failure("PNG encoding failed: " + name) }
            try png.write(to: target, options: .atomic)
        }
        let data = try Data(contentsOf: target)
        guard let image = NSBitmapImageRep(data: data), image.pixelsWide > 20, image.pixelsHigh > 20 else {
            throw Failure("The native capture was invalid: " + name)
        }
        // -l includes the window frame. cacheDisplay covers just the content view.
        let size = method == "WindowServer screencapture" ? window.frame.size : view.bounds.size
        return ["file": target.lastPathComponent, "method": method,
                "captureWidth": size.width, "captureHeight": size.height, "captureScale": window.backingScaleFactor,
                "windowNumber": window.windowNumber, "windowServerVisible": observed,
                "contentWidth": view.bounds.width, "contentHeight": view.bounds.height,
                "pixelsWide": image.pixelsWide, "pixelsHigh": image.pixelsHigh,
                "appearance": window.effectiveAppearance.name.rawValue,
                "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()]
    }
}
#endif
