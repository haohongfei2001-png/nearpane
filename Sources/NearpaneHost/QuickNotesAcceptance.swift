#if DEBUG && canImport(SaytileKit) && canImport(RiftletCore)
import AppKit
import Foundation
import NearpaneCore
import NearpaneUI

/// Isolated acceptance for the one-document timeline. All generated content is a fixture.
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
            throw Failure("Continuous notebook acceptance requires the isolated native profile.")
        }
        let root = session.directory.appendingPathComponent("quick-notes", isDirectory: true)
        let output = root.appendingPathComponent(mode, isDirectory: true)
        let notebookDirectory = session.support.appendingPathComponent("Nearpane", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let expectedURL = root.appendingPathComponent(mode.hasPrefix("crash") ? "crash-expected.json" : "expected.json")
        var checks: [[String: Any]] = []
        var screenshots: [[String: Any]] = []
        var receiptWritten = false
        defer { if !receiptWritten { writeReceipt("FAIL", error: "Acceptance did not complete.") } }

        func state() -> QuickNotesVerificationState { modules.quickNotesVerificationState }

        // Blank additions exist only as editable drafts. Identify the new row
        // through its actual input focus, then require that same ID to be
        // committed by the first native edit and survive readback.
        func focusedDraftID(in main: NSWindow, checkName: String) async throws -> UUID {
            let prefix = "task-board-editor-"
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            repeat {
                if let editor = main.firstResponder as? NSTextView, editor.isEditable,
                   editor.accessibilityIdentifier().hasPrefix(prefix),
                   let id = UUID(uuidString: String(editor.accessibilityIdentifier().dropFirst(prefix.count))) {
                    try check(checkName, editor.string.isEmpty && !state().records.contains { $0.id == id },
                        "The new task owns input focus and has no committed empty record.", evidence: "AppKit-NSTextView-input")
                    return id
                }
                try await Task.sleep(for: .milliseconds(20))
            } while ContinuousClock.now < deadline
            throw Failure("Adding a task did not focus a native task editor.")
        }

        func enableTaskRepository() async throws {
            let result = await host.handle(.setEnabled(BuiltinCatalog.tasks, true))
            guard result == .accepted,
                  host.registry.preferences.contains(where: { $0.id == BuiltinCatalog.tasks && $0.enabled }) else {
                throw Failure("The isolated acceptance profile could not enable the independent task module.")
            }
        }

        func waitForAutomaticSaving() async throws {
            // Observe the ordinary background writer; do not call a graceful
            // flush or create a snapshot before the separate SIGKILL process.
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while state().hasUnsavedChanges && state().readable && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        func check(_ name: String, _ passed: Bool, _ detail: String,
                   evidence: String = "continuous-notebook-state") throws {
            checks.append(["check": name, "passed": passed, "detail": detail, "evidenceKind": evidence])
            guard passed else { throw Failure(name + ": " + detail) }
        }

        func writeReceipt(_ status: String, error: String? = nil) {
            var value: [String: Any] = [
                "schema": 1,
                "status": status,
                "mode": mode,
                "notebookID": state().notebookID.uuidString,
                "dayKeys": state().dayKeys,
                "recordCount": state().records.count,
                "undatedRecordCount": state().undatedRecordIDs.count,
                "readable": state().readable,
                "hasUnsavedChanges": state().hasUnsavedChanges,
                "checks": checks,
                "screenshots": screenshots,
                "inputEvidence": "Native AppKit NSTextView input and accessibility button presses; no direct model write can satisfy the UI input check"
            ]
            if let error { value["error"] = error }
            if let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) {
                try? bytes.write(to: output.appendingPathComponent("native-quick-notes-receipt.json"), options: .atomic)
            }
        }

        func persistExpected() throws {
            try JSONEncoder().encode(state()).write(to: expectedURL, options: .atomic)
        }

        func compareExpected() throws {
            let expected = try JSONDecoder().decode(QuickNotesVerificationState.self, from: Data(contentsOf: expectedURL))
            try check("complete-timeline-readback", state() == expected,
                "A fresh Host process reproduced notebook identity, day order, block identity, original placement, body, task state and completion time.")
        }

        func activateForReadback() throws {
            try check("explicit-notebook-activation", modules.quickNotesActivate(),
                "Opening the notebook commits recovery deferred while the module was inactive.")
            try check("activated-recovery-committed", state().readable && !state().hasUnsavedChanges,
                "Explicit activation completes the recovered journal snapshot without leaving dirty state.")
        }

        switch mode {
        case "ui":
            _ = host // The app lifecycle starts the Host before this native acceptance hook.
            try await enableTaskRepository()
            try check("empty-notebook-has-no-date-placeholder", state().records.filter { $0.kind == "note" }.isEmpty,
                "Opening an unused notebook must not manufacture a dated record.")
            navigation.showNotebookLibrary()
            let main = openMainWindow() ?? window
            main.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(350))

            let firstText = "Nearpane 连续记事本原生输入\n第一段正文保留在当天时间轴中。\n中文输入法与连续换行必须正常工作。"
            let typed = try await UnifiedWorkbenchAcceptance.replaceText(firstText,
                identifier: "notebook-editor-document", in: main, diagnostics: output)
            let firstID = try require(state().records.first(where: { $0.kind == "note" })?.id,
                "The first actual native edit did not create its dated content.")
            try check("native-text-input", typed && state().records.first(where: { $0.id == firstID })?.body == firstText,
                "Real mouse-focused NSTextView received native insertText and persisted the resulting text.", evidence: "AppKit-NSTextView-input")
            guard typed else { throw Failure("Native text input did not reach the timeline editor.") }
            let editorID = "notebook-editor-document"
            let marked = try UnifiedWorkbenchAcceptance.beginMarkedText("zhong", identifier: editorID, in: main, diagnostics: output)
            try check("native-marked-text", marked, "The production NSTextView retains a live marked-text composition.", evidence: "NSTextInputClient")
            let committed = try await UnifiedWorkbenchAcceptance.commitMarkedText("中", identifier: editorID, in: main, diagnostics: output)
            try check("native-marked-text-commit", committed && state().records.first(where: { $0.id == firstID })?.body == firstText + "中",
                "Committing the native marked range stores only the final Chinese text.", evidence: "NSTextInputClient")

            navigation.showNotebookLibrary("tasks")
            try await Task.sleep(for: .milliseconds(150))
            let addTask = try await UnifiedWorkbenchAcceptance.press("tasks-add", in: main, diagnostics: output)
            try check("task-insertion-control", addTask, "The independent task repository creates a task without changing notebook paragraphs.", evidence: "native-accessibility-press")
            let taskID = try await focusedDraftID(in: main, checkName: "new-task-focus")

            let taskText = "Nearpane 原生待办验收"
            let typedTask = try await UnifiedWorkbenchAcceptance.replaceText(taskText,
                identifier: "task-board-editor-" + taskID.uuidString, in: main, diagnostics: output)
            try check("native-task-text-input", typedTask && state().records.first(where: { $0.id == taskID })?.body == taskText,
                "Task text was entered through its production NSTextView.", evidence: "AppKit-NSTextView-input")
            guard typedTask else { throw Failure("Native task input failed.") }

            let toggled = try await UnifiedWorkbenchAcceptance.press("task-board-toggle-" + taskID.uuidString,
                in: main, diagnostics: output)
            try check("task-completion-in-place", toggled && state().records.first(where: { $0.id == taskID })?.isCompleted == true,
                "Completion keeps the task identity while it leaves the unfinished filter.", evidence: "native-accessibility-press")
            guard toggled else { throw Failure("Task completion control was not operable.") }
            let undone = try await UnifiedWorkbenchAcceptance.press("tasks-undo-completion", in: main, diagnostics: output)
            let restored = state().records.first { $0.id == taskID }
            try check("task-completion-undo", undone && restored?.body == taskText && restored?.isCompleted == false,
                "The visible undo action restores the same unfinished task and its text.", evidence: "native-accessibility-press")
            guard undone, restored?.isCompleted == false else { throw Failure("Task completion undo failed.") }
            let completedAgain = try await UnifiedWorkbenchAcceptance.press("task-board-toggle-" + taskID.uuidString,
                in: main, diagnostics: output)
            try check("task-completion-after-undo", completedAgain && state().records.first(where: { $0.id == taskID })?.isCompleted == true,
                "The original control is available again without leaving the current filter.", evidence: "native-accessibility-press")

            navigation.showNotebookLibrary()
            try await Task.sleep(for: .milliseconds(150))
            let tailID = firstID
            let tailText = firstText + "中\n处理独立待办后继续书写。"
            let typedTail = try await UnifiedWorkbenchAcceptance.replaceText(tailText,
                identifier: "notebook-editor-document", in: main, diagnostics: output)
            try check("continue-after-task", typedTail && state().records.first(where: { $0.id == tailID })?.body == tailText,
                "Writing resumes in the same notebook paragraph after using the independent task repository.", evidence: "AppKit-NSTextView-input")
            guard typedTail else { throw Failure("Could not continue writing after the task.") }

            let today = try await UnifiedWorkbenchAcceptance.press("notebook-jump-today", in: main, diagnostics: output)
            try check("return-to-latest", today, "The main reader returns to the writing position without creating an empty dated paragraph.", evidence: "native-accessibility-press")

            let notes = state().records.filter { $0.kind == "note" }
            let tasks = state().records.filter { $0.kind == "task" }
            try check("separate-notebook-and-task-domains",
                notes.map(\.id) == [firstID] && tasks.map(\.id) == [taskID] && tasks.first?.isCompleted == true,
                "Task insertion and completion preserve the notebook paragraph and its original identity.")
            try check("notebook-search-excludes-tasks",
                modules.quickNotesSearch("原生输入").contains(firstID) &&
                !modules.quickNotesSearch("原生待办").contains(taskID),
                "The notebook repository searches prose; tasks have their own repository search.")
            if ProcessInfo.processInfo.environment["NEARPANE_RUN_REPEAT_WORKFLOW"] == "1" {
                for round in 1...4 {
                    navigation.showScreenshotArchive()
                    try await Task.sleep(for: .milliseconds(250))
                    try check("repeat-screenshot-route-\(round)", navigation.selectedPageIdentifier == "screenshotArchive" && main.isKeyWindow,
                        "The native screenshot library opens in the same key window.")
                    if round == 1 {
                        _ = try await UnifiedWorkbenchAcceptance.capture(main, name: "repeat-screenshot-library", to: output)
                    }
                    navigation.showNotebookLibrary("tasks")
                    try await Task.sleep(for: .milliseconds(250))
                    try check("repeat-task-state-\(round)", state().records.first(where: { $0.id == taskID })?.body == taskText
                        && state().records.first(where: { $0.id == taskID })?.isCompleted == true,
                        "The same completed task remains after leaving the screenshot library.")
                    navigation.showNotebookLibrary()
                    try await Task.sleep(for: .milliseconds(250))
                    try check("repeat-notebook-state-\(round)", UnifiedWorkbenchAcceptance.nativeTextEditor(editorID, in: main)?.string == tailText,
                        "Returning to the actual editor shows the exact original text.", evidence: "AppKit-NSTextView-readback")
                }
            }
            try await waitForAutomaticSaving()
            try check("journal-durable", !state().hasUnsavedChanges && state().readable,
                "Ordinary background writes have made the accepted text durable without blocking native input.")
            try persistExpected()
            let screenshotCaptured = (try? await UnifiedWorkbenchAcceptance.capture(main,
                name: "continuous-notebook-main", to: output)) != nil
            if screenshotCaptured {
                screenshots.append(["name": "continuous-notebook-main", "captured": true])
            }
            try check("native-window-capture", screenshotCaptured,
                "A real WindowServer-backed screenshot of the main notebook reader was captured.", evidence: "native-window-screenshot")
            writeReceipt("PASS")
            receiptWritten = true
            return

        case "readback":
            try activateForReadback()
            try compareExpected()
            try check("normal-restart", state().readable && !state().hasUnsavedChanges,
                "The notebook opens after the production termination path.")
            writeReceipt("PASS")
            receiptWritten = true

        case "crash-write":
            try await enableTaskRepository()
            let firstID = try require(modules.quickNotesEnsureCurrentWritingBlock(), "Crash fixture paragraph unavailable.")
            navigation.showNotebookLibrary(recordID: firstID)
            let main = openMainWindow() ?? window
            main.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(350))
            let firstText = "SIGKILL 增量恢复正文：第一段。"
            let typed = try await UnifiedWorkbenchAcceptance.replaceText(firstText, identifier: "notebook-editor-document", in: main, diagnostics: output)
            try check("crash-write-paragraph", typed && state().records.first(where: { $0.id == firstID })?.body == firstText,
                "Actual AppKit input is synchronised before the crash.", evidence: "AppKit-NSTextView-input")
            navigation.showNotebookLibrary("tasks")
            try await Task.sleep(for: .milliseconds(150))
            let added = try await UnifiedWorkbenchAcceptance.press("tasks-add", in: main, diagnostics: output)
            try check("crash-add-task", added, "The independent task repository created the task.", evidence: "native-accessibility-press")
            let taskID = try await focusedDraftID(in: main, checkName: "crash-new-task-focus")
            let taskText = "SIGKILL 后仍保留的待办"
            let taskTyped = try await UnifiedWorkbenchAcceptance.replaceText(taskText, identifier: "task-board-editor-" + taskID.uuidString, in: main, diagnostics: output)
            try check("crash-task-input", taskTyped && state().records.first(where: { $0.id == taskID })?.body == taskText,
                "Actual task text was persisted.", evidence: "AppKit-NSTextView-input")
            let completed = try await UnifiedWorkbenchAcceptance.press("task-board-toggle-" + taskID.uuidString, in: main, diagnostics: output)
            try check("crash-write-task", completed && state().records.first(where: { $0.id == taskID })?.isCompleted == true,
                "The native completion action saves the task in its original position.", evidence: "native-accessibility-press")
            navigation.showNotebookLibrary()
            try await Task.sleep(for: .milliseconds(150))
            let tailID = firstID
            let tailText = firstText + "\nSIGKILL 前最后输入的文字，必须由增量日志恢复。"
            let tailTyped = try await UnifiedWorkbenchAcceptance.replaceText(tailText, identifier: "notebook-editor-document", in: main, diagnostics: output)
            try check("crash-write-tail", tailTyped && state().records.first(where: { $0.id == tailID })?.body == tailText,
                "The final native edit is synchronised before the crash marker is written.", evidence: "AppKit-NSTextView-input")
            try await waitForAutomaticSaving()
            let journal = notebookDirectory.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
            let journalBytes = try Data(contentsOf: journal)
            let journalObjects = journalBytes.split(separator: 0x0A).compactMap {
                (try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any]
            }
            try check("crash-journal-witness", journalObjects.contains { entry in
                let previous = firstText as NSString
                guard entry["schemaVersion"] as? Int == 2,
                      (entry["blockID"] as? String).flatMap(UUID.init(uuidString:)) == tailID,
                      entry["previousLength"] as? Int == previous.length,
                      let location = entry["location"] as? Int, let length = entry["length"] as? Int,
                      let replacement = entry["replacement"] as? String,
                      location >= 0, length >= 0, location <= previous.length,
                      length <= previous.length - location else { return false }
                return previous.replacingCharacters(in: NSRange(location: location, length: length),
                                                     with: replacement) == tailText
            }, "The physical v2 journal delta reconstructs the exact last native edit before SIGKILL.")
            try check("crash-write-durable", !state().hasUnsavedChanges && state().readable,
                "No graceful shutdown or application flush is required for the journal to be durable.")
            try persistExpected()
            let marker = root.appendingPathComponent("crash-ready")
            writeReceipt("READY_FOR_SIGKILL")
            receiptWritten = true
            try Data("journal-synchronised".utf8).write(to: marker, options: .atomic)
            // Keep this async acceptance task suspended while the AppKit main
            // run loop remains available. The isolated runner SIGKILLs this process.
            try await Task.sleep(for: .seconds(3_600))

        case "crash-readback":
            try activateForReadback()
            try compareExpected()
            try check("sigkill-recovery", state().readable && !state().hasUnsavedChanges,
                "The next process replayed the journal and compacted a new primary snapshot.")
            writeReceipt("PASS")
            receiptWritten = true

        case "migration":
            try check("explicit-notebook-activation", modules.quickNotesActivate(),
                "Legacy migration is committed only when the notebook is explicitly opened.")
            let migratedState = state()
            let unknown = migratedState.records.filter { $0.dateOrigin == "unknownLegacyDate" }
            try check("v1-undated-migration",
                migratedState.readable && unknown.count == 3 &&
                unknown.allSatisfy { $0.localDayKey == nil && $0.timeZoneIdentifier == nil },
                "Legacy V1 memo and tasks remain in source order without fabricated per-item dates.")
            try check("other-domains-preserved",
                migratedState.calculation == "(7 - 2) * 3" &&
                migratedState.wordSources.count == 1 &&
                migratedState.wordSources.first == "idea",
                "Calculation draft and vocabulary records remain intact.")
            let primary = notebookDirectory.appendingPathComponent("sidebar-notebook.json")
            let bytes = try Data(contentsOf: primary)
            let object = try JSONSerialization.jsonObject(with: bytes) as? [String: Any]
            try check("schema-six-primary", object?["schemaVersion"] as? Int == 6 &&
                object?["records"] == nil && object?["notebookID"] != nil,
                "The migrated primary preserves notebook dates and the separate task collection.")
            writeReceipt("PASS")
            receiptWritten = true
        default:
            throw Failure("Unsupported acceptance mode.")
        }

        // Non-interactive modes return to the owning native acceptance runner,
        // which stops the Host and exits. The UI mode exercises the real delegate.
    }

    private static func require<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw Failure(message) }
        return value
    }
}
#endif
