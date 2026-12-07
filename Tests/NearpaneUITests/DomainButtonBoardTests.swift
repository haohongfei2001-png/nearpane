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

        let automaticChoice = try #require(await waitForNode("nearpane-domain-" + BuiltinCatalog.files, in: panel))
        #expect(Self.press(automaticChoice))
        #expect(selection.activeModuleID == BuiltinCatalog.files)
        #expect(selection.manuallySelected && !selection.overflowExpanded)

        // Reopen the real More button, then repeat the now-manual domain choice.
        let more = try #require(await waitForNode("nearpane-domain-more", in: panel))
        #expect(Self.press(more))
        #expect(selection.overflowExpanded)
        let manualChoice = try #require(await waitForNode("nearpane-domain-" + BuiltinCatalog.files, in: panel))
        #expect(Self.press(manualChoice))
        #expect(selection.activeModuleID == nil)
        #expect(!selection.manuallySelected && !selection.overflowExpanded)
    }

    @Test func anAutomaticallyPresentedFavoriteStillClosesOnItsDirectRepeat() async throws {
        let selection = DualSurfaceSelection()
        selection.presentAutomatically(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        let panel = makePanel(selection: selection)
        defer { panel.orderOut(nil); panel.close() }
        let favorite = try #require(await waitForNode("nearpane-domain-" + BuiltinCatalog.memo, in: panel))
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
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false)
        panel.contentView = NSHostingView(rootView: BoardHarness(host: host, selection: selection,
            preferences: preferences))
        panel.orderFront(nil)
        return panel
    }

    private func waitForNode(_ identifier: String, in panel: NSPanel) async -> NSObject? {
        for _ in 0..<100 {
            panel.contentView?.layoutSubtreeIfNeeded()
            if let node = Self.node(identifier, in: panel) { return node }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }

    private static func node(_ identifier: String, in panel: NSPanel) -> NSObject? {
        var queue: [NSObject] = [panel]
        if let content = panel.contentView { queue.append(content) }
        var seen = Set<ObjectIdentifier>()
        while let object = queue.popLast(), seen.count < 500 {
            guard seen.insert(ObjectIdentifier(object)).inserted else { continue }
            if value(object, "accessibilityIdentifier") as? String == identifier { return object }
            if let view = object as? NSView { queue.append(contentsOf: view.subviews) }
            for name in ["accessibilityChildren", "accessibilityContents", "accessibilityChildrenInNavigationOrder"] {
                queue.append(contentsOf: (value(object, name) as? [NSObject] ?? []).prefix(100))
            }
        }
        return nil
    }

    private static func value(_ object: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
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
