#if DEBUG && canImport(NearpaneTray) && canImport(NearpaneLyricsModule)
import AppKit
import CoreFoundation
import SwiftUI
import Testing
import NearpaneCore
import LyricCore
import LyricPlayback
@testable import NearpaneTray
@testable import NearpaneUI

/// Real production content and event dispatch with isolated local file data.
/// Playback is a deterministic fixture, not a claim of controlling a player.
@MainActor @Suite(.serialized)
struct DomainWorkspaceAdoptionTests {
    @Test func clickingAnAutomaticallyPresentedFileProtectsItFromTheNextMusicArrival() async throws {
        try await verifyAdoption(using: .mouse)
    }

    @Test func anAccessibilityFilePressProtectsItsWorkspaceFromTheNextMusicArrival() async throws {
        try await verifyAdoption(using: .accessibility)
    }

    private enum Input: String { case mouse = "CLICK", accessibility = "AXPRESS" }

    private func verifyAdoption(using input: Input) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("domain-adoption-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("阅读资料.txt")
        try Data("内容操作归属验证".utf8).write(to: source)
        let modules = EmbeddedModules(support: root.appendingPathComponent("Nearpane"), testSession: root)
        var configuration = HostConfiguration()
        configuration.modules = BuiltinCatalog.productManifests.map {
            .init(id: $0.id, enabled: [BuiltinCatalog.files, BuiltinCatalog.lyrics].contains($0.id))
        }
        let host = modules.makeHost(store: MemoryConfigurationStore(configuration))
        await host.start()
        defer { host.stop() }
        let panel = EdgePanel(contentRect: NSRect(x: 10_000, y: 10_000, width: 240, height: 420),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        let view = AdoptionHostingView(rootView: EdgeSurfaceView(host: host, modules: modules)
            .frame(width: 240, height: 420).environment(\.accessibilityEnabled, true)
            .transaction { $0.disablesAnimations = true })
        view.sizingOptions = []
        view.frame = NSRect(x: 0, y: 0, width: 240, height: 420)
        panel.contentView = view
        panel.orderFront(nil)
        defer { panel.orderOut(nil); panel.close() }
        await settle(panel)
        await modules.fileTray.importFiles([source])
        await settle(panel)
        let selection = modules.domainSelection
        try #require(selection.activeModuleID == BuiltinCatalog.files && !selection.manuallySelected,
            "The new local import must reach the production automatic presentation path first.")
        let id = try #require(modules.fileTray.visibleIDs.first)
        let button = try await requireNode("file-board-item-" + id.uuidString, in: panel)
        let frame = accessibilityFrame(button)
        try #require(frame.width > 0 && frame.height > 0)
        let point = panel.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
        let localPoint = view.convert(point, from: nil)
        try #require(panel.isVisible && view.visibleRect.contains(localPoint),
            "The actual AX target must be inside the mounted production workspace: \(frame).")
        let nativeReceiver = try #require(view.hitTest(view.convert(localPoint, to: view.superview)))
        try #require(nativeReceiver.window === panel)
        try #require(selection.activeModuleID == BuiltinCatalog.files && !selection.manuallySelected,
            "Read-only semantic discovery must not adopt the workspace before the click.")
        let role = value(button, "accessibilityRole") as? String ?? "unknown"
        print("DOMAIN_ADOPTION_FILE_TARGET frame=\(frame) role=\(role) receiver=\(NSStringFromClass(type(of: nativeReceiver)))")
        switch input {
        case .mouse:
            try click(point, in: panel)
        case .accessibility:
            // No mouse/key input or retry: the actual business feedback below
            // proves that this one semantic action reached the production view.
            let receipt = performPress(button)
            print("DOMAIN_ADOPTION_AX_RECEIPT accepted=\(receipt)")
        }
        let feedbackDeadline = ContinuousClock.now.advanced(by: .seconds(3))
        while modules.fileTray.attachmentFeedback == nil, ContinuousClock.now < feedbackDeadline {
            panel.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(modules.fileTray.attachmentFeedback != nil,
            "The real file button action must run; the isolated fixture has no attachment target.")
        print("DOMAIN_ADOPTION_NATIVE_FILE_\(input.rawValue) manual=\(selection.manuallySelected) active=\(selection.activeModuleID ?? "none")")
        #expect(selection.manuallySelected, "Operating the automatic workspace must adopt it before another arrival.")

        let lyrics = try #require(modules.lyrics)
        try #require(lyrics.height == 0, "The fixture must begin before music presentation.")
        let recording = LyricDomain.RecordingIdentity(fingerprint: "adoption-fixture", platformIDs: [], isrc: nil,
            title: "后续音乐事件", artists: [], album: nil, durationMS: 100_000, versionTags: [])
        let media = LyricDomain.Selection(playerBundleID: PlayerID.appleMusic.bundleID,
            sessionID: UUID(), generation: 1, recording: recording)
        try #require(lyrics.installVerificationSnapshot(.init(player: .appleMusic, selection: media, anchor: nil, state: .playing)))
        try #require(lyrics.height > 0 && lyrics.hasRenderableTrack,
            "The fixture must actually traverse refresh and the production presentation-began event.")
        await settle(panel)
        print("DOMAIN_ADOPTION_AFTER_MUSIC active=\(selection.activeModuleID ?? "none")")
        #expect(selection.activeModuleID == BuiltinCatalog.files,
            "A real content action must protect its domain from the subsequent playback presentation event.")
        host.stop()
        await modules.finishStopping()
    }

    private func settle(_ panel: NSPanel) async {
        for _ in 0..<8 {
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.contentView?.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func click(_ point: NSPoint, in panel: NSPanel) throws {
        let now = ProcessInfo.processInfo.systemUptime
        let down = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
            timestamp: now, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let up = try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [],
            timestamp: now + 0.02, windowNumber: panel.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
        // AppKit's postEvent stops the current CFRunLoop. Give the native
        // event queue its own turn so it cannot stop Swift Testing's async main.
        try #require(Thread.isMainThread)
        var dispatched = false
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            MainActor.assumeIsolated {
                defer { CFRunLoopStop(CFRunLoopGetMain()) }
                // The queued release remains available during native tracking.
                NSApp.postEvent(up, atStart: true)
                NSApp.postEvent(down, atStart: true)
                while let event = NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseUp], until: Date(), inMode: .default, dequeue: true) {
                    NSApp.sendEvent(event)
                }
                dispatched = true
            }
        }
        CFRunLoopRunInMode(.defaultMode, 1, false)
        try #require(dispatched, "Native mouse dispatch must finish inside its own run-loop turn")
    }

    private func requireNode(_ identifier: String, in panel: NSPanel) async throws -> NSObject {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        var candidates: [NSObject] = []
        repeat {
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.contentView?.displayIfNeeded()
            candidates = nodes(in: panel)
            if let node = candidates.first(where: { self.identifier($0) == identifier }) { return node }
            try await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline
        let diagnostic = candidates.prefix(80).map { node in
            [self.identifier(node), value(node, "accessibilityRole") as? String,
             value(node, "accessibilityLabel") as? String].compactMap { $0 }.joined(separator: ":")
        }
        return try #require(candidates.first(where: { self.identifier($0) == identifier }),
            "Missing \(identifier); visible=\(panel.isVisible), frame=\(panel.frame), AX nodes=\(diagnostic)")
    }

    private func nodes(in panel: NSPanel) -> [NSObject] {
        var pending: [AnyObject] = [panel]
        if let content = panel.contentView {
            pending.append(content)
            // As in DomainButtonBoardTests, read-only semantic hit testing
            // materializes SwiftUI's visible lazy children without input. These
            // sample points are never used as click-coordinate fallbacks.
            for view in nativeViews(content) where view === content || view.accessibilityRole() == .group {
                let visible = view.visibleRect.intersection(view.bounds)
                for y in stride(from: visible.minY + 12, to: visible.maxY, by: 24) {
                    for x in stride(from: visible.minX + 12, to: visible.maxX, by: 24) {
                        let point = panel.convertPoint(toScreen: view.convert(CGPoint(x: x, y: y), to: nil))
                        if let hit = view.accessibilityHitTest(point) { pending.append(hit as AnyObject) }
                    }
                }
            }
        }
        var seen = Set<ObjectIdentifier>()
        var result: [NSObject] = []
        while let object = pending.popLast(), seen.count < 800 {
            guard !(object is NSApplication), seen.insert(ObjectIdentifier(object)).inserted,
                  let node = object as? NSObject else { continue }
            if let owner = node as? NSWindow, owner !== panel { continue }
            if let owner = value(node, "accessibilityWindow"), owner !== panel { continue }
            result.append(node)
            if let view = node as? NSView { pending.append(contentsOf: view.subviews) }
            if let parent = value(node, "accessibilityParent") { pending.append(parent) }
            for (name, attribute) in [("accessibilityChildren", "AXChildren"), ("accessibilityContents", "AXContents"),
                                     ("accessibilityVisibleChildren", "AXVisibleChildren"),
                                     ("accessibilityChildrenInNavigationOrder", "AXChildrenInNavigationOrder")] {
                let children = value(node, name) as? [Any] ?? legacyValue(node, attribute) as? [Any] ?? []
                pending.append(contentsOf: children.prefix(100).map { $0 as AnyObject })
            }
        }
        return result
    }

    private func nativeViews(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { nativeViews($0) }
    }

    private func identifier(_ node: NSObject) -> String? {
        (node as? any NSAccessibilityProtocol)?.accessibilityIdentifier()
            ?? value(node, "accessibilityIdentifier") as? String
            ?? legacyValue(node, "AXIdentifier") as? String
    }

    private func value(_ node: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        return node.responds(to: selector) ? node.perform(selector)?.takeUnretainedValue() : nil
    }

    private func legacyValue(_ node: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        return node.responds(to: selector) ? node.perform(selector, with: name)?.takeUnretainedValue() : nil
    }

    private func accessibilityFrame(_ node: NSObject) -> NSRect {
        if let native = node as? any NSAccessibilityProtocol { return native.accessibilityFrame() }
        let selector = NSSelectorFromString("accessibilityFrame")
        guard node.responds(to: selector) else { return .zero }
        typealias Frame = @convention(c) (AnyObject, Selector) -> CGRect
        return unsafeBitCast(node.method(for: selector), to: Frame.self)(node, selector)
    }

    private func performPress(_ node: NSObject) -> Bool {
        if let native = node as? any NSAccessibilityProtocol { return native.accessibilityPerformPress() }
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard node.responds(to: selector) else { return false }
        typealias Press = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(node.method(for: selector), to: Press.self)(node, selector)
    }
}

/// Match the production SurfaceHostingView's panel policy without replacing
/// any content control or opting an otherwise unclickable control into input.
private final class AdoptionHostingView<Content: View>: NSHostingView<Content> {
    override var needsPanelToBecomeKey: Bool { false }
}
#endif
