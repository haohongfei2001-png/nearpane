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

    @Test(arguments: [false, true])
    func unavailableMusicOpensModuleManagementWithoutSelectingABlankWorkspace(missingInstallation: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("music-recovery-button-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let installation = missingInstallation ? OfficialModuleStore(root: root.appendingPathComponent("Modules"),
            catalog: nil, hostBuild: PublicReleasePreset.build) : nil
        let modules = EmbeddedModules(support: root, testSession: root, installation: installation)
        let runtime = RecoveryMusicModule()
        runtime.failOnStart = !missingInstallation
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false,
            coreFactories: [BuiltinCatalog.lyrics: { runtime }])
        try await host.registry.setEnabled(BuiltinCatalog.lyrics, true)
        defer { host.registry.stopAll() }
        #expect(host.registry.states[BuiltinCatalog.lyrics] == (missingInstallation ? .resident : .degraded))
        if let installation { #expect(installation.state(BuiltinCatalog.lyrics) == .notInstalled) }
        var destinations: [String] = []
        modules.openManagementPage = { id, page in destinations.append(id + ":" + (page ?? "")) }
        let selection = modules.domainSelection
        let panel = makePanel(selection: selection, host: host,
            preferences: [.init(id: BuiltinCatalog.lyrics, enabled: true)], modules: modules)
        defer { panel.orderOut(nil); panel.close() }
        let button = try await requireNode("nearpane-domain-" + BuiltinCatalog.lyrics, in: panel)
        #expect(Self.press(button))
        #expect(selection.activeModuleID == nil && !selection.overflowExpanded)
        #expect(destinations == [BuiltinCatalog.lyrics + ":modules"])
        await modules.finishStopping()
    }

    @Test func idleSuspendedAndPermissionRequiredMusicStayUsableAndRuntimeFailureOnlyClosesItsBoard() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("music-runtime-board-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let runtime = RecoveryMusicModule()
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false,
            coreFactories: [BuiltinCatalog.lyrics: { runtime }])
        try await host.registry.setEnabled(BuiltinCatalog.lyrics, true)
        defer { host.registry.stopAll() }
        var managementRequests: [String] = []
        modules.openManagementPage = { id, page in managementRequests.append(id + ":" + (page ?? "")) }
        let selection = modules.domainSelection
        let panel = makePanel(selection: selection, host: host,
            preferences: [.init(id: BuiltinCatalog.lyrics, enabled: true)], modules: modules)
        defer { panel.orderOut(nil); panel.close() }
        for state in [ModuleState.resident, .suspended, .permissionRequired] {
            if state == .suspended { host.registry.suspend(BuiltinCatalog.lyrics) }
            if state == .permissionRequired {
                host.registry.resume(BuiltinCatalog.lyrics)
                host.registry.permissionRequired(BuiltinCatalog.lyrics)
            }
            #expect(host.registry.states[BuiltinCatalog.lyrics] == state)
            #expect(!ModulePresentation.needsRecovery(BuiltinCatalog.lyrics, registry: host.registry, installation: nil))
            let button = try await requireNode("nearpane-domain-" + BuiltinCatalog.lyrics, in: panel)
            #expect(Self.press(button))
            #expect(selection.activeModuleID == BuiltinCatalog.lyrics)
            selection.closeDomain()
        }
        try await host.registry.setEnabled(BuiltinCatalog.lyrics, false)
        try await host.registry.setEnabled(BuiltinCatalog.lyrics, true)
        selection.selectManually(BuiltinCatalog.lyrics, favoriteIDs: [BuiltinCatalog.lyrics])
        let workspace = NSHostingView(rootView: EdgeSurfaceView(host: host, modules: modules)
            .frame(width: 228, height: 360).environment(\.accessibilityEnabled, true)
            .transaction { $0.disablesAnimations = true })
        workspace.sizingOptions = []
        workspace.frame = CGRect(x: 0, y: 0, width: 228, height: 360)
        panel.contentView = workspace
        panel.setContentSize(NSSize(width: 228, height: 360))
        // SwiftUI can flatten the outer workspace into its native scroll
        // area. Assert the actual music viewport AND the reachable idle UI,
        // not a duplicate accessibility marker or the domain selector alone.
        let viewport = try await requireNode("nearpane-lyrics-card", in: panel)
        #expect(Self.value(viewport, "accessibilityRole") as? String == "AXScrollArea")
        _ = try await requireNode("nearpane-lyrics-idle-status", in: panel)
        let choose = try await requireNode("nearpane-lyrics-choose-player", in: panel)
        #expect(Self.press(choose))
        #expect(managementRequests == [BuiltinCatalog.lyrics + ":source"])
        runtime.failOnResume = true
        host.registry.suspend(BuiltinCatalog.lyrics)
        host.registry.resume(BuiltinCatalog.lyrics)
        #expect(host.registry.states[BuiltinCatalog.lyrics] == .degraded)
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while selection.activeModuleID != nil, ContinuousClock.now < deadline {
            panel.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(selection.activeModuleID == nil)
        #expect(managementRequests == [BuiltinCatalog.lyrics + ":source"])
        let disappearanceDeadline = ContinuousClock.now.advanced(by: .seconds(2))
        while Self.nodes(in: panel).contains(where: { Self.identifier($0) == "nearpane-lyrics-choose-player" }),
              ContinuousClock.now < disappearanceDeadline {
            panel.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!Self.nodes(in: panel).contains { Self.identifier($0) == "nearpane-lyrics-choose-player" })
        await modules.finishStopping()
    }

    private func makePanel(selection: DualSurfaceSelection, host: HostSession? = nil,
        preferences: [ModulePreference]? = nil, modules: EmbeddedModules? = nil) -> NSPanel {
        _ = NSApplication.shared
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000) :
            CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: CGSize(width: 228, height: 140)),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let resolvedHost = host ?? HostSession(store: MemoryConfigurationStore(), includeSampleModules: false)
        let hosting = NSHostingView(rootView: BoardHarness(host: resolvedHost, selection: selection,
            preferences: preferences ?? self.preferences, modules: modules)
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
    var modules: EmbeddedModules? = nil

    var body: some View {
        if selection.overflowExpanded {
            DomainButtonOverflowBoard(host: host, selection: selection, preferences: preferences,
                edge: .right, thickness: 228, settings: .init(), modules: modules, captureSessionActive: false)
        } else {
            DomainButtonBoard(host: host, selection: selection, preferences: preferences,
                edge: .right, thickness: 228, settings: .init(), modules: modules, captureSessionActive: false)
        }
    }
}

@MainActor private final class RecoveryMusicModule: HostModule {
    var failOnStart = false
    var failOnResume = false
    func start() throws { if failOnStart { throw CocoaError(.fileReadCorruptFile) } }
    func stop() {}
    func suspend() {}
    func resume() throws { if failOnResume { throw CocoaError(.fileReadCorruptFile) } }
    func perform(_ action: ModuleAction) throws {}
    func snapshot() throws -> ModuleProjection { .init(message: "") }
}
