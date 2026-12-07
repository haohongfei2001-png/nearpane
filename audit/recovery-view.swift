import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

@Suite(.serialized) @MainActor struct PatrolRecoveryViewTests {
    @Test func compareWarehouseAndBoardOnIdenticalRecoveryData() async throws {
        _ = NSApplication.shared
        let environment = ProcessInfo.processInfo.environment
        let out = URL(fileURLWithPath: try #require(environment["NEARPANE_RECOVERY_EVIDENCE"]))
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: out, withIntermediateDirectories: true)
        let fixture = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fileManager.createDirectory(at: fixture, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: fixture) }
        let healthy = SidebarNotebook(directory: fixture)
        let taskID = try #require(healthy.appendTaskBlock(body: "巡检恢复待办 R8"))
        try #require(healthy.setCompleted(taskID, completed: true))
        try #require(healthy.updateContinuousText("巡检恢复正文 R8"))
        try #require(healthy.finishSavingSynchronously())
        let primary = fixture.appendingPathComponent("sidebar-notebook.json")
        let broken = Data("{ corrupt isolated candidate notebook".utf8)
        try broken.write(to: primary, options: .atomic)
        let notebook = SidebarNotebook(directory: fixture)
        try #require(!notebook.readable && notebook.recoveryAvailable)
        var observations: [String: [[String: String]]] = [:]
        var pressed = false
        for (name, body) in [
            ("warehouse-notes", AnyView(NotebookLibraryView(notebook: notebook, kind: .notes))),
            ("warehouse-tasks", AnyView(NotebookLibraryView(notebook: notebook, kind: .tasks))),
            ("sidebar-tasks", AnyView(TaskBoardCard(notebook: notebook))),
            ("sidebar-notes", AnyView(QuickNotesCard(notebook: notebook, openLibrary: { _ in })))
        ] {
            let isBoard = name.hasPrefix("sidebar")
            let size = CGSize(width: isBoard ? 242 : 820, height: isBoard ? 220 : 540)
            let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled],
                                backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            let content = NSHostingView(rootView: body.frame(width: size.width, height: size.height)
                .environment(\.accessibilityEnabled, true))
            content.sizingOptions = []
            content.frame = CGRect(origin: .zero, size: size)
            panel.contentView = content
            panel.center()
            panel.orderFront(nil)
            defer { panel.close() }
            var nodes: [NSObject] = []
            for _ in 0..<18 {
                content.layoutSubtreeIfNeeded()
                content.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(65))
                nodes = Self.nodes(in: panel)
                if nodes.contains(where: { o in
                    let text = Self.labels(o)
                    return isBoard ? text.contains("恢复最近保存的副本") : text.contains("暂时无法打开记事本")
                }) { break }
            }
            if let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                content.cacheDisplay(in: content.bounds, to: bitmap)
                if let image = bitmap.representation(using: .png, properties: [:]) {
                    try image.write(to: out.appendingPathComponent(name + ".png"))
                }
            }
            observations[name] = nodes.map { node in
                ["role": Self.string(node, "accessibilityRole"), "label": Self.string(node,"accessibilityLabel"),
                 "value": Self.string(node,"accessibilityValue"), "title": Self.string(node,"accessibilityTitle")]
            }.filter { $0.values.contains(where: { !$0.isEmpty }) }
            if name == "sidebar-notes", let action = nodes.first(where: {
                Self.string($0, "accessibilityRole") == "AXButton" && Self.labels($0).contains("恢复最近保存的副本")
            }) {
                pressed = Self.press(action)
                try await Task.sleep(for: .milliseconds(180))
            }
        }
        let recovered = SidebarNotebook(directory: fixture)
        let recoverTitle = "恢复最近保存的副本"
        let error = "暂时无法打开记事本"
        func has(_ view: String, _ value: String, button: Bool = false) -> Bool {
            (observations[view] ?? []).contains { row in
                (!button || row["role"] == "AXButton") && row.values.contains(value)
            }
        }
        let notesError = has("warehouse-notes", error), tasksError = has("warehouse-tasks", error)
        let notesButton = has("warehouse-notes",recoverTitle,button:true), tasksButton = has("warehouse-tasks",recoverTitle,button:true)
        let sideNotesButton = has("sidebar-notes",recoverTitle,button:true), sideTasksButton = has("sidebar-tasks",recoverTitle,button:true)
        let restored = recovered.readable && recovered.record(taskID)?.body == "巡检恢复待办 R8" &&
            recovered.record(taskID)?.isCompleted == true && recovered.continuousText == "巡检恢复正文 R8"
        let siblings = try fileManager.contentsOfDirectory(at: fixture, includingPropertiesForKeys: nil)
        let preserved = siblings.filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.unreadable-") }.contains {
            (try? Data(contentsOf: $0)) == broken
        }
        let confirmed = notesError && tasksError && !notesButton && !tasksButton && sideNotesButton && sideTasksButton && restored && preserved
        let report: [String:Any] = ["scope":"Production SwiftUI notebook/task components in live AppKit test-host windows; not the Release app process",
            "notesWarehouseHasError":notesError, "tasksWarehouseHasError":tasksError,
            "noteWarehouseRecoveryAXButton":notesButton, "tasksWarehouseRecoveryAXButton":tasksButton,
            "noteBoardRecoveryAXButton":sideNotesButton, "taskBoardRecoveryAXButton":sideTasksButton,
            "pressReturned":pressed, "recordsReadBackAfterBoardAction":restored,
            "damagedOriginalPreserved":preserved, "confirmedInNativeViewHost":confirmed, "views":observations]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted,.sortedKeys])
            .write(to: out.appendingPathComponent("component-result.json"))
        print("NATIVE_NOTEBOOK_RECOVERY_VIEW_RESULT confirmed=\(confirmed) recordsReadBack=\(restored) warehouseErrorPages=\(notesError),\(tasksError) warehouseButtons=\(notesButton),\(tasksButton) boardButtons=\(sideNotesButton),\(sideTasksButton)")
    }

    private static func labels(_ n: NSObject) -> [String] { ["accessibilityLabel","accessibilityTitle","accessibilityValue"].map { string(n,$0) } }
    private static func string(_ n: NSObject, _ key: String) -> String { value(n,key) as? String ?? "" }
    private static func value(_ n: NSObject, _ key: String) -> AnyObject? {
        let sel = NSSelectorFromString(key)
        return n.responds(to: sel) ? n.perform(sel)?.takeUnretainedValue() : nil
    }
    private static func nodes(in panel: NSPanel) -> [NSObject] {
        guard let view = panel.contentView else { return [] }
        var stack: [AnyObject] = [view, panel]
        for y in stride(from: view.bounds.minY + 5, to: view.bounds.maxY, by: 12) {
            for x in stride(from: view.bounds.minX + 5, to: view.bounds.maxX, by: 20) {
                let pos = panel.convertPoint(toScreen: view.convert(CGPoint(x: x,y:y), to:nil))
                if let node = view.accessibilityHitTest(pos) { stack.append(node as AnyObject) }
            }
        }
        var seen = Set<ObjectIdentifier>(), result: [NSObject] = []
        while let object = stack.popLast(), seen.count < 1200 {
            guard let n = object as? NSObject, !(object is NSApplication), seen.insert(ObjectIdentifier(object)).inserted else { continue }
            if let w = n as? NSWindow, w !== panel { continue }
            if let w = value(n,"accessibilityWindow") as? NSWindow, w !== panel { continue }
            result.append(n)
            if let v = n as? NSView { stack.append(contentsOf:v.subviews) }
            for key in ["accessibilityChildren","accessibilityContents","accessibilityVisibleChildren","accessibilityChildrenInNavigationOrder"] {
                if let children = value(n,key) as? [AnyObject] { stack.append(contentsOf: children.prefix(150)) }
            }
        }
        return result
    }
    private static func press(_ n:NSObject) -> Bool {
        let sel = NSSelectorFromString("accessibilityPerformPress")
        guard n.responds(to: sel) else { return false }
        typealias Press = @convention(c) (AnyObject,Selector)->Bool
        return unsafeBitCast(n.method(for:sel), to:Press.self)(n,sel)
    }
}
