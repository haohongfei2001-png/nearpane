import AppKit
import Foundation
import NearpaneCore
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor struct PaneAppearanceTests {
    private struct SchemeProbe: NSViewRepresentable {
        let read: (ColorScheme) -> Void
        func makeNSView(context: Context) -> NSView { NSView() }
        func updateNSView(_ view: NSView, context: Context) { read(context.environment.colorScheme) }
    }

    @Test func legacyDisplaysKeepTheirValuesUntilTheFirstGlobalChange() async throws {
        let a = ScreenGeometry(id: "left", frame: .init(width: 1440, height: 900),
                               visibleFrame: .init(width: 1440, height: 900))
        let b = ScreenGeometry(id: "right", frame: .init(x: 1440, width: 1280, height: 800),
                               visibleFrame: .init(x: 1440, width: 1280, height: 800))
        var config = HostConfiguration()
        config.preferredDisplayID = a.id
        config.displays[a.id] = .init()
        config.displays[b.id] = .init()
        config.displays[a.id]?.glass.overallTransparency = 11
        config.displays[b.id]?.glass.overallTransparency = 73
        let store = MemoryConfigurationStore(config)
        let host = HostSession(store: store, includeSampleModules: false)
        await host.start()
        defer { host.stop() }
        #expect(host.savedGlass(on: a.id).overallTransparency == 11)
        #expect(host.savedGlass(on: b.id).overallTransparency == 73)
        #expect(host.savedGlass(on: "new").overallTransparency == 11)
        var draft = PanelGlassSettings()
        draft.overallTransparency = 48
        host.previewGlass(draft)
        for id in [a.id, b.id, "new"] {
            #expect(host.panelPresentationSettings(on: id).glass == draft)
        }
        #expect(store.value.paneAppearance.glass == nil)
        host.previewGlass(nil)
        #expect(host.panelPresentationSettings(on: a.id).glass.overallTransparency == 11)
        #expect(host.panelPresentationSettings(on: b.id).glass.overallTransparency == 73)
        await host.updatePaneAppearance { $0.glass = draft }
        let saved = try JSONEncoder().encode(store.value)
        let restored = try JSONDecoder().decode(HostConfiguration.self, from: saved).validated()
        #expect(restored.preferredDisplayID == a.id)
        #expect(restored.displays[a.id]?.glass.overallTransparency == 11)
        #expect(restored.displays[b.id]?.glass.overallTransparency == 73)
        let next = HostSession(store: MemoryConfigurationStore(restored), includeSampleModules: false)
        await next.start()
        defer { next.stop() }
        for id in [a.id, b.id, "new"] {
            #expect(next.panelPresentationSettings(on: id).glass == draft)
        }
        await next.updatePaneAppearance { $0.glass = PanelGlassSettings() }
        #expect(next.savedGlass(on: a.id) == PanelGlassSettings())
        #expect(next.savedGlass(on: b.id) == PanelGlassSettings())
        var invalid = restored
        invalid.paneAppearance.glass?.overallTransparency = 101
        #expect(throws: ConfigurationError.invalid) { try invalid.validated() }
    }

    @Test func followSystemRestoresTheInheritedSchemeOnTheSamePanel() throws {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 110, height: 80),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        var observed: ColorScheme?
        let probe = SchemeProbe { observed = $0 }
        var appearance = PaneAppearance()
        let view = NSHostingView(rootView: probe.paneAppearance(appearance))
        view.sizingOptions = []
        panel.contentView = view
        view.layoutSubtreeIfNeeded()
        let inherited = try #require(observed)
        let initial = panel.appearance
        let opposite: ColorScheme = inherited == .dark ? .light : .dark
        appearance.mode = opposite == .dark ? .dark : .light
        view.rootView = probe.paneAppearance(appearance)
        view.layoutSubtreeIfNeeded()
        #expect(observed == opposite)
        #expect(panel.appearance === initial)
        appearance.mode = .system
        view.rootView = probe.paneAppearance(appearance)
        view.layoutSubtreeIfNeeded()
        #expect(observed == inherited)
    }

    @Test func oldProfilesFollowTheSystemAndLocalChangesSurviveRoundTrip() async throws {
        var config = HostConfiguration()
        config.showsDotShortcut = true
        config.displays["monitor"] = .init()
        config.displays["monitor"]?.glass.overallTransparency = 47
        let bytes = try JSONEncoder().encode(config)
        var json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        json.removeValue(forKey: "paneAppearance")
        let legacy = try JSONDecoder().decode(HostConfiguration.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(legacy.paneAppearance.scheme == nil)
        let store = MemoryConfigurationStore(legacy)
        let host = HostSession(store: store, includeSampleModules: false)
        await host.start()
        defer { host.stop() }
        await host.updatePaneAppearance { $0.mode = .dark }
        await host.updatePaneAppearance { $0.opaque = true }
        await host.updatePaneAppearance { $0.highContrast = true }
        let disk = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(store.value))
        #expect(disk.paneAppearance.scheme == .dark)
        #expect(disk.paneAppearance.opaque && disk.paneAppearance.highContrast)
        #expect(disk.showsDotShortcut && disk.displays["monitor"]?.glass.overallTransparency == 47)
        await host.updatePaneAppearance { $0.mode = .light }
        #expect(store.value.paneAppearance.scheme == .light)
        await host.updatePaneAppearance { $0 = .init() }
        #expect(store.value.paneAppearance == .init())
    }
}
