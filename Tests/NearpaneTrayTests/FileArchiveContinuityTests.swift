import AppKit
import SwiftUI
import Testing
@testable import NearpaneTray

/// Uses the production archive and native scroll/mouse paths. Replacing the
/// hosted page models the same teardown as visiting another main-window page;
/// it does not claim the app's navigation toolbar or an external file transfer.
@MainActor @Suite(.serialized)
struct FileArchiveContinuityTests {
    private typealias Native = TrayCaptureSessionTests

    @MainActor private final class BoardAttachments: SavedFileAttaching {
        private(set) var ids: [UUID] = []
        func prepare() {}
        func attach(_ file: SavedTrayFile, root: URL, eventUptime: TimeInterval) throws -> Task<SavedFileAttachmentOutcome, Error> {
            ids.append(file.id)
            return Task { .submitted }
        }
    }

    @Test func longNamesKeepTheirDistinguishingPartWithoutReplacingTheFullIdentity() {
        func file(_ name: String) -> SavedTrayFile {
            .init(id: UUID(), url: URL(fileURLWithPath: "/folder/" + name), savedAt: .now)
        }
        let beijing = file("研究生申请材料-北京版-最终提交.pdf")
        let hangzhou = file("研究生申请材料-杭州版-最终提交.pdf")
        let version = file(beijing.url.lastPathComponent)
        let short = file("方案.txt")
        let nearby = [beijing, hangzhou, version, short][...]
        let first = FileBoardTitle.label(beijing, among: nearby, width: 95)
        let second = FileBoardTitle.label(hangzhou, among: nearby, width: 95)
        #expect(first.contains("北京") && second.contains("杭州"))
        #expect(first.hasSuffix(".pdf") && second.hasSuffix(".pdf") && first != second)
        #expect(first.count < beijing.url.lastPathComponent.count)
        #expect(FileBoardTitle.label(version, among: nearby, width: 95) == first)
        #expect(FileBoardTitle.label(short, among: nearby, width: 95) == "方案.txt")
        #expect(FileBoardTitle.label(beijing, among: nearby, width: 500) == beijing.url.lastPathComponent)
        #expect(FileBoardTitle.label(beijing, among: [beijing, version][...], width: 95) == beijing.url.lastPathComponent)
    }

    @Test func historyRetainsColumnAndPartialRowAcrossArrivalsAndEarlierRestores() throws {
        let entries = (0..<8).map {
            SavedTrayFile(id: UUID(), url: URL(fileURLWithPath: "/item-\($0)"), savedAt: Date(timeIntervalSinceReferenceDate: Double($0)))
        }
        var files = Array(entries[1...5].reversed())
        let first = try #require(FileBoardAnchor.capture(files, at: 0, padding: 6, leadingSpace: true))
        let partial = try #require(FileBoardAnchor.capture(files, at: 88, padding: 6, leadingSpace: true))
        #expect(first.id == entries[1].id && first.row == 0)
        #expect(partial.id == entries[2].id && partial.row == 1)
        for file in entries[6...7] {
            files.insert(file, at: 0)
            #expect(first.restored(in: files) == first)
            #expect(partial.restored(in: files) == partial)
        }
        files.append(entries[0])
        let shifted = try #require(partial.restored(in: files))
        #expect(shifted.id == partial.id && !shifted.leadingSpace && shifted.row == partial.row)
        files.removeAll { $0.id == shifted.id }
        #expect(shifted.restored(in: files)?.id == entries[3].id)
        #expect(shifted.restored(in: []) == nil)
    }

    @Test func removingAHistoryRangeKeepsItsNearestSurvivingFileInTheSameColumn() throws {
        // A batch can share one timestamp. The inventory sorts equal dates
        // by ascending UUID, and the board displays that inventory reversed.
        let files = try (0..<16).map { index in
            let id = try #require(UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index)))
            return SavedTrayFile(id: id, url: URL(fileURLWithPath: "/copy-\(index)"),
                                 savedAt: Date(timeIntervalSinceReferenceDate: 500))
        }
        let anchor = try #require(FileBoardAnchor.capture(files, at: 215, padding: 6, leadingSpace: false))
        try #require(anchor.id == files[9].id && anchor.index == 6)
        var survivors = files
        survivors.removeSubrange(8...11)
        let next = try #require(anchor.restored(in: survivors))
        #expect(next.id == files[7].id && next.index == 4)
        #expect(!next.leadingSpace && next.row == 2)
        let older = try #require(anchor.restored(in: Array(files[11...])))
        #expect(older.id == files[11].id && older.index == 4)
        survivors.removeLast()
        let offset = try #require(anchor.restored(in: survivors))
        #expect(offset.id == files[7].id && offset.leadingSpace && offset.row == 2)
    }

    @Test func fileBoardSessionsKeepTheirOwnPartialRowUntilReturningToLatest() throws {
        var files = (0..<20).reversed().map {
            SavedTrayFile(id: UUID(), url: URL(fileURLWithPath: "/file-\($0)"),
                          savedAt: Date(timeIntervalSinceReferenceDate: Double($0)))
        }
        let first = FileBoardSession(), second = FileBoardSession()
        first.remember(files, y: 215.25, end: 550, padding: 6, leadingSpace: false)
        let held = try #require(first.anchor)
        files.insert(.init(id: UUID(), url: URL(fileURLWithPath: "/new"),
                           savedAt: Date(timeIntervalSinceReferenceDate: 100)), at: 0)
        #expect(first.anchor?.id == held.id)
        #expect(first.restoredOffset(in: files, padding: 6) == CGFloat(215.25))
        #expect(first.restoredOffset(in: files, padding: 10) == CGFloat(219.25))
        #expect(second.anchor == nil && second.restoredOffset(in: files, padding: 6) == nil)
        second.remember(files, y: 83.5, end: 620, padding: 6, leadingSpace: true)
        #expect(first.anchor?.id == held.id && first.anchor != second.anchor)
        first.remember(files, y: 620, end: 620, padding: 6, leadingSpace: false)
        #expect(first.anchor == nil && first.restoredOffset(in: files, padding: 6) == nil)
        #expect(second.restoredOffset(in: files, padding: 6) == CGFloat(83.5))
    }

    @Test func fileBoardReturnsToTheSamePartialHistoryRowAfterReplacementAndArrival() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let sources = (0..<20).map { root.appendingPathComponent("history-\($0).txt") }
        for source in sources { try Data(source.lastPathComponent.utf8).write(to: source) }
        let receiver = BoardAttachments()
        let module = FileTrayModule(store: TrayFileStore(root: root.appendingPathComponent("saved")),
                                    attachmentService: receiver)
        try module.start()
        defer { module.stop() }
        await module.importFiles(sources)
        let session = FileBoardSession()
        let size = CGSize(width: 248, height: 144)
        func board() -> AnyView {
            AnyView(FileTraySurface(module, session: session).frame(width: size.width, height: size.height)
                .environment(\.accessibilityEnabled, true).transaction { $0.disablesAnimations = true })
        }
        let frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.close() }
        let hosting = NSHostingView(rootView: board())
        hosting.sizingOptions = []; hosting.frame = frame
        window.contentView = hosting
        window.center(); window.orderFront(nil)
        func scroll() -> NSScrollView? {
            hosting.layoutSubtreeIfNeeded()
            return views(hosting).compactMap { $0 as? NSScrollView }.first
        }
        try await until("file history starts at the latest end") {
            guard let scroll = scroll(), let document = scroll.documentView else { return false }
            return document.bounds.height > 600 && abs(document.bounds.maxY - scroll.documentVisibleRect.maxY) < 2
        }
        let oldScroll = try #require(scroll())
        try await scrollDown(oldScroll, in: window, delta: 23)
        try await until("the file board records its partial history position") { session.anchor != nil }
        let savedY = oldScroll.documentVisibleRect.minY
        let held = try #require(session.anchor)
        let clip = oldScroll.contentView
        let viewport = clip.convert(clip.bounds, to: nil)
        let point = CGPoint(x: viewport.minX + viewport.width * 0.25, y: viewport.maxY - 32)
        try click(point, in: window)
        try await until("the history tile receives the first click") { receiver.ids.count == 1 && module.attachments == 0 }
        let original = receiver.ids[0]
        try #require(window.makeFirstResponder(window))
        let responder = window.firstResponder
        hosting.rootView = AnyView(Color.clear.frame(width: size.width, height: size.height))
        try await until("the old file board unmounts") { hosting.layoutSubtreeIfNeeded(); return oldScroll.window == nil }
        let later = root.appendingPathComponent("later.txt")
        try Data("later".utf8).write(to: later)
        await module.importFiles([later])
        hosting.rootView = board()
        try await until("returning restores the same file and partial row") {
            guard let current = scroll(), current !== oldScroll else { return false }
            return session.anchor?.id == held.id && abs(current.documentVisibleRect.minY - savedY) < 1
        }
        #expect(window.firstResponder === responder)
        try click(point, in: window)
        try await until("the same point still acts on the original file") { receiver.ids.count == 2 && module.attachments == 0 }
        #expect(receiver.ids == [original, original])
    }

    @Test func fifthFileScrollsInPlaceOnVerticalAndHorizontalHosts() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let sources = (0..<5).map { root.appendingPathComponent("file-\($0).txt") }
        for source in sources { try Data(source.lastPathComponent.utf8).write(to: source) }
        for size in [CGSize(width: 248, height: 144), CGSize(width: 216, height: 248)] {
            let receiver = BoardAttachments()
            let module = FileTrayModule(store: TrayFileStore(root: root.appendingPathComponent("saved-\(Int(size.width))")),
                                        attachmentService: receiver)
            try module.start()
            defer { module.stop() }
            await module.importFiles(sources)
            let frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.orderOut(nil); window.close() }
            let hosting = NSHostingView(rootView: FileTraySurface(module).frame(width: size.width, height: size.height)
                .environment(\.accessibilityEnabled, true)
                .transaction { $0.disablesAnimations = true })
            hosting.sizingOptions = []
            hosting.frame = frame
            window.contentView = hosting
            window.center()
            window.orderFront(nil)
            func boardScroll() -> NSScrollView? {
                hosting.layoutSubtreeIfNeeded()
                return views(hosting).compactMap { $0 as? NSScrollView }.first
            }
            func offsetFromLatest(_ scroll: NSScrollView) -> CGFloat {
                guard let document = scroll.documentView else { return .infinity }
                return document.isFlipped ? document.bounds.maxY - scroll.documentVisibleRect.maxY
                    : scroll.documentVisibleRect.minY - document.bounds.minY
            }
            try await until("a four-file viewport at the latest end") {
                guard let scroll = boardScroll(), let document = scroll.documentView else { return false }
                return scroll.contentView.bounds.height <= 145 &&
                    document.bounds.height - scroll.contentView.bounds.height >= 60 && abs(offsetFromLatest(scroll)) <= 2
            }
            let scroll = try #require(boardScroll())
            func observation() -> String {
                "size=\(size) visible=\(scroll.documentVisibleRect) document=\(String(describing: scroll.documentView?.bounds)) " +
                    "offsetFromLatest=\(offsetFromLatest(scroll)) received=\(receiver.ids)"
            }
            func documentFrame() -> NSRect {
                hosting.layoutSubtreeIfNeeded()
                guard let document = scroll.documentView else { return .null }
                return document.convert(document.bounds, to: nil)
            }
            let clip = scroll.contentView
            let viewport = clip.convert(clip.bounds, to: nil)
            try await scrollDown(scroll, in: window, delta: 24)
            try await until("the fifth file reaches the top of the viewport", diagnostics: observation) {
                abs(documentFrame().maxY - viewport.maxY) <= 1 && offsetFromLatest(scroll) >= 55
            }
            #expect(module.archivedFiles.count == 5 && module.rowCount == 2)
            let held = try #require(module.archivedFiles.last)
            // SwiftUI's lazy grid may omit visible cells from AXChildren. Use
            // the same physical point twice and inspect the actual recipient
            // of the button action. Window coordinates increase upwards.
            let point = NSPoint(x: viewport.minX + viewport.width * 0.75, y: viewport.maxY - viewport.height * 0.25)
            try click(point, in: window)
            try await until("the upper right button delivers the oldest file", diagnostics: observation) {
                !receiver.ids.isEmpty && module.attachments == 0
            }
            try #require(receiver.ids == [held.id])
            let before = documentFrame()
            let later = root.appendingPathComponent("sixth-\(Int(size.width)).txt")
            try Data("new".utf8).write(to: later)
            await module.importFiles([later])
            try await until("a new row appears below the held history", diagnostics: observation) {
                let after = documentFrame()
                return after.height > before.height + 60 && offsetFromLatest(scroll) >= 120 &&
                    abs(before.midX - after.midX) <= 1 && abs(before.maxY - after.maxY) <= 1
            }
            try click(point, in: window)
            try await until("the same point still delivers the original file", diagnostics: observation) {
                receiver.ids.count >= 2 && module.attachments == 0
            }
            #expect(receiver.ids == [held.id, held.id])
            try await scrollDown(scroll, in: window, delta: -48)
            try await until("the board returns to its latest end", diagnostics: observation) {
                abs(documentFrame().height - before.height) <= 1 && abs(offsetFromLatest(scroll)) <= 2
            }
            let added = try #require(module.archivedFiles.first)
            #expect(added.url.lastPathComponent == later.lastPathComponent)
            #expect(module.archivedFiles.count == 6 && module.rowCount == 2)
            try click(NSPoint(x: point.x, y: viewport.minY + viewport.height * 0.25), in: window)
            try await until("the lower right button delivers the new file", diagnostics: observation) {
                receiver.ids.count >= 3 && module.attachments == 0
            }
            #expect(receiver.ids == [held.id, held.id, added.id])
        }
    }

    @Test func scrolledSelectionSurvivesLeavingReturningAndAnInventoryRefresh() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-file-browse-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let sources = (0..<60).map { root.appendingPathComponent(String(format: "Browse-%02d.txt", $0)) }
        for source in sources { try Data(source.lastPathComponent.utf8).write(to: source) }
        let module = FileTrayModule(existingRoot: root.appendingPathComponent("saved"))
        try module.start()
        defer { module.stop() }
        await module.importFiles(sources)
        let navigation = FileArchiveNavigationState()
        navigation.query = "Browse-"
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 720, height: 420),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        func archive() -> AnyView {
            AnyView(FileArchiveView(module: module, navigation: navigation)
                .frame(width: 720, height: 420)
                .environment(\.accessibilityEnabled, true)
                .transaction { $0.disablesAnimations = true })
        }
        let hosting = NSHostingView(rootView: archive())
        hosting.sizingOptions = []
        hosting.frame = CGRect(x: 0, y: 0, width: 720, height: 420)
        window.contentView = hosting
        window.center()
        window.orderFront(nil)
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet); sheet.orderOut(nil) }
            window.orderOut(nil)
            window.close()
        }
        let screen = try #require(window.screen, "Native scrolling and the preview sheet require a real screen")
        try #require(screen.visibleFrame.contains(window.frame), "The archive fixture must be inside its visible screen")
        func scroll() -> NSScrollView? {
            hosting.layoutSubtreeIfNeeded()
            return views(hosting).compactMap { $0 as? NSScrollView }.first
        }
        try await until("the populated archive has a native scroll view") {
            guard let value = scroll(), let document = value.documentView else { return false }
            return document.bounds.height > value.contentView.bounds.height + 700
        }
        let initialScroll = try #require(scroll())
        // Moving NSClipView directly bypasses SwiftUI's user-scroll path. Send
        // a complete native wheel gesture through the actual hit responder;
        // neither the content offset nor the binding is assigned by the test.
        try await scrollDown(initialScroll, in: window)
        func scrollObservation() -> String {
            let anchor = navigation.scrollID?.uuidString ?? "nil"
            return "offsetY=\(initialScroll.contentView.bounds.minY) documentHeight=\(initialScroll.documentView?.bounds.height ?? 0) " +
                "viewportHeight=\(initialScroll.contentView.bounds.height) anchor=\(anchor)"
        }
        try await until("native scrolling publishes a noninitial content anchor", diagnostics: scrollObservation) {
            guard let anchor = navigation.scrollID else { return false }
            return anchor != module.archivedFiles.first?.id && initialScroll.contentView.bounds.minY > 500
        }
        print("FILE_ARCHIVE_NATIVE_SCROLL \(scrollObservation())")
        let clip = initialScroll.contentView
        let middle = clip.convert(CGPoint(x: clip.bounds.midX, y: clip.bounds.midY), to: nil)
        try click(middle, in: window)
        try await until("a real archive row click selects one file") { navigation.selection.ids.count == 1 }
        let selected = navigation.selection.ids
        // The production archive owns previewFile and the sheet. Exercise its
        // visible action instead of presenting a test-only preview host here.
        try await until("the selected row exposes the production preview button") {
            hosting.layoutSubtreeIfNeeded()
            return Native.accessibilityNode("file-archive-preview", in: window) != nil
        }
        let anchor = try #require(navigation.scrollID)
        let before = initialScroll.contentView.bounds.minY
        let rowPitch = try #require(initialScroll.documentView).bounds.height / CGFloat(sources.count)
        #expect(navigation.query == "Browse-")
        let preview = try #require(Native.accessibilityNode("file-archive-preview", in: window))
        #expect(Native.accessibilityPress(preview))
        func sheetObservation() -> String {
            guard let sheet = window.attachedSheet else {
                return "attachedSheet=nil parentVisible=\(window.isVisible) parentKey=\(window.isKeyWindow)"
            }
            return "sheetVisible=\(sheet.isVisible) frame=\(sheet.frame) " +
                "name=\(Native.accessibilityNode("file-quick-look-name", in: sheet) != nil) " +
                "close=\(Native.accessibilityNode("file-quick-look-close", in: sheet) != nil)"
        }
        try await until("the archive presents the real Quick Look sheet", diagnostics: sheetObservation) {
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            guard let sheet = window.attachedSheet, sheet.isVisible else { return false }
            sheet.contentView?.layoutSubtreeIfNeeded()
            sheet.contentView?.displayIfNeeded()
            return Native.accessibilityNode("file-quick-look-name", in: sheet) != nil &&
                Native.accessibilityNode("file-quick-look-close", in: sheet) != nil
        }
        let sheet = try #require(window.attachedSheet)
        let selectedID = try #require(selected.first)
        let originalIndex = try #require(module.archivedFiles.firstIndex(where: { $0.id == selectedID }))
        let neighbour = module.archivedFiles[originalIndex + 1]
        let next = try #require(Native.accessibilityNode("file-quick-look-next", in: sheet))
        #expect(Native.accessibilityPress(next))
        try await until("the next page hands off only its own saved copy", diagnostics: sheetObservation) {
            Native.accessibilityNode("file-quick-look-drag-" + neighbour.id.uuidString, in: sheet) != nil
        }
        #expect(navigation.selection.ids == selected)
        let previous = try #require(Native.accessibilityNode("file-quick-look-previous", in: sheet))
        #expect(Native.accessibilityPress(previous))
        try await until("the previous page restores the original file", diagnostics: sheetObservation) {
            Native.accessibilityNode("file-quick-look-drag-" + selectedID.uuidString, in: sheet) != nil
        }
        let close = try #require(Native.accessibilityNode("file-quick-look-close", in: sheet))
        let closeFrame = Native.accessibilityFrame(close)
        print("FILE_ARCHIVE_QUICK_LOOK_AX name=file-quick-look-name close=file-quick-look-close frame=\(closeFrame)")
        #expect(closeFrame.width >= 20 && closeFrame.height >= 20 && sheet.frame.contains(closeFrame))
        #expect(navigation.query == "Browse-" && navigation.selection.ids == selected)
        #expect(Native.accessibilityPress(close))
        try await until("the production close action dismisses Quick Look", diagnostics: sheetObservation) {
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            return window.attachedSheet == nil
        }
        let afterPreview = try #require(scroll())
        #expect(abs(afterPreview.contentView.bounds.minY - before) < 1)
        #expect(navigation.query == "Browse-" && navigation.selection.ids == selected && navigation.scrollID == anchor)
        print("FILE_ARCHIVE_QUICK_LOOK_RETURN beforeY=\(before) afterY=\(afterPreview.contentView.bounds.minY) selection=\(selected.count)")

        hosting.rootView = AnyView(Color.clear.frame(width: 720, height: 420))
        try await until("the archive has left the window") { scroll() == nil }
        #expect(navigation.selection.ids == selected && navigation.scrollID == anchor)
        hosting.rootView = archive()
        func restoredObservation() -> String {
            hosting.layoutSubtreeIfNeeded()
            let candidates = views(hosting).compactMap { $0 as? NSScrollView }
            let positions = candidates.map {
                "offsetY=\($0.contentView.bounds.minY) documentHeight=\($0.documentView?.bounds.height ?? 0) " +
                    "viewportHeight=\($0.contentView.bounds.height)"
            }.joined(separator: " | ")
            let currentAnchor = navigation.scrollID?.uuidString ?? "nil"
            let savedIndex = module.archivedFiles.firstIndex { $0.id == anchor }
            let currentIndex = module.archivedFiles.firstIndex { $0.id == navigation.scrollID }
            return "beforeY=\(before) rowPitch=\(rowPitch) savedAnchor=\(anchor) currentAnchor=\(currentAnchor) " +
                "savedIndex=\(savedIndex.map(String.init) ?? "nil") currentIndex=\(currentIndex.map(String.init) ?? "nil") " +
                "selection=\(navigation.selection.ids.count) files=\(module.archivedFiles.count) " +
                "revision=\(module.archiveRevision) scrolls=[\(positions)]"
        }
        try await until("the retained anchor is visible after page recreation", diagnostics: restoredObservation) {
            guard let restored = scroll() else { return false }
            return abs(restored.contentView.bounds.minY - before) <= rowPitch + 1
        }
        let restored = try #require(scroll())
        #expect(navigation.query == "Browse-" && navigation.selection.ids == selected)
        #expect(navigation.scrollID == anchor)
        #expect(restored.contentView.bounds.minY > 500)
        print("FILE_ARCHIVE_NATIVE_RETURN \(restoredObservation())")

        let returnedPosition = restored.contentView.bounds.origin
        await module.refresh()
        try await Task.sleep(for: .milliseconds(80))
        hosting.layoutSubtreeIfNeeded()
        #expect(abs(restored.contentView.bounds.minY - returnedPosition.y) < 1)
        #expect(navigation.selection.ids == selected && navigation.query == "Browse-")
        #expect(module.archivedFiles.count == sources.count)
        module.stop()
        await module.finishStopping()
    }

    private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    private func until(_ stage: String, diagnostics: () -> String = { "" },
                       sourceLocation: SourceLocation = #_sourceLocation, _ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !ready(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(15)) }
        try #require(ready(), "Timed out: \(stage). \(diagnostics())", sourceLocation: sourceLocation)
    }

    private func scrollDown(_ scroll: NSScrollView, in window: NSWindow, delta: Int32 = -80) async throws {
        try #require(window.isVisible && window.screen != nil)
        let content = try #require(window.contentView)
        for index in 0...8 {
            content.layoutSubtreeIfNeeded()
            let clip = scroll.contentView
            let point = clip.convert(CGPoint(x: clip.bounds.midX, y: clip.bounds.midY), to: nil)
            let hitPoint = content.superview?.convert(point, from: nil) ?? point
            let hit = try #require(content.hitTest(hitPoint))
            var ancestor: NSView? = hit
            while let view = ancestor, view !== scroll { ancestor = view.superview }
            try #require(ancestor === scroll && hit.window === window,
                "Wheel input must hit the actual archive scroll hierarchy in its window")
            let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: index < 8 ? delta : 0, wheel2: 0, wheel3: 0))
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            // Core Graphics phase values: began = 1, changed = 2, ended = 4.
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: index == 0 ? 1 : index < 8 ? 2 : 4)
            let screen = window.convertPoint(toScreen: point)
            cg.location = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screen.y)
            let event = try #require(NSEvent(cgEvent: cg))
            #expect(event.type == .scrollWheel && event.hasPreciseScrollingDeltas)
            let phase: NSEvent.Phase = index == 0 ? .began : index < 8 ? .changed : .ended
            #expect(event.phase.contains(phase))
            if index == 0 {
                print("FILE_ARCHIVE_WHEEL deltaY=\(event.scrollingDeltaY) responder=\(String(reflecting: type(of: hit)))")
            }
            hit.scrollWheel(with: event)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func click(_ point: NSPoint, in window: NSWindow) throws {
        let now = ProcessInfo.processInfo.systemUptime
        let down = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
            timestamp: now, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let up = try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [],
            timestamp: now + 0.02, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
        NSApp.postEvent(up, atStart: true)
        NSApp.postEvent(down, atStart: true)
        while let event = NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseUp], until: Date(), inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
    }
}
