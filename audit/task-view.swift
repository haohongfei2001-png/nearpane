import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

@Suite(.serialized) @MainActor struct PatrolTaskWarehouseViewTests {
    @Test func addingAndRenamingWhileSearchIsActive() async throws {
        _ = NSApplication.shared
        let out = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["NEARPANE_TASK_EVIDENCE"]))
        let fm = FileManager.default
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let notebook = SidebarNotebook(directory: dir)
        let query = "original", sample = "original task", replacement = "xyz"
        // Only build the isolated document here. Both tested actions go through its visible UI.
        let originalID = try #require(notebook.appendTaskBlock(body: sample))
        let unrelatedID = try #require(notebook.appendTaskBlock(body: "unrelated"))
        let content = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .tasks)
            .frame(width: 800, height: 520).environment(\.accessibilityEnabled, true))
        let frame = NSRect(x: 0, y: 0, width: 800, height: 520)
        let window = NSPanel(contentRect: frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content
        content.sizingOptions = []
        content.frame = frame
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        var observations: [String:Any] = ["scope":"In-process production NotebookLibraryView in AppKit window. NSTextView key events and native add action. No Release-process claim."]
        func write() throws {
            try JSONSerialization.data(withJSONObject: observations, options: [.prettyPrinted,.sortedKeys])
                .write(to: out.appendingPathComponent("task-view-result.json"))
        }
        func settle() async throws {
            for _ in 0..<4 { content.layoutSubtreeIfNeeded(); window.displayIfNeeded(); try await Task.sleep(for:.milliseconds(45)) }
        }
        let prefix = "task-board-editor-"
        func nativeEditor(_ id: UUID) -> NSTextView? {
            Self.views(content).compactMap { $0 as? NSTextView }
                .first { $0.accessibilityIdentifier() == prefix + id.uuidString && $0.window === window && !$0.isHiddenOrHasHiddenAncestor }
        }
        func ids() -> [String] {
            Self.views(content).compactMap { view -> String? in
                guard let t=view as? NSTextView, t.window === window,
                      !t.isHiddenOrHasHiddenAncestor, !t.visibleRect.isEmpty else { return nil }
                let ident: String? = t.accessibilityIdentifier()
                guard let ident, ident.hasPrefix(prefix) else { return nil }
                return ident
            }.sorted()
        }
        func replicaRows() -> [String:String] {
            Dictionary(uniqueKeysWithValues: SidebarNotebook(directory:dir, migrateOnLoad:false).taskRecords.map { ($0.id.uuidString,$0.body) })
        }
        func snap(_ name:String) throws {
            content.layoutSubtreeIfNeeded(); content.displayIfNeeded()
            if let bitmap=content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                content.cacheDisplay(in: content.bounds, to: bitmap)
                if let bytes=bitmap.representation(using:.png, properties:[:]) { try bytes.write(to: out.appendingPathComponent(name + ".png")) }
            }
        }
        func responderName() -> String {
            if let t=window.firstResponder as? NSTextView {
                let ident:String?=t.accessibilityIdentifier()
                if let ident,!ident.isEmpty {return ident}
                return t.isFieldEditor ? "native-search-field-editor" : "anonymous-NSTextView"
            }
            return window.firstResponder.map { String(describing:type(of:$0)) } ?? "none"
        }
        func send(_ character: Character) {
            let keyCodes: [Character:UInt16] = ["o":31,"r":15,"i":34,"g":5,"n":45,"a":0,"l":37,"x":7,"y":16,"z":6]
            for type in [NSEvent.EventType.keyDown, NSEvent.EventType.keyUp] {
                if let event=NSEvent.keyEvent(with:type, location:.zero, modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:window.windowNumber, context:nil,
                    characters:String(character), charactersIgnoringModifiers:String(character), isARepeat:false,
                    keyCode:keyCodes[character] ?? 0) { window.sendEvent(event) }
            }
        }
        try await settle()
        observations["initialVisibleIDs"] = ids()
        let searchFields = Self.views(content).compactMap { $0 as? NSTextField }.filter { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty }
        let initialIDs = Set(ids())
        guard initialIDs.contains(prefix + originalID.uuidString),initialIDs.contains(prefix + unrelatedID.uuidString) else {
            observations["blocked"]="Initial two seeded editors were not simultaneously observed";try write();return
        }
        if searchFields.count == 1 {
            _ = window.makeFirstResponder(searchFields[0])
        } else {
            // SwiftUI sometimes materializes the backing NSTextField only after a real click.
            let nodes = Self.nodes(in: window)
            guard let node=nodes.first(where:{ Self.str($0,"accessibilityIdentifier") == "tasks-search" }),
                  let ax=node as? any NSAccessibilityProtocol else { observations["blocked"]="Native search control unavailable";try write();return }
            let r=ax.accessibilityFrame(), pt=window.convertPoint(fromScreen:CGPoint(x:r.midX,y:r.midY))
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                if let ev=NSEvent.mouseEvent(with:type,location:pt,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                    windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1) { window.sendEvent(ev) }
            }
        }
        try await settle()
        observations["searchFirstResponder"]=responderName()
        for c in query { send(c);try await Task.sleep(for:.milliseconds(35)) }
        try await settle()
        observations["filteredOriginalVisibleIDs"]=ids()
        guard ids()==[prefix + originalID.uuidString], (window.firstResponder as? NSTextView)?.string == query else {
            observations["blocked"]="Query or filtered control list did not match the positive control";try write();return
        }
        let before=replicaRows()
        let node = Self.nodes(in:window).first { Self.str($0,"accessibilityIdentifier") == "tasks-add" }
        guard let add=node else {observations["blocked"]="Actual add button unavailable";try write();return}
        observations["addActionReturned"]=Self.press(add)
        try await settle()
        let after=replicaRows(), addIDs=Set(after.keys).subtracting(before.keys)
        let addedBlank=addIDs.count==1 && addIDs.allSatisfy { after[$0]=="" }
        observations["newPersistentIDs"]=Array(addIDs).sorted()
        observations["visibleIDsAfterAdd"]=ids()
        observations["hiddenAddObserved"]=addedBlank && ids()==[prefix + originalID.uuidString]
        try snap("filtered-after-add")
        guard let editor=nativeEditor(originalID),window.makeFirstResponder(editor) else {
            observations["blocked"]="Could not focus matching task editor";try write();return
        }
        editor.selectAll(nil)
        let selection=editor.selectedRange()
        observations["selectedRange"]=["location":selection.location,"length":selection.length]
        guard window.firstResponder === editor, selection.location==0, selection.length==(sample as NSString).length else {
            observations["blocked"]="Full original task was not selected";try write();return
        }
        var steps:[[String:Any]]=[]
        for c in replacement {
            let focus=responderName()
            send(c)
            try await settle()
            steps.append(["key":String(c),"focusBefore":focus,"focusAfter":responderName(),"visibleIDs":ids(),
                          "storedTargetBody":replicaRows()[originalID.uuidString] ?? "<missing>"])
        }
        let final=replicaRows()
        observations["typing"]=steps
        observations["finalTargetBody"]=final[originalID.uuidString] ?? "<missing>"
        observations["unrelatedBodyIntact"]=final[unrelatedID.uuidString]=="unrelated"
        observations["interruptedReplacementObserved"] = steps.first?["storedTargetBody"] as? String == "x" &&
            (steps.first?["visibleIDs"] as? [String])?.contains(prefix + originalID.uuidString) == false &&
            final[originalID.uuidString] == "x"
        try snap("filtered-after-replacement")
        // Positive control on the same editor, with the query removed. Confirm the hidden new item
        // also becomes available rather than inferring visibility from disk alone.
        let currentSearch = Self.views(content).compactMap { $0 as? NSTextField }
            .filter { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty }
        if currentSearch.count == 1, window.makeFirstResponder(currentSearch[0]),
           let fieldEditor = window.firstResponder as? NSTextView, fieldEditor.isFieldEditor {
            fieldEditor.selectAll(nil)
            fieldEditor.deleteBackward(nil)
            try await settle()
            observations["clearedQueryVisibleIDs"]=ids()
            observations["newPersistentIDVisibleAfterClear"]=addIDs.count==1 &&
                addIDs.allSatisfy { ids().contains(prefix + $0) }
            if let unfilteredEditor=nativeEditor(originalID),window.makeFirstResponder(unfilteredEditor) {
                unfilteredEditor.selectAll(nil)
                for c in replacement { send(c);try await settle() }
                observations["unfilteredSameEditorReplacement"]=replicaRows()[originalID.uuidString] ?? "<missing>"
                observations["sameKeysSucceededWithoutFilter"]=replicaRows()[originalID.uuidString]==replacement
                try snap("unfiltered-control")
            }
        }
        try write()
        print("NATIVE_TASK_VIEW_RESULT hiddenAdd=\(observations["hiddenAddObserved"]!) interruptedReplace=\(observations["interruptedReplacementObserved"]!) final=\(observations["finalTargetBody"]!)")
    }
    private static func views(_ v:NSView)->[NSView] { [v] + v.subviews.flatMap { views($0) } }
    private static func str(_ n:NSObject,_ s:String)->String { value(n,s) as? String ?? "" }
    private static func value(_ n:NSObject,_ key:String)->AnyObject? {
        let s=NSSelectorFromString(key)
        return n.responds(to:s) ? n.perform(s)?.takeUnretainedValue() : nil
    }
    private static func nodes(in panel:NSPanel)->[NSObject] {
        guard let content=panel.contentView else {return []}
        var stack:[AnyObject]=[content,panel]
        for y in stride(from:content.bounds.minY+8,to:content.bounds.maxY,by:14) {
            for x in stride(from:content.bounds.minX+6,to:content.bounds.maxX,by:16) {
                let pt=panel.convertPoint(toScreen:content.convert(CGPoint(x:x,y:y),to:nil))
                if let n=content.accessibilityHitTest(pt) {stack.append(n as AnyObject)}
            }
        }
        var seen=Set<ObjectIdentifier>(),nodes:[NSObject]=[]
        while let o=stack.popLast(),seen.count<1800 {
            guard let n=o as? NSObject,!(o is NSApplication),seen.insert(ObjectIdentifier(o)).inserted else {continue}
            if let w=n as? NSWindow,w !== panel {continue}
            if let w=value(n,"accessibilityWindow") as? NSWindow,w !== panel{continue}
            nodes.append(n)
            if let v=n as? NSView {stack.append(contentsOf:v.subviews)}
            for key in ["accessibilityChildren","accessibilityVisibleChildren","accessibilityContents","accessibilityChildrenInNavigationOrder"] {
                if let children=value(n,key) as? [AnyObject] {stack.append(contentsOf:children.prefix(100))}
            }
        }
        return nodes
    }
    private static func press(_ n:NSObject)->Bool {
        let sel=NSSelectorFromString("accessibilityPerformPress")
        guard n.responds(to:sel) else{return false}
        typealias Press = @convention(c) (AnyObject,Selector)->Bool
        return unsafeBitCast(n.method(for:sel),to:Press.self)(n,sel)
    }
}
