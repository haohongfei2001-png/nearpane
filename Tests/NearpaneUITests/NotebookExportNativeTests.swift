import AppKit
import SwiftUI
import NearpaneCore
import Testing
@testable import NearpaneUI

/// Exercise the production entry and the real system panel. No save-panel
/// configuration is changed after presentation, and no panel is substituted.
@MainActor @Suite(.serialized)
struct NotebookExportNativeTests {
    @Test func productionExportPresentsACancellableSheetAndSavesTheExistingBodyAndDates() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-native-export-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let older = SidebarNotebook.Record(body: "既有日期的原文🧪", createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            localDayKey: "2023-11-14", timeZoneIdentifier: "UTC")
        let newer = SidebarNotebook.Record(body: "后一段正文\n换行保持。", createdAt: Date(timeIntervalSince1970: 1_700_086_400),
            localDayKey: "2023-11-15", timeZoneIdentifier: "UTC", joinsPrevious: true)
        let expected = Data("[2023-11-14]\n既有日期的原文🧪\n\n[2023-11-15]\n后一段正文\n换行保持。".utf8)
        try #require(notebook.edit { $0.records = [older, newer] })
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .notes)
            .environment(\.accessibilityEnabled, true))
        let screen = try #require(NSScreen.main ?? NSScreen.screens.first)
        let origin = CGPoint(x: screen.visibleFrame.midX - 380, y: screen.visibleFrame.midY - 260)
        let window = ExportTestPanel(contentRect: CGRect(origin: origin, size: CGSize(width: 760, height: 520)),
            styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        // The CLI host also owns windows from other suites. Give the AX client
        // one unambiguous parent without changing either real save panel.
        window.title = "Notebook Export " + UUID().uuidString
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        defer {
            (window.attachedSheet as? NSSavePanel)?.cancel(nil)
            window.close()
        }
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        try #require(window.screen != nil)
        try await settle(host) { self.exportButton(in: host) != nil }
        let button = try #require(exportButton(in: host))
        try #require(await notebook.finishSaving())
        let before = notebook.contents
        let beforeRevision = notebook.textRevision
        let beforeFiles = try storedFiles(in: directory)
        // An AX action in the library must not attach its save panel to a
        // different key window, for example the sidebar's active editor.
        let other = ExportTestPanel(contentRect: CGRect(origin: screen.visibleFrame.origin,
            size: CGSize(width: 140, height: 100)), styleMask: [.titled, .nonactivatingPanel],
            backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        other.hidesOnDeactivate = false
        defer {
            (other.attachedSheet as? NSSavePanel)?.cancel(nil)
            other.close()
        }
        // AppKit can deliver the key-window change on the next event-loop turn.
        // Require the actual competing key window before pressing the AX button.
        other.makeKeyAndOrderFront(nil)
        other.makeKey()
        try await settle(host) { NSApp.keyWindow === other && other.isKeyWindow }
        try #require(NSApp.keyWindow === other && window.attachedSheet == nil && other.attachedSheet == nil)
        try #require(button.window === window)
        let pressReturned = button.accessibilityPerformPress()
        try #require(pressReturned)
        try await settle(host) {
            if other.attachedSheet != nil { return true }
            return window.attachedSheet is NSSavePanel && window.attachedSheet?.isVisible == true
        }
        try #require(other.attachedSheet == nil)
        let sheet = try #require(window.attachedSheet as? NSSavePanel)
        #expect(sheet.isVisible && sheet.sheetParent === window)
        #expect(sheet.title == "导出记事本" && sheet.prompt == "导出")
        let proposedURL = sheet.url
        let beforeProposedFile = proposedURL.flatMap { try? Data(contentsOf: $0) }
        let sheetNumber = sheet.windowNumber
        sheet.cancel(nil)
        try await settle(host) { window.attachedSheet == nil && !sheet.isVisible && sheet.sheetParent == nil }

        #expect(notebook.contents == before && notebook.textRevision == beforeRevision)
        #expect(try storedFiles(in: directory) == beforeFiles)
        if let proposedURL {
            #expect((try? Data(contentsOf: proposedURL)) == beforeProposedFile)
        }

        other.orderOut(nil)
        window.makeKeyAndOrderFront(nil)
        window.makeKey()
        try await settle(host) { NSApp.keyWindow === window && window.isKeyWindow }
        try #require(NSApp.keyWindow === window)
        let saveButton = try #require(exportButton(in: host))
        let savePressReturned = saveButton.accessibilityPerformPress()
        try #require(savePressReturned)
        try await settle(host) {
            guard let panel = window.attachedSheet as? NSSavePanel else { return false }
            return panel.sheetParent === window && panel.isVisible && panel.isKeyWindow
        }
        let saving = try #require(window.attachedSheet as? NSSavePanel)
        print("NOTEBOOK_EXPORT_PANEL screen=\(saving.screen != nil) key=\(saving.isKeyWindow) appRunning=\(NSApp.isRunning) active=\(NSApp.isActive) policy=\(NSApp.activationPolicy().rawValue) responder=\(String(describing: saving.firstResponder))")
        // Accept the real panel's default selection. Do not reconfigure a live
        // panel, drive private XPC controls or overwrite an existing document.
        let destination = try #require(saving.url)
        try #require(destination.isFileURL && destination.lastPathComponent == "Nearpane 记事本.txt")
        try #require(!FileManager.default.fileExists(atPath: destination.path),
                     "The native export test only creates a previously absent default destination.")
        defer {
            // Remove only this test's exact output, even if an assertion fails.
            if (try? Data(contentsOf: destination)) == expected {
                try? FileManager.default.removeItem(at: destination)
            }
        }
        print("NOTEBOOK_EXPORT_DESTINATION checked, waiting for the owned sheet's AX button")
        let confirmation = try await confirmNativeSavePanel(saving, ownerTitle: window.title)
        print("NOTEBOOK_EXPORT_CONFIRM driver=\(confirmation.driver) ax=\(String(describing: confirmation.pressReturned))")
        try await settle(host) {
            window.attachedSheet == nil && FileManager.default.fileExists(atPath: destination.path)
        }
        let saved = try Data(contentsOf: destination)
        #expect(saved == expected)
        #expect(notebook.contents == before && notebook.textRevision == beforeRevision)
        #expect(try storedFiles(in: directory) == beforeFiles)
        #expect(await notebook.finishSaving())
        if let evidence = ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V2_SAMPLE_DIR"] {
            let output = URL(fileURLWithPath: evidence, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            var receipt: [String: Any] = [
                "entry": "production notebook-export accessibility action",
                "cancelSheetOwnedByLibraryWhileAnotherWindowWasKeyAtPress": true,
                "accessibilityPressReturned": pressReturned,
                "saveAccessibilityPressReturned": savePressReturned,
                "panelClass": NSStringFromClass(type(of: sheet)), "panelWindowNumber": sheetNumber,
                "wasAttachedSaveSheet": true, "cancelled": window.attachedSheet == nil,
                "bodyAndDatesUnchanged": notebook.contents == before,
                "storageBytesUnchanged": try storedFiles(in: directory) == beforeFiles,
                "proposedExportURL": proposedURL?.path ?? "not exposed before confirmation",
                "savedExportURL": destination.path,
                "savePanelConfirmation": confirmation.driver,
                "savePerformed": true, "savedBytes": saved.count, "savedUTF8MatchesExistingDates": saved == expected,
                "scope": "Production AX entry, real NSSavePanel cancellation and default-button confirmation, actual file write at its unmodified default selection. Confirmation driver is recorded separately; no global input or custom folder selection is claimed."
            ]
            if let returned = confirmation.pressReturned { receipt["savePanelAccessibilityPressReturned"] = returned }
            try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent("notebook-export-native.json"), options: .atomic)
            try saved.write(to: output.appendingPathComponent("notebook-export-native.txt"), options: .atomic)
        }
    }

    private func storedFiles(in directory: URL) throws -> [String: Data] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return try Dictionary(uniqueKeysWithValues: files.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
    }

    private func confirmNativeSavePanel(_ panel: NSSavePanel, ownerTitle: String) async throws -> (driver: String, pressReturned: Bool?) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let title = panel.title, prompt = panel.prompt
        // The save panel's children live in a system process. Its in-process
        // NSAccessibilityRemoteUIElement is an opaque bridge; use the public AX
        // client API off the main thread so this application's AX server can reply.
        let result = try await Task.detached { () throws -> Int32 in
            let application = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(application, 0.4)
            func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
                var result: CFTypeRef?
                return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
            }
            let deadline = Date().addingTimeInterval(8)
            var observed: [String] = []
            while Date() < deadline {
                // Do not walk the whole test process, in particular stale
                // SwiftUI trees and other sheets during AppKit transitions.
                let windows = value(application, kAXWindowsAttribute) as? [AXUIElement] ?? []
                guard let owner = windows.first(where: { value($0, kAXTitleAttribute) as? String == ownerTitle }) else {
                    observed = ["waiting for export window"]
                    usleep(20_000)
                    continue
                }
                var pending = [(owner, false)], seen: [AXUIElement] = []
                observed = []
                while let (node, inSheet) = pending.popLast(), seen.count < 500, Date() < deadline {
                    guard !seen.contains(where: { CFEqual($0, node) }) else { continue }
                    seen.append(node)
                    let role = value(node, kAXRoleAttribute) as? String ?? ""
                    let name = value(node, kAXTitleAttribute) as? String ?? ""
                    let label = value(node, kAXDescriptionAttribute) as? String ?? ""
                    let ownedSheet = inSheet || (role == kAXSheetRole && (name == title || label == title))
                    if observed.count < 24 { observed.append(role + ":" + name + ":" + label) }
                    if ownedSheet, role == kAXButtonRole, name == prompt || label == prompt,
                       value(node, kAXEnabledAttribute) as? Bool == true {
                        var actions: CFArray?
                        if AXUIElementCopyActionNames(node, &actions) == .success,
                           (actions as? [String])?.contains(kAXPressAction) == true {
                            print("NOTEBOOK_EXPORT_PRESS owned native export button")
                            return AXUIElementPerformAction(node, kAXPressAction as CFString).rawValue
                        }
                    }
                    if !ownedSheet {
                        // AppKit exposes attached sheets under AXChildren or
                        // AXSheets. Never descend into the notebook's contents.
                        guard CFEqual(node, owner) else { continue }
                        for attribute in [kAXChildrenAttribute, "AXSheets"] {
                            let children = value(node, attribute) as? [AXUIElement] ?? []
                            for child in children where value(child, kAXRoleAttribute) as? String == kAXSheetRole {
                                pending.append((child, false))
                            }
                        }
                        continue
                    }
                    let children = value(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
                    pending.append(contentsOf: children.map { ($0, true) })
                    // Prefer the native default button, still checking its name,
                    // role, enabled state and AXPress action before using it.
                    if role == kAXSheetRole, let button = value(node, kAXDefaultButtonAttribute),
                       CFGetTypeID(button) == AXUIElementGetTypeID() {
                        pending.append((button as! AXUIElement, true))
                    }
                }
                usleep(20_000)
            }
            print("NOTEBOOK_EXPORT_SYSTEM_AX trusted=\(AXIsProcessTrusted()) nodes=\(observed.joined(separator: " | "))")
            throw NSError(domain: "NotebookExportNativeTests", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The real system save button did not become accessible."])
        }.value
        try #require(result == AXError.success.rawValue, "The system export button must accept its native AXPress.")
        return ("public system AX press on the owned export sheet", true)
    }

    @Test(arguments: [510, 850])
    func taskExportUsesTheOwningWindowAndKeepsState(width: Int) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        _ = try #require(notebook.appendTaskBlock(body: "带回原件🧪"))
        let done = try #require(notebook.appendTaskBlock(body: "核对数据"))
        try #require(notebook.setCompleted(done, completed: true))
        try #require(await notebook.finishSaving())
        let before = notebook.contents
        let size = CGSize(width: width, height: 520)
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .tasks)
            .environment(\.workbenchLayout, WorkbenchLayout(size: size))
            .environment(\.accessibilityEnabled, true))
        let window = ExportTestPanel(contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "Task Export " + UUID().uuidString
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        defer {
            (window.attachedSheet as? NSSavePanel)?.cancel(nil)
            window.close()
        }
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)
        try await settle(host) { self.exportButton(in: host, identifier: "tasks-export") != nil }
        let button = try #require(exportButton(in: host, identifier: "tasks-export"))
        let rect = button.convert(button.bounds, to: host)
        try #require(!rect.isEmpty && host.bounds.contains(rect))
        try #require(button.window === window)
        let pressed = button.accessibilityPerformPress()
        try #require(pressed)
        try await settle(host) { window.attachedSheet is NSSavePanel && window.attachedSheet?.isVisible == true }
        let sheet = try #require(window.attachedSheet as? NSSavePanel)
        #expect(sheet.title == "导出待办" && sheet.prompt == "导出" && sheet.sheetParent === window)
        #expect(sheet.nameFieldStringValue == "Nearpane 待办.txt")
        if width == 850 && ProcessInfo.processInfo.environment["NEARPANE_CONFIRM_TASK_EXPORT"] == "1" {
            let destination = try #require(sheet.url)
            try #require(destination.isFileURL && destination.lastPathComponent == "Nearpane 待办.txt")
            try #require(!FileManager.default.fileExists(atPath: destination.path))
            let expected = Data("[ ] 带回原件🧪\n[x] 核对数据".utf8)
            defer {
                if (try? Data(contentsOf: destination)) == expected { try? FileManager.default.removeItem(at: destination) }
            }
            _ = try await confirmNativeSavePanel(sheet, ownerTitle: window.title)
            try await settle(host) { window.attachedSheet == nil && FileManager.default.fileExists(atPath: destination.path) }
            #expect(try Data(contentsOf: destination) == expected)
        } else {
            sheet.cancel(nil)
            try await settle(host) { window.attachedSheet == nil && !sheet.isVisible }
        }
        #expect(notebook.contents == before)
    }

    private final class ExportTestPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private func settle(_ host: NSView, until condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while !condition(), ContinuousClock.now < deadline {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(condition())
    }

    private func exportButton(in view: NSView, identifier: String = "notebook-export") -> NativeActionButton.Button? {
        if let button = view as? NativeActionButton.Button, button.accessibilityIdentifier() == identifier {
            return button
        }
        for child in view.subviews {
            if let button = exportButton(in: child, identifier: identifier) { return button }
        }
        return nil
    }
}
