#if DEBUG && canImport(SaytileKit) && canImport(RiftletCore)
import AppKit
import CoreGraphics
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
                    window: NSWindow, initialOpenStarted: ContinuousClock.Instant,
                    openMainWindow: () -> NSWindow?) async throws {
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
            // A screenshot companion needs only the published tree. The
            // control-specific checks still discover all virtual targets.
            let accessibility = UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window, includeHitTests: false)
            try JSONSerialization.data(withJSONObject: accessibility, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent(name + "-accessibility.json"), options: .atomic)
        }
        func input(_ id: String, _ name: String, expected: () -> Bool, fallback: (() -> Void)? = nil) async throws {
            let identity = controlIdentity(id)
            let action = try await UnifiedWorkbenchAcceptance.performSettingsAction(id, in: window, diagnostics: output,
                named: identity?.titles ?? [], roles: identity?.roles ?? [], expecting: expected)
            checks.append(action.diagnostic.merging(["check": name, "passed": action.passed, "identifier": id,
                "evidenceKind": "native-accessibility",
                "detail": "Invoke the supported public action once, record its reported return, and require the actual before-to-after product state transition. A visual fallback cannot pass."]) { _, new in new })
            if !action.passed, let fallback {
                fallback()
                try await Task.sleep(for: .milliseconds(180))
            }
        }
        func visible(_ id: String, _ name: String) {
            if let identity = controlIdentity(id) {
                let observations = UnifiedWorkbenchAcceptance.nativeControlObservations(id, named: identity.titles,
                    roles: identity.roles, in: window)
                checks.append(["check": name, "passed": observations.contains { $0["visible"] as? Bool == true },
                    "identifier": id, "requestedTitles": identity.titles, "requestedRoles": identity.roles.sorted(),
                    "controlMatches": observations,
                    "detail": "The visible native control is identified by its ID or unique public title and role; the exact match route is recorded."])
            } else {
                check(name, UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier(id, in: window),
                      "The native page exposes its actual content control: " + id)
            }
        }
        func contentVisible(_ id: String) -> Bool {
            if let identity = controlIdentity(id) {
                return UnifiedWorkbenchAcceptance.hasVisibleSettingsControl(id, named: identity.titles,
                    roles: identity.roles, in: window)
            }
            return UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier(id, in: window)
        }
        func measureOpen(_ name: String, from start: ContinuousClock.Instant,
                         control: String, expectedContext: () -> Bool) async throws {
            let clock = ContinuousClock()
            let deadline = start.advanced(by: .seconds(2))
            let pid = ProcessInfo.processInfo.processIdentifier
            var inWindowServer = false
            var controls: [[String: Any]] = []
            var ready = false
            var samples = 0
            repeat {
                samples += 1
                controls = []
                let number = window.windowNumber
                let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                      kCGNullWindowID) as? [[String: Any]]
                inWindowServer = number > 0 && rows?.contains {
                    ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == number
                        && ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid
                } == true
                if inWindowServer && window.isVisible && !window.isMiniaturized && expectedContext() {
                    let identity = controlIdentity(control)
                    controls = UnifiedWorkbenchAcceptance.nativeControlObservations(control,
                        named: identity?.titles ?? [], roles: identity?.roles ?? [], in: window)
                    ready = controls.contains { $0["visible"] as? Bool == true && $0["enabled"] as? Bool == true }
                }
                if ready || clock.now >= deadline { break }
                try await Task.sleep(for: .milliseconds(25))
            } while true
            let elapsed = start.duration(to: clock.now).components
            let milliseconds = Double(elapsed.seconds) * 1_000
                + Double(elapsed.attoseconds) / 1_000_000_000_000_000
            checks.append(["check": name, "passed": ready && milliseconds <= 2_000,
                "elapsedMilliseconds": milliseconds, "observationLimitMilliseconds": 2_000,
                "samples": samples, "windowNumber": window.windowNumber, "ownerPID": pid,
                "windowServerOnScreen": inWindowServer, "identifier": control, "controlMatches": controls,
                "activeSpace": window.isOnActiveSpace, "appActive": NSApp.isActive, "windowVisible": window.isVisible,
                "detail": "Time from production showSettings entry to the same on-screen native window and a visible, enabled control. Includes observation cost; not process cold start or menu event delivery."])
        }
        func receipt(_ status: String, error: String? = nil) {
            var value: [String: Any] = ["schema": 1, "status": status,
                "fixtureSession": session.directory.lastPathComponent,
                "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String ?? "unknown",
                "platform": ProcessInfo.processInfo.operatingSystemVersionString,
                "scope": "Production native settings window, linked Stable domains, disposable data, native AX actions and durable preferences",
                "excluded": "Official release signature qualification, network downloads, system permission grants, real players, screenshots and window avoidance",
                "publicReleaseHost": host.isPublicRelease,
                "checks": checks, "screenshots": pictures]
            if let error { value["error"] = error }
            if let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) {
                try? bytes.write(to: output.appendingPathComponent("native-settings-receipt.json"), options: .atomic)
            }
        }

        do {
            try await measureOpen("first-settings-window-usable", from: initialOpenStarted,
                                  control: "settings-menu-bar-icon", expectedContext: {
                                      singleWindow() && navigation.selectedPageIdentifier == "general"
                                  })
            check("settings-host-activation-policy", NSApp.activationPolicy() == .accessory,
                  "The settings session must use the production accessory application policy.")
            check("stable-catalog", host.isPublicRelease && Set(host.registry.manifests.map(\.id)).isSubset(of: PublicReleasePreset.hostModuleIDs),
                  "This fixture uses the Stable product catalog and does not qualify or display Beta modules.")
            // Use the same linked domains for fresh and upgraded settings fixtures.
            for id in [BuiltinCatalog.screenshots, BuiltinCatalog.tasks] {
                let result = await host.handle(.setEnabled(id, true))
                let ready = result == .accepted
                    && host.registry.preferences.contains { $0.id == id && $0.enabled }
                    && host.registry.states[id] == .resident
                check("fixture-module-enabled-" + id, ready,
                      "The normal Host enable action must accept the request and start this fixture module before its settings or archive is exercised.")
                guard ready else { throw Failure("Settings fixture could not enable module: " + id) }
            }
            await modules.tray.connect()
            check("fixture-screenshot-library-connected", modules.tray.connected,
                  "The explicitly enabled screenshot domain connects to the generated archive before navigation.")
            guard modules.tray.connected else { throw Failure("Settings fixture screenshot archive did not connect.") }
            await Task.yield()
            check("single-window-initial", window.isVisible && singleWindow(), "The production retained main window is visible.")
            // Same content, order and window as the owner's original 0.0.20
            // four-card study, using only this isolated acceptance session.
            let original = host.registry.preferences
            navigation.showModules()
            try await input("main-nav-modules", "modules-top-level", expected: {
                navigation.selectedPageIdentifier == "modules" && navigation.backTitle == nil
            })
            try await picture("modules-initial", size: .init(width: 790, height: 604))
            let shots = BuiltinCatalog.screenshots
            let voice = BuiltinCatalog.voice
            let next = original.drop(while: { $0.id != shots }).dropFirst().first?.id
            guard await host.handle(.setEnabled(voice, false)) == .accepted,
                  await host.moveModule(shots, before: BuiltinCatalog.tasks) else {
                throw Failure("Could not set up the four-card reference.")
            }
            let reference = [BuiltinCatalog.memo, shots, BuiltinCatalog.tasks, BuiltinCatalog.lyrics]
            check("modules-reference-order", host.registry.preferences.filter(\.enabled).map(\.id) == reference,
                  "The study shows the same four modules in the same order as the original design.")
            try await picture("modules-study-light")
            try await picture("modules-study-dark", appearance: .darkAqua)
            try await picture("modules-study-compact", size: .init(width: 740, height: 520))
            guard await host.moveModule(shots, before: next),
                  await host.handle(.setEnabled(voice, true)) == .accepted, original == host.registry.preferences else {
                throw Failure("The reference did not restore the original module order and switches.")
            }

            navigation.showGeneral()
            try await picture("01-general-light")
            visible("settings-login-item", "general-content-loaded")
            let originalMenu = host.configuration.showsMenuBarIcon
            try await input("settings-menu-bar-icon", "menu-icon-preference", expected: {
                host.configuration.showsMenuBarIcon != originalMenu
            })
            let savedGeneral = try await FileConfigurationStore(url: configFile).load()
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
                let widthAction = try await UnifiedWorkbenchAcceptance.performSettingsAction("sidebar-width", in: window, diagnostics: output,
                    named: controlIdentity("sidebar-width")?.titles ?? [], action: .increment, expecting: {
                        WorkbenchVisualPolicy.width(in: screen.visibleFrame.width,
                            settings: host.configuration.displays[screen.id] ?? DisplaySettings()) > widthBefore
                    })
                let widthAfter = WorkbenchVisualPolicy.width(in: screen.visibleFrame.width,
                    settings: host.configuration.displays[screen.id] ?? DisplaySettings())
                let widthSaved = try await FileConfigurationStore(url: configFile).load()
                let savedWidth = WorkbenchVisualPolicy.width(in: screen.visibleFrame.width,
                    settings: widthSaved.displays[screen.id] ?? DisplaySettings())
                checks.append(widthAction.diagnostic.merging(["check": "native-width-increment-and-save",
                    "passed": widthAction.passed && widthAfter > widthBefore && savedWidth == widthAfter,
                    "identifier": "sidebar-width",
                    "evidenceKind": "Native AXSlider.accessibilityPerformIncrement",
                    "widthBefore": widthBefore, "widthAfter": widthAfter, "widthSaved": savedWidth,
                    "detail": "The actual visible slider increments once; its reported return is separate from the observed Host width and disk changes. No model setter is called by this test."]) { _, new in new })
                // SwiftUI can expose a segmented picker as an AXTabGroup. Check
                // the four real radio actions and their saved effects independently.
                let choices: [(SurfaceEdge, String)] = [(.left, "左侧"), (.top, "上方"), (.bottom, "下方"), (.right, "右侧")]
                let originalEdge = host.configuration.displays[screen.id]?.edge ?? host.configuration.edge
                for (edge, title) in choices.filter({ $0.0 != originalEdge }) + choices.filter({ $0.0 == originalEdge }) {
                    let result = try await UnifiedWorkbenchAcceptance.performSettingsAction("sidebar-position-" + edge.rawValue,
                        in: window, diagnostics: output, named: [title], roles: ["AXRadioButton"], expecting: {
                            host.configuration.displays[screen.id]?.edge == edge
                        })
                    let stored = try await FileConfigurationStore(url: configFile).load()
                    let verified = result.passed && stored.displays[screen.id]?.edge == edge
                    checks.append(result.diagnostic.merging(["check": "native-position-" + edge.rawValue,
                        "passed": verified, "identifier": "sidebar-position-" + edge.rawValue,
                        "evidenceKind": "Native AXRadioButton press and configuration readback",
                        "detail": "A single action selects and persists " + title]) { _, new in new })
                }
                let before = (host.configuration.displays[screen.id] ?? DisplaySettings()).fullscreenTools.enabled
                try await input("np.fullscreen.enabled", "fullscreen-preference", expected: {
                    (host.configuration.displays[screen.id] ?? DisplaySettings()).fullscreenTools.enabled != before
                })
                let saved = try await FileConfigurationStore(url: configFile).load()
                check("fullscreen-preference-saved", saved.displays[screen.id]?.fullscreenTools.enabled == !before,
                      "The display-local preference persists; no real fullscreen or avoidance claim is made.")
            } else { check("display-available", false, "No native display was available for the position page.") }
            try await picture("06-position-compact-dark", size: .init(width: 740, height: 520), appearance: .darkAqua)

            navigation.showPermissions()
            let permissionsReady = try await UnifiedWorkbenchAcceptance.permissionPageReady(in: window)
            try await picture("07-permissions-light")
            check("permission-actions-loaded", permissionsReady, "The status and actual control for each system row must be visible.")
            visible("settings-permission-accessibility", "permission-status-loaded")
            navigation.showApplicationServices()
            try await picture("09-about-update-light")
            visible("np.update.status", "update-content-loaded")

            navigation.showScreenshotArchive()
            try await picture("10-screenshot-library")
            let exposedSearch = SettingsModuleLifecycleAcceptance.nativeSearchField("screenshot-archive-search", in: window)
            check("screenshot-search-stays-available",
                  exposedSearch?.accessibilityIdentifier() == "screenshot-archive-search"
                  && exposedSearch?.accessibilityLabel() == "搜索截图",
                  "The real visible AppKit field exposes its precise accessibility identity and label.")
            try await input("screenshot-archive-select", "enter-screenshot-batch-selection", expected: {
                contentVisible("screenshot-archive-select-all")
            })
            let searchID = "screenshot-archive-search"
            let noMatch = try await SettingsModuleLifecycleAcceptance.enterSearch(
                "np-test-unmatched-screenshot-8d42", identifier: searchID, in: window, output: output)
            let filtered = await SettingsModuleLifecycleAcceptance.waitUntil {
                UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window).contains { row in
                    ["label", "title", "value"].contains { (row[$0] as? String) == "没有匹配的截图" }
                }
            }
            check("screenshot-search-filters-in-batch", noMatch && filtered,
                  "Mouse focus and native text input produce the empty filtered screenshot view.")
            let cleared = try await SettingsModuleLifecycleAcceptance.enterSearch(
                "", identifier: searchID, in: window, output: output, evidenceSuffix: "-clear")
            let restored = await SettingsModuleLifecycleAcceptance.waitUntil {
                UnifiedWorkbenchAcceptance.nativeControlObservations("screenshot-archive-select-all",
                    named: ["全选已载入"], roles: ["AXButton"], in: window)
                    .contains { $0["visible"] as? Bool == true && $0["enabled"] as? Bool == true }
            }
            check("screenshot-search-clears-in-batch", cleared && restored,
                  "Clearing via the native editor restores a selectable result set without leaving batch mode.")
            try await input("screenshot-archive-select-all", "select-loaded-screenshots", expected: {
                UnifiedWorkbenchAcceptance.nativeControlObservations("screenshot-archive-delete-selected",
                    named: ["删除所选截图"], roles: ["AXButton"], in: window)
                    .contains { $0["visible"] as? Bool == true && $0["enabled"] as? Bool == true }
            })
            try await picture("10-screenshot-batch-compact-dark", size: .init(width: 740, height: 520), appearance: .darkAqua)
            try await input("screenshot-archive-selection-done", "leave-screenshot-batch-selection", expected: {
                contentVisible("screenshot-archive-select") && !contentVisible("screenshot-archive-select-all")
            })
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
            try await input("main-nav-settings", "archive-to-settings", expected: {
                navigation.selectedSectionIdentifier == "settings"
                    && !contentVisible("screenshot-library-copy") && !contentVisible("main-nav-modules")
            }, fallback: navigation.showGeneral)
            try await input("main-module-nav-" + BuiltinCatalog.screenshots, "screenshot-preferences", expected: {
                navigation.selectedPageIdentifier == "tray" && navigation.selectedSectionIdentifier == "settings"
            }, fallback: { navigation.showModule(BuiltinCatalog.screenshots) })
            try await picture("11-screenshot-settings-light")
            visible("settings-tray-default-capture", "screenshot-default-loaded")
            visible("settings-tray-duration", "screenshot-duration-loaded")
            visible("settings-tray-hover-preview", "screenshot-preview-loaded")
            let duration = modules.tray.screenshotDisplaySeconds
            check("screenshot-preview-default-off", !modules.tray.screenshotHoverPreview,
                  "A fresh profile never magnifies a screenshot on hover.")
            try await input("settings-tray-hover-preview", "screenshot-preview-enable", expected: {
                modules.tray.screenshotHoverPreview
            })
            try await input("settings-tray-hover-preview", "screenshot-preview-disable", expected: {
                !modules.tray.screenshotHoverPreview && modules.tray.screenshotDisplaySeconds == duration
            })
            check("screenshot-back-origin", navigation.hasSettingsOrigin, "The archive origin is retained while editing screenshot settings.")
            try await input("main-go-back", "settings-return-to-archive", expected: {
                navigation.selectedPageIdentifier == "screenshotArchive"
            }, fallback: navigation.showScreenshotArchive)
            try await picture("11-returned-screenshot")
            visible("screenshot-library-copy", "archive-selection-survives-settings")
            let returnedRows = UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window)
            let bookmark = SettingsModuleLifecycleAcceptance.ScreenshotBookmark(tile: sampleID, title: sampleTitle)
            check("same-screenshot-after-return", bookmark?.matches(returnedRows) == true,
                  "The selected screenshot's visible sequence label survives the same-window settings visit.")

            navigation.showModule(BuiltinCatalog.lyrics)
            try await picture("13-music-settings-light")
            visible("nearpane-lyrics-translation", "music-settings-present-while-stopped")
            try await picture("14-music-settings-compact-dark", size: .init(width: 740, height: 520), appearance: .darkAqua)
            navigation.showModule(BuiltinCatalog.memo)
            try await picture("15-notebook-library")
            visible("notebook-show-search", "notebook-compact-search-entry")
            try await picture("15-notebook-library-compact-dark", size: .init(width: 740, height: 520), appearance: .darkAqua)
            check("notebook-opens-its-content", navigation.selectedPageIdentifier == "memoArchive",
                  "A module without dedicated preferences opens its existing content instead of an empty settings page.")
            navigation.showModule(BuiltinCatalog.tasks)
            try await picture("16-task-library")
            check("tasks-open-their-content", navigation.selectedPageIdentifier == "tasksArchive",
                  "Tasks retain a separate content destination.")

            // Repeat native navigation without screenshot delays. The end point
            // is the destination's rendered control, not just its navigation enum.
            // Timing starts at the native action and excludes AX target discovery,
            // screenshots and diagnostic file writes; the observation polls at 50 ms.
            navigation.showGeneral()
            let destinations = [("dimensions", "nearpane-accent"), ("displays", "sidebar-position"),
                                ("permissions", "settings-permission-accessibility"), ("app", "np.update.status"),
                                ("general", "settings-login-item")]
            for round in 1...2 {
                for (page, content) in destinations {
                    var observationTime = 0.0
                    let action = try await UnifiedWorkbenchAcceptance.performSettingsAction("settings-nav-" + page,
                        in: window, diagnostics: output, expecting: {
                            guard navigation.selectedPageIdentifier == page else { return false }
                            let start = ProcessInfo.processInfo.systemUptime
                            defer { observationTime += (ProcessInfo.processInfo.systemUptime - start) * 1000 }
                            guard let identity = controlIdentity(content) else { return contentVisible(content) }
                            return UnifiedWorkbenchAcceptance.hasVisibleSettingsControl(content,
                                named: identity.titles, roles: identity.roles, in: window)
                        })
                    let responsive = action.actionDurationMilliseconds.map { $0 < 1000 } == true
                        && action.resultLatencyMilliseconds.map { $0 < 1000 } == true
                    checks.append(action.diagnostic.merging(["check": "responsive-navigation-\(round)-\(page)",
                        "passed": action.passed && responsive, "destination": page, "contentControl": content,
                        "responseBudgetMilliseconds": 1000, "observationMilliseconds": observationTime,
                        "detail": "A real native navigation action reaches its rendered destination without a one-second stall. The raw timings describe this runner; they do not establish frame-rate performance on other Macs."]) { _, new in new })
                }
            }

            navigation.showModule(BuiltinCatalog.screenshots)
            let page = navigation.selectedPageIdentifier
            let module = navigation.moduleID
            for _ in 0..<3 {
                check("repeat-open-reuses-window", openMainWindow() === window && singleWindow(),
                      "Repeated entry focuses the same management NSWindow.")
            }
            window.performClose(nil)
            check("close-hides-window", !window.isVisible, "Native close completed.")
            let reopenStarted = ContinuousClock().now
            let reopened = openMainWindow()
            try await measureOpen("reopened-settings-page-usable", from: reopenStarted,
                                  control: "settings-tray-duration", expectedContext: {
                reopened === window && singleWindow() && navigation.selectedPageIdentifier == page
                    && navigation.moduleID == module
            })
            check("reopen-retains-context", reopened === window && window.isVisible && singleWindow()
                  && navigation.selectedPageIdentifier == page && navigation.moduleID == module,
                  "Closing and reopening preserves the selected screenshot settings page and the same window controller.")
            try await picture("17-reopened-screenshot-settings")
            let navigationIDs = UnifiedWorkbenchAcceptance.nativeIdentifierSnapshot(in: window).ids
            let noDeveloperNavigation = !navigationIDs.contains("settings-nav-diagnostics")
                && !navigationIDs.contains("main-module-nav-" + BuiltinCatalog.desktop)
                && navigationIDs.contains("main-module-nav-" + BuiltinCatalog.voice)
            check("consumer-navigation", noDeveloperNavigation, "Stable settings include voice preferences and keep diagnostics and Spaces hidden.")
            guard let bookmark else { throw Failure("Missing native screenshot bookmark.") }
            let lifecycle = try await SettingsModuleLifecycleAcceptance.run(session: session, host: host,
                modules: modules, navigation: navigation, window: window, output: output, screenshot: bookmark)
            checks.append(contentsOf: lifecycle.checks)
            pictures.append(contentsOf: lifecycle.pictures)
            // A local draft has its own window. Exercise the actual material,
            // editor and close action without touching a real pasteboard.
            modules.presentLocalDraft(from: window, edge: .right, host: host)
            defer { modules.tray.hideLocalDraft() }
            guard let draft = NSApp.windows.first(where: {
                $0.identifier?.rawValue == "nearpane-local-screenshot-draft" && $0.isVisible
            }) else { throw Failure("Missing local draft window.") }
            func editor(in view: NSView?) -> NSTextView? {
                if let text = view as? NSTextView, text.isEditable { return text }
                for child in view?.subviews ?? [] {
                    if let text = editor(in: child) { return text }
                }
                return nil
            }
            func draftButtonsReady(hasText: Bool) -> Bool {
                let expected = ["draft-close": true, "draft-clear": hasText, "draft-undo": false, "draft-copy": hasText]
                var identified = Set<String>()
                var pending = draft.contentView.map { [$0] } ?? []
                while let view = pending.popLast() {
                    pending.append(contentsOf: view.subviews)
                    guard let button = view as? NSButton,
                          let id = expected.keys.first(where: { button.accessibilityIdentifier() == $0 }) else { continue }
                    guard button.window === draft, !button.isHiddenOrHasHiddenAncestor,
                          button.isEnabled == expected[id], button.imagePosition == .imageOnly,
                          let image = button.image, min(image.size.height, image.size.width) > 4,
                          identified.insert(id).inserted else { return false }
                }
                return identified.count == expected.count
            }
            draft.appearance = NSAppearance(named: .aqua)
            pictures.append(try await UnifiedWorkbenchAcceptance.capture(draft, name: "draft-empty-light", to: output))
            let emptyButtonsReady = draftButtonsReady(hasText: false)
            let frame = draft.frame
            guard let field = editor(in: draft.contentView) else { throw Failure("Local draft has no editor.") }
            let draftSample = "图里两扇窗之间留了多少距离？"
            draft.makeFirstResponder(field)
            field.insertText(draftSample, replacementRange: NSRange(location: 0, length: 0))
            draft.appearance = NSAppearance(named: .darkAqua)
            pictures.append(try await UnifiedWorkbenchAcceptance.capture(draft, name: "draft-writing-dark", to: output))
            check("draft-action-symbols", emptyButtonsReady && draftButtonsReady(hasText: true),
                  "All four controls own real icons, and typing enables only clear and copy in addition to close.")
            check("draft-appearance-keeps-editor", frame == draft.frame && frame.size == NSSize(width: 350, height: 248)
                  && field === editor(in: draft.contentView) && field.string == draftSample && draft.firstResponder === field,
                  "The same 350 × 248 pt window keeps its editor, first responder and synthetic text across appearance changes.")
            let close = try await UnifiedWorkbenchAcceptance.performSettingsAction("draft-close", in: draft,
                diagnostics: output, named: ["收起本地草稿"], roles: ["AXButton"], expecting: { !draft.isVisible })
            check("draft-close", close.passed && !draft.isVisible && singleWindow(),
                  "The native close action dismisses just the local draft.")
            if close.passed {
                modules.presentLocalDraft(from: window, edge: .right, host: host)
                guard let reopened = NSApp.windows.first(where: {
                    $0.identifier?.rawValue == "nearpane-local-screenshot-draft" && $0.isVisible
                }) else { throw Failure("Local draft did not reopen.") }
                for _ in 0..<20 where editor(in: reopened.contentView)?.string != draftSample {
                    try await Task.sleep(for: .milliseconds(50))
                }
                check("draft-reopen", reopened !== draft && editor(in: reopened.contentView)?.string == draftSample
                      && singleWindow(), "Reopening restores the unsent text in a fresh panel without creating another main window.")
            }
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
        case "settings-nav-general": return (["通用"], ["AXButton", "AXRadioButton"])
        case "screenshot-archive-select": return (["选择"], ["AXButton"])
        case "screenshot-archive-select-all": return (["全选已载入"], ["AXButton"])
        case "screenshot-archive-selection-done": return (["取消选择"], ["AXButton"])
        case "screenshot-archive-search": return (["搜索截图"], ["AXTextField", "AXSearchField"])
        case "notebook-show-search": return (["搜索记事本"], ["AXButton"])
        case "settings-login-item": return (["登录时打开 Nearpane"], toggle)
        case "settings-menu-bar-icon": return (["在菜单栏显示 Nearpane 图标"], toggle)
        case "nearpane-accent": return (["强调色"], ["AXPopUpButton"])
        case "sidebar-position": return (["停靠位置"], ["AXRadioGroup", "AXTabGroup"])
        case "sidebar-width": return (["侧栏宽度", "宽度"], ["AXSlider"])
        case "np.fullscreen.enabled": return (["全屏时显示纵向按钮板"], toggle)
        case "settings-tray-default-capture": return (["默认截图方式"], ["AXPopUpButton"])
        case "settings-tray-hover-preview": return (["悬停预览截图"], toggle)
        case "settings-tray-duration": return (["截图在侧栏的显示时长"], ["AXPopUpButton"])
        case "nearpane-lyrics-translation": return (["显示翻译"], toggle)
        default: return nil
        }
    }

}
#endif
