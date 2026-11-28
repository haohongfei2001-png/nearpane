#if DEBUG && canImport(SaytileKit) && canImport(RiftletCore)
import AppKit
import Foundation
import NearpaneCore
import NearpaneUI

/// Exercises the production views and their one live notebook on an isolated,
/// executable-bound macOS profile. Generated contents are explicitly fixtures.
@MainActor enum QuickNotesAcceptance {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ value: String) { errorDescription = value }
    }

    static func run(mode: String, session: NativeAcceptanceSession, host: HostSession,
                    modules: EmbeddedModules, navigation: SettingsNavigation,
                    window: NSWindow, openMainWindow: () -> NSWindow?) async throws {
        guard NativeVerificationAccessibility.isEnabled,
              ["ui", "readback", "crash-write", "crash-readback", "migration"].contains(mode) else {
            throw Failure("Quick Notes acceptance requires the existing isolated native profile.")
        }
        let root = session.directory.appendingPathComponent("quick-notes", isDirectory: true)
        let output = root.appendingPathComponent(mode, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let notebookDirectory = session.support.appendingPathComponent("Nearpane", isDirectory: true)
        let stateFile = root.appendingPathComponent(mode.hasPrefix("crash") ? "crash-expected.json" : "expected.json")
        var checks: [[String: Any]] = []
        var pictures: [[String: Any]] = []
        var presentationScopes: [String: String] = [:]
        let edge = EdgeWindowController(host: host, modules: modules)
        let tools = FullscreenToolPanelController(host: host, domains: modules)
        let originalPreferences = host.registry.preferences
        let originalWindowNumber = window.windowNumber
        var panel: NSWindow?

        func state() -> QuickNotesVerificationState { modules.quickNotesVerificationState }
        func record(_ id: UUID) -> QuickNotesVerificationRecord? { state().records.first { $0.id == id } }
        func notesEditor(in target: NSWindow) -> NSTextView? {
            var pending = target.contentView.map { [$0] } ?? []
            while let view = pending.popLast() {
                if let editor = view as? NSTextView, editor.accessibilityIdentifier() == "quick-notes-editor" { return editor }
                pending.append(contentsOf: view.subviews)
            }
            return nil
        }
        func check(_ name: String, _ passed: Bool, _ detail: String,
                   kind: String = "production-state-readback") throws {
            checks.append(["check": name, "passed": passed, "detail": detail, "evidenceKind": kind])
            guard passed else { throw Failure(name + ": " + detail) }
        }
        func receipt(_ status: String, error: String? = nil) {
            var value: [String: Any] = [
                "schema": 1, "status": status, "mode": mode,
                "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneQuickNotesCommit") as? String ?? "unknown",
                "platform": ProcessInfo.processInfo.operatingSystemVersionString,
                "applicationEventLoopRunning": NSApp.isRunning,
                "evidenceScope": "Real packaged AppKit/SwiftUI windows; isolated generated notebook, speech, tray and lyric content",
                "inputScope": "In-process native AX button presses, observed AppKit context-menu actions and actual NSTextView input after AppKit mouse dispatch; no model fallback can pass input checks",
                "spacesScope": "Production Spaces surface only; no real foreign-window dispatch is claimed",
                "fullscreenScope": "Production temporary tool panel shown on cloud desktop; does not qualify a real native-fullscreen transition",
                "reduceTransparency": NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
                "presentationScopes": presentationScopes,
                "checks": checks, "screenshots": pictures
            ]
            if let error { value["error"] = error }
            if let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) {
                try? bytes.write(to: output.appendingPathComponent("native-quick-notes-receipt.json"), options: .atomic)
            }
        }
        func saved(_ name: String) throws {
            try check(name, state().readable && !state().hasUnsavedChanges &&
                      modules.quickNotesVerificationReload(directory: notebookDirectory) == state(),
                      "Fresh production notebook read matches every identity, body, type, timestamp, completion and active note.")
        }
        func press(_ id: String, in target: NSWindow, name: String) async throws {
            let result = try await UnifiedWorkbenchAcceptance.press(id, in: target, diagnostics: output)
            try check(name, result, "Native accessibility press: " + id, kind: "native-accessibility")
        }
        func type(_ text: String, id: String, in target: NSWindow, name: String) async throws {
            let result = try await UnifiedWorkbenchAcceptance.replaceText(text, identifier: id, in: target, diagnostics: output)
            try check(name, result, "Mouse-focused production NSTextView received insertText; its delegate and binding own persistence.",
                      kind: "appkit-text-input")
        }
        func capture(_ target: NSWindow, _ name: String, dark: Bool = false) async throws {
            target.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            pictures.append(try await UnifiedWorkbenchAcceptance.capture(target, name: name, to: output))
            receipt("RUNNING")
        }
        func captureDesktopContext(_ targets: [NSWindow], name: String, scope: String) async throws {
            do {
                pictures.append(try await UnifiedWorkbenchAcceptance.captureDesktop(including: targets, name: name, to: output))
                presentationScopes[scope] = "PASS"
            } catch {
                presentationScopes[scope] = "NOT_AVAILABLE"
                let diagnostic: [String: Any] = ["status": "NOT_AVAILABLE", "error": error.localizedDescription,
                    "evidenceKind": "desktop-capture-availability", "requestedFile": name + ".png",
                    "windowNumbers": targets.map(\.windowNumber), "composited": false, "renderFallback": false]
                try JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
                    .write(to: output.appendingPathComponent(name + "-unavailable.json"), options: .atomic)
                checks.append(["check": scope, "status": "NOT_AVAILABLE",
                    "detail": error.localizedDescription, "evidenceKind": "qualification-scope"])
            }
            receipt("RUNNING")
        }
        func enableOnly(_ ids: Set<String>) async {
            for row in host.registry.preferences where row.enabled != ids.contains(row.id) {
                host.handle(.setEnabled(row.id, ids.contains(row.id)))
            }
            await modules.voice.waitForTransition()
            await Task.yield()
        }
        func showSidebar(on screen: ScreenGeometry, width: Double = 240, full: Bool = false) async throws -> NSWindow {
            var settings = host.panelPresentationSettings(on: screen.id)
            settings.measures[.panelWidth] = .init(width)
            host.setDisplaySettings(settings, id: screen.id)
            edge.place(on: screen, primary: screen.id, content: full ? .full : .toolsOnly)
            edge.presentIfNeeded()
            guard let target = edge.window, target.isVisible else { throw Failure("Production sidebar did not become visible.") }
            panel = target
            try await Task.sleep(for: .milliseconds(180))
            _ = await UnifiedWorkbenchAcceptance.movePointer(to: NSPoint(x: target.frame.midX, y: target.frame.midY))
            return target
        }
        func saveExpected() throws {
            try JSONEncoder().encode(state()).write(to: stateFile, options: .atomic)
        }

        do {
            guard let screen = SystemScreens.geometry().first else { throw Failure("No macOS desktop display is available.") }
            await enableOnly([BuiltinCatalog.memo])
            let sidebar = try await showSidebar(on: screen)

            if mode == "readback" || mode == "crash-readback" {
                let expected = try JSONDecoder().decode(QuickNotesVerificationState.self, from: Data(contentsOf: stateFile))
                try check("separate-process-state-restored", state() == expected,
                          "The separately launched packaged Host restored exact record IDs, contents, properties and active note.")
                try saved("separate-process-disk-readback")
                try await capture(sidebar, mode == "readback" ? "09-normal-restart" : "10-killed-process-restart")
                navigation.showNotebookLibrary()
                _ = openMainWindow()
                try await capture(window, "restored-library")
                receipt("PASS")
                edge.hide()
                return
            }

            if mode == "crash-write" {
                try await press("quick-notes-new", in: sidebar, name: "crash-trial-new-note")
                let text = "异常中断前的最后一句，也应完整留下。\n这条记录由原生编辑器写入。"
                try await type(text, id: "quick-notes-editor", in: sidebar, name: "crash-trial-native-input")
                try check("crash-trial-body", state().activeRecordID.flatMap(record)?.body == text,
                          "The current production record contains the final text.")
                try saved("crash-trial-already-autosaved")
                try saveExpected()
                try await capture(sidebar, "before-process-kill")
                receipt("READY_FOR_SIGKILL")
                try Data("ready\n".utf8).write(to: root.appendingPathComponent("crash-ready"), options: .atomic)
                // The external runner kills this exact child without calling a
                // close handler, flush, module stop or application termination.
                while true { try await Task.sleep(for: .seconds(1)) }
            }

            if mode == "migration" {
                let migrated = state()
                try check("legacy-memo-and-tasks-migrated", migrated.records.count == 3 &&
                          migrated.records.contains { $0.body == "原来的便签\n第二行仍然在。" && $0.kind == "note" } &&
                          migrated.records.contains { $0.id.uuidString == "33333333-3333-4333-8333-333333333333" && $0.body == "尚未完成的旧事项" && !$0.isCompleted } &&
                          migrated.records.contains { $0.id.uuidString == "44444444-4444-4444-8444-444444444444" && $0.body == "已经完成的旧事项" && $0.isCompleted },
                          "Old memo and both legacy tasks survived startup migration with task identities and completion preserved.")
                try saved("migrated-disk-readback")
                try await capture(sidebar, "legacy-migration-sidebar")
                navigation.showNotebookLibrary()
                _ = openMainWindow()
                try await capture(window, "legacy-migration-library")
                receipt("PASS")
                edge.hide()
                return
            }

            try check("fresh-profile-empty", state().records.isEmpty && state().activeRecordID == nil,
                      "Fresh Nearpane profile has no note or task and requires no additional setup.")
            _ = await UnifiedWorkbenchAcceptance.movePointer(to: NSPoint(
                x: screen.frame.x + screen.frame.width / 2,
                y: screen.frame.y + screen.frame.height / 2))
            try await capture(sidebar, "01-idle")
            try await press("quick-notes-start", in: sidebar, name: "idle-entry-starts-editing")
            var firstBody = "把沿途想到的句子留在这里。\n明天继续整理 Nearpane 的交互。"
            try await type(firstBody, id: "quick-notes-editor", in: sidebar, name: "first-note-multiline-input")
            guard let first = state().activeRecordID else { throw Failure("First record has no identity.") }
            try saved("first-note-autosaved")
            try await capture(sidebar, "02-editing")

            let composition = try UnifiedWorkbenchAcceptance.beginMarkedText("留住灵感", identifier: "quick-notes-editor",
                                                                              in: sidebar, diagnostics: output)
            try check("native-composition-started", composition,
                      "The production NSTextView displays marked Chinese text; this does not claim a real system input-method session.",
                      kind: "native-text-input-client-composition")
            firstBody += "留住灵感"

            try await press("quick-notes-new", in: sidebar, name: "new-note-keeps-previous")
            guard let converted = state().activeRecordID, converted != first else { throw Failure("New note reused the old identity.") }
            let taskBody = "把今天想到的交互细节画下来"
            try await type(taskBody, id: "quick-notes-editor", in: sidebar, name: "second-note-input")
            try check("prior-note-and-marked-text-retained", record(first)?.body == firstBody && record(converted)?.body == taskBody,
                      "New-note action retained the old editor's visible composed text on its original identity; the next note kept its own body.")
            let convertedThroughMenu = try await UnifiedWorkbenchAcceptance.pressContextMenuItem("转为待办",
                editorIdentifier: "quick-notes-editor", in: sidebar, diagnostics: output)
            try check("note-to-task-native-context-menu", convertedThroughMenu,
                      "A real right-click reached the production editor; the observed enabled menu item dispatched through NSMenu's public action API.",
                      kind: "appkit-context-menu-action")
            try check("conversion-retains-identity", record(converted)?.kind == "task" && record(converted)?.body == taskBody &&
                      state().records.filter { $0.id == converted }.count == 1,
                      "Type conversion changed one existing identity without losing or duplicating its body.")
            try await capture(sidebar, "tasks-only")

            try await capture(sidebar, "02a-converted-task")
            // Conversion intentionally focuses the task in the bounded scroller.
            // Its top start row may be offscreen; the persistent native footer
            // exposes the same new-note action without scrolling away from work.
            // Still require real AX dispatch and the new identity/input below.
            try await press("quick-notes-new", in: sidebar, name: "start-note-alongside-tasks")
            let currentBody = "灵感不需要先整理。\n先留下一句，再继续手上的工作。"
            try await type(currentBody, id: "quick-notes-editor", in: sidebar, name: "combined-note-input")
            guard let current = state().activeRecordID else { throw Failure("Combined state has no active note.") }
            let beforeTask = Set(state().records.map(\.id))
            try await press("quick-notes-add-task", in: sidebar, name: "direct-task-creation")
            guard let directTask = state().records.first(where: { !beforeTask.contains($0.id) && $0.kind == "task" })?.id else {
                throw Failure("Direct task entry did not create exactly one persisted task.")
            }
            try await type("给家里打个电话", id: "quick-notes-task-editor-" + directTask.uuidString,
                           in: sidebar, name: "direct-task-native-input")
            try saved("combined-content-autosaved")
            let combinedVisible = try await UnifiedWorkbenchAcceptance.fullyVisibleTextEditors([
                "quick-notes-editor", "quick-notes-task-editor-" + converted.uuidString,
                "quick-notes-task-editor-" + directTask.uuidString
            ], in: sidebar, diagnostics: output)
            if !combinedVisible { try await capture(sidebar, "03-note-and-tasks-failed") }
            try check("combined-native-text-visible", combinedVisible,
                      "The actual laid-out current note and both short task bodies fit their native visible rectangles after natural reflow; no resize or scrolling workaround.",
                      kind: "native-layout-geometry")
            try await capture(sidebar, "03-note-and-tasks")

            try await press("quick-notes-toggle-" + converted.uuidString, in: sidebar, name: "complete-task-native-action")
            try check("task-completion-stored", record(converted)?.isCompleted == true && record(converted)?.completedAt != nil,
                      "The original task is completed and records a completion date.")
            try await Task.sleep(for: .milliseconds(800))
            try await capture(sidebar, "task-completed-feedback-settled")
            _ = await UnifiedWorkbenchAcceptance.movePointer(to: NSPoint(
                x: screen.frame.x + screen.frame.width / 2,
                y: screen.frame.y + screen.frame.height / 2))
            let libraryHovered = await UnifiedWorkbenchAcceptance.movePointer(to: NSPoint(x: sidebar.frame.midX, y: sidebar.frame.midY))
            try check("sidebar-library-native-hover", libraryHovered,
                      "The real pointer entered the production Notes card before its hover-only library control was pressed.",
                      kind: "native-pointer")
            try await press("quick-notes-open-library", in: sidebar, name: "sidebar-opens-selected-record")
            try check("same-main-window-and-exact-record", navigation.selectedSectionIdentifier == "library" &&
                      navigation.selectedNotebookRecordID == current && window.windowNumber == originalWindowNumber && window.isVisible,
                      "The sidebar reused the retained management window and selected its active note.")
            window.setContentSize(NSSize(width: 920, height: 660))
            let editedBody = currentBody + "\n仓库里的修改也立即回到侧栏。"
            try await type(editedBody, id: "notebook-editor", in: window, name: "library-native-edit")
            try check("shared-live-record", record(current)?.body == editedBody && state().activeRecordID == current,
                      "Library edits changed the same current record shown by the sidebar.")
            try await press("notebook-filter-completed", in: window, name: "completed-history-filter")
            try await press("notebook-row-" + converted.uuidString, in: window, name: "completed-history-select")
            try await press("notebook-toggle-completed", in: window, name: "undo-completion-native-action")
            try check("task-reopened", record(converted)?.isCompleted == false && record(converted)?.completedAt == nil,
                      "Reopening a completed task clears its completion date and preserves its identity.")
            try await press("notebook-filter-all", in: window, name: "all-records-filter")
            try await press("notebook-row-" + converted.uuidString, in: window, name: "reopened-task-select")
            try await press("notebook-convert", in: window, name: "task-to-note-native-action")
            try check("reverse-conversion-retains-content", record(converted)?.kind == "note" && record(converted)?.body == taskBody &&
                      state().records.filter { $0.id == converted }.count == 1,
                      "The task became a plain note using its existing identity and body.")
            try await press("notebook-copy", in: window, name: "copy-record-native-action")
            try check("clipboard-contains-record", NSPasteboard.general.string(forType: .string) == taskBody,
                      "The production copy action placed the selected body on this disposable runner's clipboard.")
            try await press("notebook-row-" + first.uuidString, in: window, name: "select-removal-fixture")
            try await press("notebook-delete", in: window, name: "delete-opens-confirmation")
            try check("delete-not-premature", record(first) != nil, "Opening deletion confirmation has not removed the record.")
            try await press("notebook-confirm-delete", in: window, name: "confirm-fixture-deletion")
            try check("only-selected-record-deleted", record(first) == nil && record(current)?.body == editedBody,
                      "The explicitly confirmed fixture was removed while the current record remained intact.")
            try saved("management-operations-autosaved")
            navigation.showNotebookLibrary(recordID: current)
            _ = openMainWindow()
            try await capture(window, "05-library")

            var overflowTasks: [UUID] = []
            for body in ["整理一份简短的作品清单", "预约周末的图书馆座位", "检查旧记录的迁移结果", "下周试试更紧凑的侧栏", "回看旅行途中记下的想法", "把重要的事情逐一完成"] {
                let seeded = modules.seedQuickNotesVerificationTask(body)
                try check("overflow-fixture-seeded", seeded != nil,
                          "Generated overflow fixture created through production persistence; not a native input claim.", kind: "labelled-fixture-setup")
                if let seeded { overflowTasks.append(seeded) }
            }
            let narrow = try await showSidebar(on: screen, width: 220)
            // The existing narrower host may legitimately put the third row
            // beyond the outer list viewport. The first wrapped fixture must
            // still be complete inside its own editor and visible with the first
            // task; this catches the interior clip without forcing list height.
            let firstTasks = [directTask] + Array(overflowTasks.prefix(1))
            let narrowTasksVisible = try await UnifiedWorkbenchAcceptance.fullyVisibleTextEditors(
                firstTasks.map { "quick-notes-task-editor-" + $0.uuidString },
                in: narrow, diagnostics: output, diagnosticName: "narrow-overflow-text-visibility.json")
            if !narrowTasksVisible { try await capture(narrow, "04-many-tasks-narrow-failed") }
            try check("narrow-overflow-native-text-visible", narrowTasksVisible,
                      "At 220 pt, the directly entered task and the first labelled overflow fixture retain their complete laid-out text inside the actual native viewports; no resize or scrolling workaround.",
                      kind: "native-layout-geometry")
            try await capture(narrow, "04-many-tasks-narrow")
            let wide = try await showSidebar(on: screen, width: 420)
            try await capture(wide, "many-tasks-wide")
            try await capture(wide, "07-dark", dark: true)
            try await capture(window, "library-dark", dark: true)

            // Raw-value discovery keeps this acceptance source buildable on the
            // previous host. Only a host that actually supports both directions
            // can produce horizontal qualification and native images.
            if let top = SurfaceEdge(rawValue: "top"), let bottom = SurfaceEdge(rawValue: "bottom") {
                presentationScopes["horizontalNotes"] = "RUNNING"
                let beforeDirections = state()
                guard let savedSettings = host.configuration.displays[screen.id] else {
                    throw Failure("The isolated display has no saved presentation settings.")
                }
                do {
                    defer {
                        host.setDisplaySettings(savedSettings, id: screen.id)
                        edge.place(on: screen, primary: screen.id, content: .toolsOnly)
                        edge.presentIfNeeded()
                    }
                    for direction in [top, bottom] {
                        var settings = savedSettings
                        settings.edge = direction
                        settings.measures[.panelHeight] = .init(192)
                        host.setDisplaySettings(settings, id: screen.id)
                        edge.place(on: screen, primary: screen.id, content: .toolsOnly)
                        edge.presentIfNeeded()
                        guard let horizontal = edge.window, horizontal.isVisible else {
                            throw Failure("The production horizontal Notes window was unavailable.")
                        }
                        let name = "horizontal-" + direction.rawValue
                        let controls = try await UnifiedWorkbenchAcceptance.visibleAccessibilityControls(
                            ["quick-notes-new", "quick-notes-add-task"], in: horizontal,
                            diagnostics: output, name: name + "-controls")
                        let editor = notesEditor(in: horizontal)
                        let viewport = editor?.enclosingScrollView
                        let viewportVisible = viewport.map {
                            $0.window === horizontal && !$0.isHiddenOrHasHiddenAncestor &&
                            $0.bounds.width > 1 && $0.bounds.height > 1 &&
                            $0.visibleRect.insetBy(dx: -1, dy: -1).contains($0.bounds)
                        } ?? false
                        let expectedText = beforeDirections.activeRecordID.flatMap { id in
                            beforeDirections.records.first { $0.id == id }?.body
                        }
                        let textMatches = expectedText != nil && editor?.string == expectedText
                        let geometry: [String: Any] = ["edge": direction.rawValue,
                            "windowNumber": horizontal.windowNumber, "windowFrame": NSStringFromRect(horizontal.frame),
                            "editorViewport": viewport.map { NSStringFromRect($0.bounds) } ?? "missing",
                            "visibleViewport": viewport.map { NSStringFromRect($0.visibleRect) } ?? "missing",
                            "viewportVisible": viewportVisible, "textMatches": textMatches,
                            "evidenceKind": "Actual production window and native editor viewport on the real cloud display"]
                        try JSONSerialization.data(withJSONObject: geometry, options: [.prettyPrinted, .sortedKeys])
                            .write(to: output.appendingPathComponent(name + "-viewport.json"), options: .atomic)
                        if !(controls && viewportVisible && textMatches) { try await capture(horizontal, name + "-failed") }
                        try check(name + "-editor-and-controls", controls && viewportVisible && textMatches,
                                  "The unrotated production editor viewport and both action controls fit the actual horizontal window.",
                                  kind: "native-layout-geometry")
                        try check(name + "-retains-records", state() == beforeDirections,
                                  "Changing the existing display edge retained every record property and the current record identity.")
                        try await capture(horizontal, name)
                    }
                }
                try check("horizontal-display-settings-restored", host.configuration.displays[screen.id] == savedSettings,
                          "The exact display preferences from before horizontal verification were restored.")
                presentationScopes["horizontalNotes"] = "PASS"
            } else {
                presentationScopes["horizontalNotes"] = "NOT_AVAILABLE"
                checks.append(["check": "horizontal-notes-scope", "status": "NOT_AVAILABLE",
                    "detail": "This host does not expose both top and bottom edges. No horizontal pass or screenshot is claimed.",
                    "evidenceKind": "qualification-scope"])
            }

            let beforeHide = state()
            edge.hide()
            _ = openMainWindow()
            try saved("hide-and-window-switch-autosave")
            try check("hide-keeps-active-record", state() == beforeHide,
                      "Hiding the sidebar and activating the management window did not drop the draft.")
            host.handle(.setEnabled(BuiltinCatalog.memo, false))
            navigation.showNotebookLibrary(recordID: current)
            _ = openMainWindow()
            try check("disabled-history-remains", state() == beforeHide &&
                      host.registry.preferences.contains { $0.id == BuiltinCatalog.memo && !$0.enabled },
                      "Disabling the module retained its history and the management window's selected record.")
            try await capture(window, "library-module-disabled")

            await enableOnly([BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics,
                              BuiltinCatalog.memo, BuiltinCatalog.desktop])
            _ = modules.installLyricsVerificationState("playing")
            let full = try await showSidebar(on: screen, full: true)
            try check("spaces-outline-fixture-light", QuickNotesSpacesFixture.install(host: host, screen: screen),
                      "Controlled geometry-only window observations feed the production Spaces cards; no real window capture or dispatch.",
                      kind: "labelled-fixture-setup")
            try await capture(full, "06-full-sidebar")
            try check("spaces-outline-fixture-dark", QuickNotesSpacesFixture.install(host: host, screen: screen),
                      "Fresh controlled geometry-only observations keep the same production cards visible in dark mode.",
                      kind: "labelled-fixture-setup")
            try await capture(full, "full-sidebar-dark", dark: true)

            if SurfaceEdge(rawValue: "top") == nil || SurfaceEdge(rawValue: "bottom") == nil {
                presentationScopes["stowedNotes"] = "NOT_AVAILABLE"
                checks.append(["check": "stowed-notes-scope", "status": "NOT_AVAILABLE",
                    "detail": "The pre-V2 host has no qualified V2 stowed Notes presentation.",
                    "evidenceKind": "qualification-scope"])
            } else if UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("quick-notes-expand", in: full) {
                presentationScopes["stowedNotes"] = "RUNNING"
                let beforeExpansion = state()
                let priorVisibleWindows = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
                try await press("quick-notes-expand", in: full, name: "stowed-notes-native-expand")
                var expanded: NSWindow?
                for _ in 0..<25 {
                    expanded = NSApp.windows.first {
                        $0.isVisible && !priorVisibleWindows.contains($0.windowNumber) && notesEditor(in: $0) != nil
                    }
                    if expanded != nil { break }
                    try await Task.sleep(for: .milliseconds(80))
                }
                guard let expanded else { throw Failure("The observed stowed Notes entry did not open a native editor popover.") }
                let expectedText = beforeExpansion.activeRecordID.flatMap { id in
                    beforeExpansion.records.first { $0.id == id }?.body
                }
                try check("stowed-notes-same-editor-content", expectedText != nil && notesEditor(in: expanded)?.string == expectedText &&
                          state() == beforeExpansion,
                          "The actual visible popover displays the current record without creating or changing a record identity.")
                do {
                    let savedFullAppearance = full.appearance, savedMainAppearance = window.appearance
                    let savedExpandedAppearance = expanded.appearance
                    defer {
                        full.appearance = savedFullAppearance
                        window.appearance = savedMainAppearance
                        expanded.appearance = savedExpandedAppearance
                    }
                    // These are actual simultaneous windows. Only appearance is
                    // changed; the host still owns their placement and geometry.
                    full.appearance = NSAppearance(named: .aqua)
                    window.appearance = NSAppearance(named: .aqua)
                    try await capture(expanded, "stowed-notes-expanded")
                    try await captureDesktopContext([full, expanded], name: "full-sidebar-notes-expanded-light",
                        scope: "expandedNotesDesktopLight")
                    full.appearance = NSAppearance(named: .darkAqua)
                    window.appearance = NSAppearance(named: .darkAqua)
                    try await capture(expanded, "stowed-notes-expanded-dark", dark: true)
                    try await captureDesktopContext([full, expanded], name: "full-sidebar-notes-expanded-dark",
                        scope: "expandedNotesDesktopDark")
                }
                let outsideClick = try await UnifiedWorkbenchAcceptance.clickContentCenter(in: window,
                    diagnostics: output, name: "stowed-notes-outside-click")
                for _ in 0..<25 {
                    if !expanded.isVisible { break }
                    try await Task.sleep(for: .milliseconds(80))
                }
                try check("stowed-notes-native-dismiss", outsideClick && !expanded.isVisible,
                          "A native click in the existing main window dismissed the real Notes popover.", kind: "appkit-mouse-input")
                try check("stowed-notes-preserves-records", state() == beforeExpansion,
                          "Expanding and dismissing the actual stowed Notes surface retained all records and the current identity.")
                presentationScopes["stowedNotes"] = "PASS"
            } else {
                presentationScopes["stowedNotes"] = "NOT_REQUIRED"
                checks.append(["check": "stowed-notes-scope", "status": "NOT_REQUIRED",
                    "detail": "The actual full-sidebar accessibility tree exposes no stowed Notes entry in this composition. No expansion pass is claimed.",
                    "evidenceKind": "qualification-scope"])
            }
            host.bus.resetDesktopSession()
            try check("one-management-window", NSApp.windows.filter {
                $0.isVisible && $0.styleMask.contains(.titled)
            }.count == 1, "All module and record routes retained the single management window.")

            edge.hide()
            var temporarySettings = host.panelPresentationSettings(on: screen.id)
            temporarySettings.fullscreenTools.enabled = true
            host.setDisplaySettings(temporarySettings, id: screen.id)
            try check("temporary-tools-opt-in-fixture", host.panelPresentationSettings(on: screen.id).fullscreenTools.enabled,
                      "The isolated display opts into the existing fullscreen tool workspace through production settings; not a native settings-control input claim.",
                      kind: "labelled-fixture-setup")
            tools.show(on: screen, expanded: .workspace, open: { _ in }, close: {})
            guard let temporary = tools.window, temporary.isVisible else {
                throw Failure("Production temporary tools workspace was unavailable.")
            }
            try await capture(temporary, "08-temporary-tools-workspace")
            try check("temporary-tools-share-records", state().records.contains { $0.id == current && $0.body == editedBody },
                      "The production temporary workspace uses the existing domain instance; no real fullscreen transition claimed.")
            tools.hide()
            try saved("final-ui-disk-readback")
            try saveExpected()
            for row in originalPreferences { host.handle(.setEnabled(row.id, row.enabled)) }
            receipt("PASS")
        } catch {
            receipt("FAIL", error: error.localizedDescription)
            tools.hide()
            edge.hide()
            throw error
        }
        tools.hide()
        edge.hide()
        _ = panel
    }
}
#endif
