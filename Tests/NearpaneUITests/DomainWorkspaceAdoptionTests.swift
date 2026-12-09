#if DEBUG && canImport(NearpaneTray) && canImport(NearpaneLyricsModule)
import AppKit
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
        let panel = NSPanel(contentRect: NSRect(x: 10_000, y: 10_000, width: 240, height: 420),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let view = NSHostingView(rootView: EdgeSurfaceView(host: host, modules: modules)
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
        let button = try #require(find("file-board-item-" + id.uuidString, in: panel))
        let frame = accessibilityFrame(button)
        try #require(frame.width > 0 && frame.height > 0)
        try click(panel.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: panel)
        await settle(panel)
        try #require(modules.fileTray.attachmentFeedback != nil,
            "The real file button action must run; the isolated fixture has no attachment target.")
        print("DOMAIN_ADOPTION_NATIVE_FILE_CLICK manual=\(selection.manuallySelected) active=\(selection.activeModuleID ?? "none")")
        #expect(selection.manuallySelected, "Operating the automatic workspace must adopt it before another arrival.")

        let lyrics = try #require(modules.lyrics)
        let recording = LyricDomain.RecordingIdentity(fingerprint: "adoption-fixture", platformIDs: [], isrc: nil,
            title: "后续音乐事件", artists: [], album: nil, durationMS: 100_000, versionTags: [])
        let media = LyricDomain.Selection(playerBundleID: PlayerID.appleMusic.bundleID,
            sessionID: UUID(), generation: 1, recording: recording)
        #expect(lyrics.installVerificationSnapshot(.init(player: .appleMusic, selection: media, anchor: nil, state: .playing)))
        await settle(panel)
        print("DOMAIN_ADOPTION_AFTER_MUSIC active=\(selection.activeModuleID ?? "none")")
        #expect(selection.activeModuleID == BuiltinCatalog.files,
            "A real content click must protect its domain from the subsequent playback presentation event.")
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
        // Queue the release first so native button tracking can consume it while
        // processing the press. Both events traverse NSApplication dispatch.
        NSApp.postEvent(up, atStart: true)
        NSApp.postEvent(down, atStart: true)
        while let event = NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseUp], until: Date(), inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
    }

    private func find(_ identifier: String, in panel: NSPanel) -> NSObject? {
        var pending: [AnyObject] = [panel]
        if let content = panel.contentView { pending.append(content) }
        var seen = Set<ObjectIdentifier>()
        while let object = pending.popLast(), seen.count < 800 {
            guard !(object is NSApplication), seen.insert(ObjectIdentifier(object)).inserted,
                  let node = object as? NSObject else { continue }
            if let owner = node as? NSWindow, owner !== panel { continue }
            let id = (node as? any NSAccessibilityProtocol)?.accessibilityIdentifier()
                ?? value(node, "accessibilityIdentifier") as? String
            if id == identifier { return node }
            if let view = node as? NSView { pending.append(contentsOf: view.subviews) }
            for name in ["accessibilityChildren", "accessibilityContents", "accessibilityVisibleChildren"] {
                pending.append(contentsOf: (value(node, name) as? [AnyObject] ?? []).prefix(100))
            }
        }
        return nil
    }

    private func value(_ node: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        return node.responds(to: selector) ? node.perform(selector)?.takeUnretainedValue() : nil
    }

    private func accessibilityFrame(_ node: NSObject) -> NSRect {
        if let native = node as? any NSAccessibilityProtocol { return native.accessibilityFrame() }
        let selector = NSSelectorFromString("accessibilityFrame")
        guard node.responds(to: selector) else { return .zero }
        typealias Frame = @convention(c) (AnyObject, Selector) -> CGRect
        return unsafeBitCast(node.method(for: selector), to: Frame.self)(node, selector)
    }
}
#endif
