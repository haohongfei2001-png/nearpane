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
              ["ui", "usage", "readback", "crash-write", "crash-readback", "migration"].contains(mode) else {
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
        func textEditors(in target: NSWindow) -> [NSTextView] {
            var editors: [NSTextView] = []
            var pending = target.contentView.map { [$0] } ?? []
            while let view = pending.popLast() {
                if let editor = view as? NSTextView { editors.append(editor) }
                pending.append(contentsOf: view.subviews)
            }
            return editors
        }
        func notesEditor(in target: NSWindow) -> NSTextView? {
            textEditors(in: target).first { $0.accessibilityIdentifier() == "quick-notes-editor" }
        }
        func taskEditors(in target: NSWindow) -> [NSTextView] {
            textEditors(in: target).filter { $0.accessibilityIdentifier().hasPrefix("quick-notes-task-editor-") }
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
                "inputScope": "In-process native AX button presses, observed AppKit context-menu actions, actual NSTextView input after AppKit mouse dispatch and hit-tested AppKit wheel responder dispatch; no model fallback can pass input checks",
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
        func verifyTaskDisclosure(_ expanded: Bool, in target: NSWindow, name: String) async throws {
            var matches = false
            var previousFrame: NSRect?
            var stableSamples = 0
            var observations: [[String: Any]] = []
            for attempt in 0..<20 {
                target.contentView?.layoutSubtreeIfNeeded()
                let hasEntry = UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("quick-notes-add-task", in: target)
                let hasToggle = UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("quick-notes-toggle-tasks", in: target)
                let tasks = taskEditors(in: target)
                matches = hasToggle && hasEntry == expanded && (expanded || tasks.isEmpty)
                let frame = target.frame
                let settled = previousFrame.map {
                    abs($0.minX - frame.minX) <= 1 && abs($0.minY - frame.minY) <= 1 &&
                        abs($0.width - frame.width) <= 1 && abs($0.height - frame.height) <= 1
                } ?? false
                stableSamples = matches && settled ? stableSamples + 1 : 0
                previousFrame = frame
                observations.append(["attempt": attempt, "windowFrame": NSStringFromRect(frame),
                    "disclosurePresent": hasToggle, "addTaskPresent": hasEntry,
                    "taskEditorCount": tasks.count, "noteEditorPresent": notesEditor(in: target) != nil,
                    "matchesExpectedState": matches, "stableSamples": stableSamples])
                if stableSamples >= 2 { break }
                try await Task.sleep(for: .milliseconds(80))
            }
            let passed = matches && stableSamples >= 2
            let diagnostic: [String: Any] = ["expectedExpanded": expanded, "passed": passed,
                "windowNumber": target.windowNumber, "observations": observations,
                "evidenceKind": "Observed native disclosure controls, editor tree and stable window frames; no model state write"]
            try JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent(name + "-disclosure.json"), options: .atomic)
            if !passed { try? await capture(target, name + "-failed") }
            try check(name, passed,
                      expanded ? "The inline task region and its add action appear only after the disclosure action."
                        : "The same board exposes its disclosure button with no task editor, task preview or add-task row while closed.",
                      kind: "native-accessibility-and-view-tree")
        }
        func revealTemporaryTaskControls(in target: NSWindow, name: String) async throws {
            var lastFrame = target.frame, settled = 0
            for _ in 0..<20 {
                try await Task.sleep(for: .milliseconds(80))
                target.contentView?.layoutSubtreeIfNeeded()
                let frame = target.frame
                settled = frame == lastFrame ? settled + 1 : 0
                lastFrame = frame
                if settled >= 2 { break }
            }
            guard settled >= 2 else { throw Failure("The temporary workspace did not settle before wheel input.") }
            let note = notesEditor(in: target)
            var ancestor = note?.superview
            var outer: NSScrollView?
            while let view = ancestor {
                if let scroll = view as? NSScrollView { outer = scroll }
                ancestor = view.superview
            }
            guard let outer, outer.window === target, let content = target.contentView,
                  let mainScreen = NSScreen.screens.first else {
                throw Failure("The temporary board has no retained native outer scroll view.")
            }
            let clip = outer.contentView
            let visible = clip.visibleRect.intersection(clip.bounds)
            var candidateY: [CGFloat] = []
            if let noteViewport = note?.enclosingScrollView {
                let noteVisible = clip.convert(noteViewport.bounds, from: noteViewport).intersection(visible)
                if !noteVisible.isEmpty { candidateY.append(noteVisible.midY) }
            }
            candidateY += [visible.minY + 8, visible.maxY - 8, visible.midY]
            var point = NSPoint.zero
            var hit: NSView? = nil
            var hitRoutesToOuter = false
            var hitObservations: [[String: Any]] = []
            for y in candidateY {
                point = clip.convert(NSPoint(x: visible.minX + 8, y: y), to: nil)
                hit = content.hitTest(content.convert(point, from: nil))
                var ancestor = hit
                while let view = ancestor, !(view is NSScrollView) { ancestor = view.superview }
                hitRoutesToOuter = ancestor === outer
                hitObservations.append(["windowPoint": NSStringFromPoint(point),
                    "hitView": hit.map { String(reflecting: Swift.type(of: $0)) } ?? "missing",
                    "nearestScrollIsOuter": hitRoutesToOuter])
                if hitRoutesToOuter { break }
            }
            let screenPoint = target.convertPoint(toScreen: point)
            let moved = await UnifiedWorkbenchAcceptance.movePointer(to: screenPoint)
            let beforeFrame = target.frame, beforeOrigin = clip.bounds.origin, beforeRecords = state()
            var dispatched: [[String: Any]] = []
            var controlsVisible = false
            if moved && hitRoutesToOuter, let hit {
                for _ in 0..<3 {
                    guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                        wheelCount: 1, wheel1: -120, wheel2: 0, wheel3: 0) else {
                        throw Failure("Could not construct the native wheel input.")
                    }
                    event.location = CGPoint(x: screenPoint.x, y: mainScreen.frame.maxY - screenPoint.y)
                    guard let wheel = NSEvent(cgEvent: event), wheel.type == .scrollWheel,
                          wheel.scrollingDeltaY.isFinite, wheel.scrollingDeltaY < 0 else {
                        throw Failure("Could not construct the public AppKit wheel event.")
                    }
                    dispatched.append(["deltaY": wheel.scrollingDeltaY,
                        "preciseDeltas": wheel.hasPreciseScrollingDeltas,
                        "responder": String(reflecting: Swift.type(of: hit)),
                        "targetWindowNumber": hit.window?.windowNumber ?? -1])
                    // Use the real hit view's public AppKit responder path. This
                    // is an in-process input test, not system HID injection.
                    hit.scrollWheel(with: wheel)
                    try await Task.sleep(for: .milliseconds(250))
                    target.contentView?.layoutSubtreeIfNeeded()
                    controlsVisible = ["quick-notes-toggle-tasks", "quick-notes-add-task"].allSatisfy {
                        guard let frame = UnifiedWorkbenchAcceptance.nativeControlFrame($0, in: target) else { return false }
                        return target.frame.insetBy(dx: -1, dy: -1).contains(frame)
                    }
                    if controlsVisible { break }
                }
            }
            let changed = abs(clip.bounds.origin.y - beforeOrigin.y) > 1
            let passed = hitRoutesToOuter && !dispatched.isEmpty && changed && controlsVisible &&
                target.frame == beforeFrame && state() == beforeRecords
            let diagnostic: [String: Any] = ["passed": passed, "windowNumber": target.windowNumber,
                "hitView": hit.map { String(reflecting: Swift.type(of: $0)) } ?? "missing",
                "nearestScrollIsOuter": hitRoutesToOuter, "hitObservations": hitObservations,
                "nativeWheelDispatches": dispatched, "systemHIDInjection": false,
                "windowPoint": NSStringFromPoint(point), "beforeOrigin": NSStringFromPoint(beforeOrigin),
                "afterOrigin": NSStringFromPoint(clip.bounds.origin), "beforeWindowFrame": NSStringFromRect(beforeFrame),
                "afterWindowFrame": NSStringFromRect(target.frame), "controlsVisible": controlsVisible,
                "recordsUnchanged": state() == beforeRecords, "frameOrScrollOverride": false,
                "evidenceKind": "In-process public AppKit wheel responder dispatch at the hit-tested outer gutter; native clip-origin readback"]
            try JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent(name + ".json"), options: .atomic)
            try check(name, passed,
                      "Hit-tested AppKit wheel responder input reveals both task controls through the existing workspace scroller without resizing the window or changing records.",
                      kind: "in-process-appkit-scroll-input-and-layout")
        }
        func toggleTasks(_ expanded: Bool, in target: NSWindow, name: String,
                         revealTemporaryOverflow: Bool = false) async throws {
            let before = state()
            let visibleWindows = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
            try await press("quick-notes-toggle-tasks", in: target, name: name + "-native-press")
            if revealTemporaryOverflow {
                try await revealTemporaryTaskControls(in: target, name: name + "-native-scroll")
            }
            try await verifyTaskDisclosure(expanded, in: target, name: name + "-inline-state")
            try check(name + "-same-window-and-records", state() == before &&
                      Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber)).isSubset(of: visibleWindows) &&
                      !UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("quick-notes-expand", in: target),
                      "Disclosure changes presentation inside the retained board; it creates no window or record, and changes no persisted property.")
        }
        func verifyTasksBelowActions(_ task: UUID, in target: NSWindow, name: String) async throws {
            var observations: [String: Any] = [:]
            var fits = false
            for _ in 0..<20 {
                target.contentView?.layoutSubtreeIfNeeded()
                if let action = UnifiedWorkbenchAcceptance.nativeControlFrame("quick-notes-toggle-tasks", in: target),
                   let editor = taskEditors(in: target).first(where: {
                       $0.accessibilityIdentifier() == "quick-notes-task-editor-" + task.uuidString
                   }), let viewport = editor.enclosingScrollView {
                    let frame = target.convertToScreen(viewport.convert(viewport.bounds, to: nil))
                    // Public AppKit screen coordinates increase upwards.
                    fits = !viewport.isHiddenOrHasHiddenAncestor && frame.maxY <= action.minY + 1 &&
                        target.frame.insetBy(dx: -1, dy: -1).contains(frame)
                    observations = ["actionFrame": NSStringFromRect(action), "taskViewport": NSStringFromRect(frame),
                        "windowFrame": NSStringFromRect(target.frame), "windowNumber": target.windowNumber,
                        "passed": fits, "frameOrScrollOverride": false,
                        "evidenceKind": "Actual AppKit screen frames: task viewport below the inline disclosure control"]
                }
                if fits { break }
                try await Task.sleep(for: .milliseconds(80))
            }
            try JSONSerialization.data(withJSONObject: observations, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent(name + ".json"), options: .atomic)
            try check(name, fits, "The actual task editor is below the board's action row in the same visible native window.",
                      kind: "native-layout-geometry")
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

            if mode == "usage" {
                let number = sidebar.windowNumber
                let screenCount = SystemScreens.geometry().count
                try check("single-screen-empty-board", screenCount == 1 && state().records.isEmpty &&
                          state().activeRecordID == nil && modules.quickNotesVerificationPriority == 5,
                          "Observed the idle production board on one display with a fresh notebook.")
                try await verifyTaskDisclosure(false, in: sidebar, name: "idle-task-list-collapsed")
                for openTasks in [false, true] {
                    let trial = openTasks ? "open-tasks" : "closed-tasks"
                    try await press("quick-notes-start", in: sidebar, name: trial + "-start-note")
                    let body = "原位结束记录 " + trial
                    try await type(body, id: "quick-notes-editor", in: sidebar, name: trial + "-type")
                    guard let active = state().activeRecordID else { throw Failure("The actual editor has no record.") }
                    try check(trial + "-editing-priority", modules.quickNotesVerificationPriority == 3 && record(active)?.body == body,
                              "Native editing entered the in-use allocation priority for this record.")
                    if openTasks { try await toggleTasks(true, in: sidebar, name: "open-tasks-before-ending") }
                    let menuEvidence = output.appendingPathComponent(trial, isDirectory: true)
                    try FileManager.default.createDirectory(at: menuEvidence, withIntermediateDirectories: true)
                    let invoked = try await UnifiedWorkbenchAcceptance.pressContextMenuItem("结束当前记录",
                        editorIdentifier: "quick-notes-editor", in: sidebar, diagnostics: menuEvidence)
                    try check(trial + "-end-menu", invoked, "The production editor dispatched its End menu action.",
                              kind: "appkit-context-menu-action")
                    try await verifyTaskDisclosure(openTasks, in: sidebar, name: trial + "-retains-task-disclosure")
                    try check(trial + "-end-priority", state().activeRecordID == nil && record(active)?.body == body &&
                              modules.quickNotesVerificationPriority == (openTasks ? 3 : 5) &&
                              sidebar.windowNumber == number && sidebar.isVisible && notesEditor(in: sidebar) == nil,
                              "The original board retained the saved record and reported the priority for its remaining work.")
                    try saved(trial + "-durable")
                    if openTasks {
                        try await toggleTasks(false, in: sidebar, name: "close-last-open-task-list")
                        try check("closing-last-task-list-idles-board", modules.quickNotesVerificationPriority == 5 &&
                                  state().records.count == 2 && record(active)?.body == body,
                                  "Closing the task list returned the original board to idle and preserved both records.")
                    }
                }
                receipt("PASS")
                edge.hide()
                return
            }

            if mode == "readback" || mode == "crash-readback" {
                let expected = try JSONDecoder().decode(QuickNotesVerificationState.self, from: Data(contentsOf: stateFile))
                try check("separate-process-state-restored", state() == expected,
                          "The separately launched packaged Host restored exact record IDs, contents, properties and active note.")
                try saved("separate-process-disk-readback")
                try await verifyTaskDisclosure(false, in: sidebar, name: "relaunch-keeps-task-list-closed")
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
                try await verifyTaskDisclosure(false, in: sidebar, name: "migrated-tasks-do-not-auto-expand")
                try await capture(sidebar, "legacy-migration-sidebar")
                try await toggleTasks(true, in: sidebar, name: "migration-explicit-task-disclosure")
                try await capture(sidebar, "legacy-migration-tasks-open")
                navigation.showNotebookLibrary()
                _ = openMainWindow()
                try await capture(window, "legacy-migration-library")
                receipt("PASS")
                edge.hide()
                return
            }

            try check("fresh-profile-empty", state().records.isEmpty && state().activeRecordID == nil,
                      "Fresh Nearpane profile has no note or task and requires no additional setup.")
            try await verifyTaskDisclosure(false, in: sidebar, name: "fresh-profile-task-list-closed")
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
            try await verifyTaskDisclosure(false, in: sidebar, name: "conversion-does-not-auto-expand-tasks")
            try await capture(sidebar, "02a-converted-task-disclosure-closed")
            try await toggleTasks(true, in: sidebar, name: "explicit-task-disclosure")
            try await verifyTasksBelowActions(converted, in: sidebar, name: "tasks-expand-downwards")
            try await capture(sidebar, "tasks-only")

            // The active thought and explicitly opened tasks share one board.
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
            try await toggleTasks(false, in: sidebar, name: "recollapse-keeps-current-note-and-tasks")
            try await capture(sidebar, "03a-note-and-tasks-recollapsed")
            try await toggleTasks(true, in: sidebar, name: "reopen-same-inline-tasks")
            try await verifyTasksBelowActions(converted, in: sidebar, name: "combined-tasks-below-note-actions")

            try await press("quick-notes-toggle-" + converted.uuidString, in: sidebar, name: "complete-task-native-action")
            try check("task-completion-stored", record(converted)?.isCompleted == true && record(converted)?.completedAt != nil,
                      "The original task is completed and records a completion date.")
            try await Task.sleep(for: .milliseconds(800))
            try await capture(sidebar, "task-completed-feedback-settled")
            _ = await UnifiedWorkbenchAcceptance.movePointer(to: NSPoint(
                x: screen.frame.x + screen.frame.width / 2,
                y: screen.frame.y + screen.frame.height / 2))
            let libraryHovered = await UnifiedWorkbenchAcceptance.movePointer(to: NSPoint(x: sidebar.frame.midX, y: sidebar.frame.midY))
            let libraryControlVisible = try await UnifiedWorkbenchAcceptance.visibleAccessibilityControls(
                ["quick-notes-open-library"], in: sidebar, diagnostics: output, name: "sidebar-library-hover-control")
            try check("sidebar-library-native-hover", libraryHovered && libraryControlVisible,
                      "The real pointer entered the card, and its hover-only library control appeared with an enabled, visible native frame before being pressed.",
                      kind: "native-pointer-and-accessibility-geometry")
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
                            ["quick-notes-new", "quick-notes-toggle-tasks", "quick-notes-add-task"], in: horizontal,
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
                                  "The unrotated production editor viewport, disclosure control and inline add action fit the actual horizontal window.",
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

            // The preceding input and horizontal scenes explicitly left the
            // shared task region open. Establish the next scene's closed state
            // through its real retained control before adding other modules;
            // absence from a transient AX tree is not proof of a closed list.
            guard let lifecycleSidebar = edge.window, lifecycleSidebar.isVisible else {
                throw Failure("The retained Notes sidebar is unavailable before lifecycle verification.")
            }
            try await verifyTaskDisclosure(true, in: lifecycleSidebar, name: "pre-lifecycle-retains-open-task-region")
            try await toggleTasks(false, in: lifecycleSidebar, name: "close-task-region-before-lifecycle")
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
            try await verifyTaskDisclosure(false, in: full, name: "full-sidebar-keeps-direct-note-board")
            try check("full-sidebar-has-no-module-preview-entry", notesEditor(in: full) != nil &&
                      !UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("quick-notes-expand", in: full) &&
                      !UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("voice-expand", in: full) &&
                      !UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("lyrics-expand", in: full),
                      "Space pressure retains the actual note editor and direct module boards; no module preview entry is exposed.",
                      kind: "native-accessibility-and-view-tree")
            guard let hoverViewport = notesEditor(in: full)?.enclosingScrollView else {
                throw Failure("The in-place note editor has no real viewport for hover verification.")
            }
            let hoverState = state()
            let hoverWindows = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
            let hoverFrame = full.convertToScreen(hoverViewport.convert(hoverViewport.bounds, to: nil))
            let hoverMoved = await UnifiedWorkbenchAcceptance.movePointer(to: NSPoint(x: hoverFrame.midX, y: hoverFrame.midY))
            try await verifyTaskDisclosure(false, in: full, name: "hover-keeps-task-region-closed")
            try check("hover-keeps-one-inline-note-board", hoverMoved && state() == hoverState &&
                      notesEditor(in: full) != nil &&
                      Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber)).isSubset(of: hoverWindows),
                      "Moving the real pointer over the actual note editor opens no preview window and does not expand tasks or change records.",
                      kind: "native-pointer-and-window-observation")
            // The earlier task-to-note action intentionally activated that
            // converted identity. Library selection alone did not replace it.
            let beforeFullEdit = state()
            guard let fullActiveRecordID = beforeFullEdit.activeRecordID,
                  let priorLibraryRecord = record(current) else {
                throw Failure("The existing active note or earlier library note is missing before inline editing.")
            }
            try check("full-sidebar-resumes-converted-note", fullActiveRecordID == converted &&
                      fullActiveRecordID != current && record(fullActiveRecordID)?.kind == "note" &&
                      priorLibraryRecord.body == editedBody,
                      "The same-identity task-to-note conversion remains the active sidebar note; selecting history did not replace it or modify the earlier library note.")
            let fullBody = "想法就在这张板上继续。\n需要行动时，再展开下面的待办。"
            try await type(fullBody, id: "quick-notes-editor", in: full, name: "full-sidebar-direct-native-edit")
            try check("full-sidebar-direct-edit-retains-identity", record(fullActiveRecordID)?.body == fullBody &&
                      state().activeRecordID == fullActiveRecordID,
                      "Mouse input reached the compressed, original sidebar editor and updated its existing record without opening another surface.")
            try check("full-sidebar-direct-edit-preserves-other-records", record(current) == priorLibraryRecord &&
                      state().records.filter { $0.id != fullActiveRecordID } ==
                          beforeFullEdit.records.filter { $0.id != fullActiveRecordID },
                      "Every other record retains its exact identity, content and metadata, including the earlier note edited in the library.")
            try saved("full-sidebar-direct-edit-autosaved")
            try await capture(full, "06-full-sidebar-tasks-closed")
            try await toggleTasks(true, in: full, name: "full-sidebar-open-tasks-in-place")
            let fullControls = try await UnifiedWorkbenchAcceptance.visibleAccessibilityControls(
                ["quick-notes-new", "quick-notes-toggle-tasks", "quick-notes-add-task"],
                in: full, diagnostics: output, name: "full-sidebar-inline-controls")
            try check("full-sidebar-inline-controls-visible", fullControls,
                      "The existing sidebar itself exposes the note, task disclosure and task creation controls under multi-module pressure.",
                      kind: "native-layout-geometry")
            try await verifyTasksBelowActions(directTask, in: full, name: "full-sidebar-tasks-expand-downwards")
            try await type("晚上给家里打个电话", id: "quick-notes-task-editor-" + directTask.uuidString,
                           in: full, name: "full-sidebar-inline-task-native-edit")
            try check("full-sidebar-task-edit-retains-identity", record(directTask)?.body == "晚上给家里打个电话" &&
                      record(directTask)?.kind == "task" && record(directTask)?.isCompleted == false,
                      "The expanded task is edited directly inside the same multi-module board and preserves its identity and unfinished state.")
            try saved("full-sidebar-inline-task-autosaved")
            let outsideState = state()
            let outsideWindows = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
            let outsideClick = try await UnifiedWorkbenchAcceptance.clickContentCenter(in: window,
                diagnostics: output, name: "inline-tasks-outside-click")
            try await verifyTaskDisclosure(true, in: full, name: "outside-click-keeps-inline-tasks-open")
            try check("outside-click-retains-inline-board", outsideClick && state() == outsideState &&
                      Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber)).isSubset(of: outsideWindows),
                      "A real click in the existing management window leaves tasks expanded in the same sidebar with all record properties unchanged.",
                      kind: "appkit-mouse-input-and-window-observation")
            try await capture(full, "06a-full-sidebar-tasks-open")
            try await captureDesktopContext([full], name: "full-sidebar-inline-light-desktop", scope: "inlineNotesDesktopLight")
            try check("spaces-outline-fixture-dark", QuickNotesSpacesFixture.install(host: host, screen: screen),
                      "Fresh controlled geometry-only observations keep the same production cards visible in dark mode.",
                      kind: "labelled-fixture-setup")
            try await capture(full, "full-sidebar-inline-dark", dark: true)
            try await captureDesktopContext([full], name: "full-sidebar-inline-dark-desktop", scope: "inlineNotesDesktopDark")
            try await toggleTasks(false, in: full, name: "full-sidebar-recollapse-same-board")
            try await capture(full, "full-sidebar-tasks-recollapsed", dark: true)
            presentationScopes["inlineNotes"] = "PASS"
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
            try await verifyTaskDisclosure(false, in: temporary, name: "temporary-tools-task-region-closed")
            try await capture(temporary, "08-temporary-tools-workspace")
            try await toggleTasks(true, in: temporary, name: "temporary-tools-inline-task-disclosure",
                                  revealTemporaryOverflow: true)
            try await capture(temporary, "08a-temporary-tools-tasks-open")
            try check("temporary-tools-share-records", state().activeRecordID == fullActiveRecordID &&
                      record(fullActiveRecordID)?.body == fullBody && record(current) == priorLibraryRecord,
                      "The production temporary workspace retains the actual active note and its updated body, alongside the unchanged earlier library note; no real fullscreen transition claimed.")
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
