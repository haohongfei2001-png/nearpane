import AppKit
import SwiftUI
import Testing
import NearpaneCore

@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct DomainButtonBoardTests {
    private let preferences: [ModulePreference] = [
        .init(id: BuiltinCatalog.memo, enabled: true),
        .init(id: BuiltinCatalog.files, enabled: true, pinned: false)
    ]

    @Test func automaticMoreChoiceExposesTheWorkspaceAndItsNextManualRepeatClosesIt() async throws {
        let selection = DualSurfaceSelection()
        selection.presentAutomatically(BuiltinCatalog.files, favoriteIDs: [BuiltinCatalog.memo])
        #expect(selection.overflowExpanded && !selection.manuallySelected)
        let panel = makePanel(selection: selection)
        defer { panel.orderOut(nil); panel.close() }

        let automaticChoice = try await requireNode("nearpane-domain-" + BuiltinCatalog.files, in: panel)
        #expect(Self.press(automaticChoice))
        #expect(selection.activeModuleID == BuiltinCatalog.files)
        #expect(selection.manuallySelected && !selection.overflowExpanded)

        // Reopen the real More button, then repeat the now-manual domain choice.
        let more = try await requireNode("nearpane-domain-more", in: panel)
        #expect(Self.press(more))
        #expect(selection.overflowExpanded)
        let manualChoice = try await requireNode("nearpane-domain-" + BuiltinCatalog.files, in: panel)
        #expect(Self.press(manualChoice))
        #expect(selection.activeModuleID == nil)
        #expect(!selection.manuallySelected && !selection.overflowExpanded)
    }

    @Test func anAutomaticallyPresentedFavoriteStillClosesOnItsDirectRepeat() async throws {
        let selection = DualSurfaceSelection()
        selection.presentAutomatically(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        let panel = makePanel(selection: selection)
        defer { panel.orderOut(nil); panel.close() }
        let favorite = try await requireNode("nearpane-domain-" + BuiltinCatalog.memo, in: panel)
        #expect(Self.press(favorite))
        #expect(selection.activeModuleID == nil && !selection.manuallySelected)
        #expect(!selection.overflowExpanded)
    }

    private func makePanel(selection: DualSurfaceSelection) -> NSPanel {
        _ = NSApplication.shared
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000) :
            CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: CGSize(width: 228, height: 140)),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false)
        let hosting = NSHostingView(rootView: BoardHarness(host: host, selection: selection,
            preferences: preferences)
            .frame(width: 228, height: 140)
            .environment(\.accessibilityEnabled, true)
            .transaction { $0.disablesAnimations = true })
        hosting.sizingOptions = []
        hosting.frame = CGRect(x: 0, y: 0, width: 228, height: 140)
        panel.contentView = hosting
        panel.orderFront(nil)
        return panel
    }

    private func requireNode(_ identifier: String, in panel: NSPanel) async throws -> NSObject {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        var nodes: [NSObject] = []
        repeat {
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.contentView?.displayIfNeeded()
            nodes = Self.nodes(in: panel)
            if let node = nodes.first(where: { Self.identifier($0) == identifier }) { return node }
            try? await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline
        let rendered = nodes.map { [Self.identifier($0), Self.value($0, "accessibilityRole") as? String,
            Self.value($0, "accessibilityLabel") as? String].compactMap { $0 }.joined(separator: ":") }
        return try #require(nodes.first(where: { Self.identifier($0) == identifier }),
            "Missing \(identifier); visible=\(panel.isVisible), frame=\(panel.frame), AX nodes=\(rendered)")
    }

    private static func nodes(in panel: NSPanel) -> [NSObject] {
        var queue: [AnyObject] = [panel]
        if let content = panel.contentView {
            queue.append(content)
            // SwiftUI can expose lazy/conditional children through semantic hit
            // testing before listing them in AXChildren. This sends no input.
            for view in nativeViews(content) where view === content || view.accessibilityRole() == .group {
                let visible = view.visibleRect.intersection(view.bounds)
                for y in stride(from: visible.minY + 12, to: visible.maxY, by: 24) {
                    for x in stride(from: visible.minX + 12, to: visible.maxX, by: 24) {
                        let point = panel.convertPoint(toScreen: view.convert(CGPoint(x: x, y: y), to: nil))
                        if let hit = view.accessibilityHitTest(point) { queue.append(hit as AnyObject) }
                    }
                }
            }
        }
        var seen = Set<ObjectIdentifier>()
        var result: [NSObject] = []
        while let object = queue.popLast(), seen.count < 500 {
            guard !(object is NSApplication), seen.insert(ObjectIdentifier(object)).inserted,
                  let node = object as? NSObject else { continue }
            if let owner = node as? NSWindow, owner !== panel { continue }
            if let owner = value(node, "accessibilityWindow"), owner !== panel { continue }
            result.append(node)
            if let view = object as? NSView { queue.append(contentsOf: view.subviews) }
            for (name, attribute) in [("accessibilityChildren", "AXChildren"), ("accessibilityContents", "AXContents"),
                                     ("accessibilityVisibleChildren", "AXVisibleChildren"),
                                     ("accessibilityChildrenInNavigationOrder", "AXChildrenInNavigationOrder")] {
                let children = value(node, name) as? [Any] ?? legacyValue(node, attribute) as? [Any] ?? []
                queue.append(contentsOf: children.prefix(100).map { $0 as AnyObject })
            }
        }
        return result
    }

    private static func nativeViews(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { nativeViews($0) }
    }

    private static func identifier(_ object: NSObject) -> String? {
        (object as? any NSAccessibilityProtocol)?.accessibilityIdentifier()
            ?? value(object, "accessibilityIdentifier") as? String
            ?? legacyValue(object, "AXIdentifier") as? String
    }

    private static func value(_ object: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
    }

    private static func legacyValue(_ object: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        return object.responds(to: selector) ? object.perform(selector, with: name)?.takeUnretainedValue() : nil
    }

    private static func press(_ object: NSObject) -> Bool {
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard object.responds(to: selector) else { return false }
        typealias Press = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(object.method(for: selector), to: Press.self)(object, selector)
    }
}

@MainActor private struct BoardHarness: View {
    let host: HostSession
    let selection: DualSurfaceSelection
    let preferences: [ModulePreference]

    var body: some View {
        if selection.overflowExpanded {
            DomainButtonOverflowBoard(host: host, selection: selection, preferences: preferences,
                edge: .right, thickness: 228, settings: .init(), modules: nil, captureSessionActive: false)
        } else {
            DomainButtonBoard(host: host, selection: selection, preferences: preferences,
                edge: .right, thickness: 228, settings: .init(), modules: nil, captureSessionActive: false)
        }
    }
}
