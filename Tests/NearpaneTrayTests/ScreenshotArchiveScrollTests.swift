import AppKit
import SwiftUI
import Testing
import RiftletCore
@testable import NearpaneTray

@MainActor @Suite(.serialized)
struct ScreenshotArchiveScrollTests {
    @Test func selectedImageStaysVisibleThroughDetailReflowAndSettingsReturn() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-archive-scroll-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        var records: [AssetRecord] = []
        let now = Date()
        for index in 0..<5 {
            records.append(try await store.importAsset(.init(sourceKey: "scroll-\(index)", fileName: "scroll-\(index).png",
                sha256: String(repeating: "a", count: 64), byteCount: 3, pixelWidth: 40, pixelHeight: 20,
                mediaType: "image/png", capturedAt: now.addingTimeInterval(Double(index)), origin: .synthetic)))
        }
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try module.start(); await module.connect()
        let navigation = ScreenshotArchiveNavigationState()
        let target = try #require(records.first).id // Fifth item in newest-first order.
        let identifier = "archive-capture-" + target.uuidString
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000)
            : CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let window = NSPanel(contentRect: CGRect(origin: origin, size: CGSize(width: 680, height: 450)),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        func archiveContent() -> AnyView {
            AnyView(ScreenshotArchiveView(module: module, navigation: navigation)
                .frame(width: 680, height: 450)
                .environment(\.accessibilityEnabled, true)
                .transaction { $0.disablesAnimations = true })
        }
        let hosting = NSHostingView(rootView: archiveContent())
        hosting.sizingOptions = []
        hosting.frame = CGRect(x: 0, y: 0, width: 680, height: 450)
        window.contentView = hosting
        window.orderFront(nil)
        defer { window.orderOut(nil); window.close(); module.stop() }

        func visible() -> Bool {
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            guard let tile = node(identifier, in: window), let grid = node("screenshot-archive-grid", in: window) else { return false }
            let tileFrame = frame(tile), gridFrame = frame(grid)
            return tileFrame.width > 100 && tileFrame.height > 100
                && gridFrame.insetBy(dx: -1, dy: -1).contains(tileFrame)
        }
        try await until("initial fifth screenshot is visible", condition: visible)
        let initial = frame(try #require(node(identifier, in: window)))
        #expect(press(try #require(node(identifier, in: window))))
        try await until("detail has narrowed the grid and kept its image visible") {
            guard navigation.selectedID == target, node("screenshot-library-back", in: window) != nil,
                  let tile = node(identifier, in: window) else { return false }
            return frame(tile).width > initial.width + 20 && visible()
        }

        #expect(press(try #require(node("screenshot-library-back", in: window))))
        try await until("return to the wider grid keeps the former detail visible") {
            navigation.selectedID == nil && visible()
        }
        #expect(press(try #require(node(identifier, in: window))))
        try await until("reopened detail is visible") {
            navigation.selectedID == target && node("screenshot-library-back", in: window) != nil && visible()
        }
        hosting.rootView = AnyView(Color.clear)
        try await until("archive has left the main window") { node(identifier, in: window) == nil }
        hosting.rootView = archiveContent()
        try await until("Settings return restores the selected image") {
            guard navigation.selectedID == target, node("screenshot-library-back", in: window) != nil,
                  let tile = node(identifier, in: window) else { return false }
            return frame(tile).width > initial.width + 20 && visible()
        }

        // A user can scroll away from the image while its detail remains open.
        // An ordinary archive refresh must not pull that browsing position back.
        let scroll = try #require(nativeViews(hosting).compactMap { $0 as? NSScrollView }.first)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await Task.sleep(for: .milliseconds(60))
        let position = scroll.contentView.bounds.origin
        await module.refresh()
        try await Task.sleep(for: .milliseconds(120))
        hosting.layoutSubtreeIfNeeded()
        #expect(abs(scroll.contentView.bounds.minY - position.y) < 1)
        #expect(navigation.selectedID == target)
        module.stop(); await module.finishStopping()
    }

    private func until(_ description: String, condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition(), "\(description)")
    }

    private func nativeViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(nativeViews) }

    private func node(_ identifier: String, in window: NSWindow) -> NSObject? {
        window.contentView?.layoutSubtreeIfNeeded()
        window.contentView?.displayIfNeeded()
        var pending: [AnyObject] = [window]
        if let content = window.contentView { pending.append(contentsOf: nativeViews(content)) }
        var visited = Set<ObjectIdentifier>()
        while let object = pending.popLast(), visited.count < 1000 {
            guard !(object is NSApplication), visited.insert(ObjectIdentifier(object)).inserted,
                  let value = object as? NSObject else { continue }
            if let other = value as? NSWindow, other !== window { continue }
            if (property(value, "accessibilityIdentifier") as? String
                ?? legacyProperty(value, "AXIdentifier") as? String) == identifier { return value }
            for (name, attribute) in [("accessibilityChildren", "AXChildren"), ("accessibilityContents", "AXContents"),
                ("accessibilityVisibleChildren", "AXVisibleChildren"),
                ("accessibilityChildrenInNavigationOrder", "AXChildrenInNavigationOrder")] {
                if let children = property(value, name) as? [AnyObject]
                    ?? legacyProperty(value, attribute) as? [AnyObject] { pending.append(contentsOf: children) }
            }
        }
        return nil
    }

    private func property(_ object: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
    }

    private func legacyProperty(_ object: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        return object.responds(to: selector) ? object.perform(selector, with: name)?.takeUnretainedValue() : nil
    }

    private func frame(_ object: NSObject) -> CGRect {
        if let accessible = object as? any NSAccessibilityProtocol { return accessible.accessibilityFrame() }
        let selector = NSSelectorFromString("accessibilityFrame")
        guard object.responds(to: selector) else { return .zero }
        typealias Frame = @convention(c) (AnyObject, Selector) -> CGRect
        return unsafeBitCast(object.method(for: selector), to: Frame.self)(object, selector)
    }

    private func press(_ object: NSObject) -> Bool {
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard object.responds(to: selector) else { return false }
        typealias Press = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(object.method(for: selector), to: Press.self)(object, selector)
    }
}
