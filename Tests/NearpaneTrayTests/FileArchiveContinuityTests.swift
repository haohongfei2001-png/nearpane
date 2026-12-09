import AppKit
import SwiftUI
import Testing
@testable import NearpaneTray

/// Uses the production archive and native scroll/mouse paths. Replacing the
/// hosted page models the same teardown as visiting another main-window page;
/// it does not claim the app's navigation toolbar or an external file transfer.
@MainActor @Suite(.serialized)
struct FileArchiveContinuityTests {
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
        let window = NSWindow(contentRect: CGRect(x: 10_000, y: 10_000, width: 720, height: 420),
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
        window.orderFront(nil)
        defer { window.orderOut(nil); window.close() }
        func scroll() -> NSScrollView? {
            hosting.layoutSubtreeIfNeeded()
            return views(hosting).compactMap { $0 as? NSScrollView }.first
        }
        try await until("the populated archive has a native scroll view") {
            guard let value = scroll(), let document = value.documentView else { return false }
            return document.bounds.height > value.contentView.bounds.height + 700
        }
        let initialScroll = try #require(scroll())
        initialScroll.contentView.scroll(to: CGPoint(x: 0, y: 650))
        initialScroll.reflectScrolledClipView(initialScroll.contentView)
        try await until("native scrolling publishes a noninitial content anchor") {
            guard let anchor = navigation.scrollID else { return false }
            return anchor != module.archivedFiles.first?.id && initialScroll.contentView.bounds.minY > 500
        }
        let clip = initialScroll.contentView
        let middle = clip.convert(CGPoint(x: clip.bounds.midX, y: clip.bounds.midY), to: nil)
        try click(middle, in: window)
        try await until("a real archive row click selects one file") { navigation.selection.ids.count == 1 }
        let selected = navigation.selection.ids
        let anchor = try #require(navigation.scrollID)
        let before = initialScroll.contentView.bounds.minY
        let rowPitch = try #require(initialScroll.documentView).bounds.height / CGFloat(sources.count)
        #expect(navigation.query == "Browse-")

        hosting.rootView = AnyView(Color.clear.frame(width: 720, height: 420))
        try await until("the archive has left the window") { scroll() == nil }
        #expect(navigation.selection.ids == selected && navigation.scrollID == anchor)
        hosting.rootView = archive()
        try await until("the retained anchor is visible after page recreation") {
            guard let restored = scroll() else { return false }
            return abs(restored.contentView.bounds.minY - before) <= rowPitch + 1
        }
        let restored = try #require(scroll())
        #expect(navigation.query == "Browse-" && navigation.selection.ids == selected)
        #expect(navigation.scrollID == anchor)
        #expect(restored.contentView.bounds.minY > 500)
        print("FILE_ARCHIVE_NATIVE_RETURN beforeY=\(before) afterY=\(restored.contentView.bounds.minY) selection=\(selected.count)")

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

    private func until(_ stage: String, _ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !ready(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(15)) }
        try #require(ready(), "Timed out: \(stage)")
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
