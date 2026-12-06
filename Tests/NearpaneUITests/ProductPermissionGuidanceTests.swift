import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct ProductPermissionGuidanceTests {
    @Test func guideFitsMinimumMainWindowAndKeepsDismissOutsideScrollingList() async throws {
        _ = NSApplication.shared
        let permissions = ProductPermissions(read: { _ in .notGranted }, request: { _ in }, open: { _ in })
        let requirements = (0..<12).map { index in
            ProductPermissionRequirement(.automation("fixture.\(index)"), title: "测试播放器 \(index)",
                purpose: "读取当前歌曲并响应播放控制；这是用于验证滚动和窗口边界的权限说明。", modules: ["fixture"])
        }
        permissions.start { requirements }
        defer { permissions.stop() }
        await permissions.refresh()
        permissions.guide(moduleID: "fixture")
        for _ in 0..<100 where !permissions.isGuidancePresented { await Task.yield() }
        try #require(permissions.isGuidancePresented)

        let panel = NSPanel(contentRect: .init(x: 40, y: 40, width: 740, height: 520),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let hosting = NSHostingView(rootView: Color.clear.frame(minWidth: 740, minHeight: 520)
            .modifier(ProductPermissionGuidanceOverlay(permissions: permissions))
            .environment(\.accessibilityEnabled, true))
        hosting.sizingOptions = []
        hosting.frame = .init(x: 0, y: 0, width: 740, height: 520)
        panel.contentView = hosting
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.contentView = nil; panel.close() }

        var close: NSObject?
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        repeat {
            hosting.layoutSubtreeIfNeeded()
            close = find(identifier: "product-permission-guidance-close", in: hosting)
            if close != nil { break }
            try await Task.sleep(for: .milliseconds(30))
        } while ContinuousClock.now < deadline
        let dismiss = try #require(close)
        #expect(hosting.fittingSize.width <= 742 && hosting.fittingSize.height <= 522)
        let dismissFrame = accessibilityFrame(dismiss)
        let visible = panel.convertToScreen(hosting.bounds)
        #expect(!dismissFrame.isEmpty && visible.contains(dismissFrame))
        let scroll = try #require(nativeViews(hosting).compactMap { $0 as? NSScrollView }.first)
        let document = try #require(scroll.documentView)
        #expect(document.frame.height > scroll.contentSize.height)
        let scrollFrame = panel.convertToScreen(scroll.convert(scroll.bounds, to: nil))
        #expect(visible.contains(scrollFrame))
        #expect(!scrollFrame.intersects(dismissFrame))
        permissions.dismissGuidance()
        hosting.layoutSubtreeIfNeeded()
        #expect(hosting.fittingSize.height <= 522)
    }

    private func nativeViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(nativeViews) }

    private func find(identifier: String, in view: NSView) -> NSObject? {
        var pending: [AnyObject] = [view]
        var visited = Set<ObjectIdentifier>()
        while let object = pending.popLast(), visited.count < 1_000 {
            guard !(object is NSApplication), visited.insert(ObjectIdentifier(object)).inserted,
                  let node = object as? NSObject else { continue }
            let id = NSSelectorFromString("accessibilityIdentifier")
            if node.responds(to: id), node.perform(id)?.takeUnretainedValue() as? String == identifier { return node }
            if let view = node as? NSView { pending.append(contentsOf: view.subviews) }
            for name in ["accessibilityChildren", "accessibilityContents", "accessibilityChildrenInNavigationOrder"] {
                let selector = NSSelectorFromString(name)
                guard node.responds(to: selector), let children = node.perform(selector)?.takeUnretainedValue() as? [AnyObject] else { continue }
                pending.append(contentsOf: children)
            }
        }
        return nil
    }

    private func accessibilityFrame(_ object: NSObject) -> CGRect {
        let selector = NSSelectorFromString("accessibilityFrame")
        guard object.responds(to: selector) else { return .zero }
        typealias FrameMethod = @convention(c) (AnyObject, Selector) -> CGRect
        let method = unsafeBitCast(object.method(for: selector), to: FrameMethod.self)
        return method(object, selector)
    }
}
