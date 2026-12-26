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

    @Test func glassFollowsItsWindowUnlessExplicitlySelectedAndNeverMovesTheSidebar() async throws {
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
        func resolve(_ screens: [ScreenGeometry], window: String, chosen: String = "") -> GlassEditDisplay {
            GlassEditDisplay(screens: screens, windowID: window,
                             preferredID: host.configuration.preferredDisplayID, chosenID: chosen)
        }
        let auto = resolve([a, b], window: b.id)
        #expect(auto.target == b && auto.sidebar == a)
        #expect(auto.name(a) != auto.name(b))
        #expect(resolve([a, b], window: a.id).target == a)
        let selected = try #require(resolve([a, b], window: b.id, chosen: a.id).target)
        #expect(selected == a)
        #expect(resolve([b], window: b.id, chosen: a.id).target == nil)
        #expect(resolve([b, a], window: b.id, chosen: a.id).target == a)
        #expect(resolve([b], window: b.id).target == b)
        #expect(resolve([], window: b.id).target == nil)
        var draft = PanelGlassSettings()
        draft.overallTransparency = 48
        host.previewGlass(draft, on: selected.id)
        #expect(host.panelPresentationSettings(on: b.id).glass.overallTransparency == 73)
        #expect(host.panelPresentationSettings(on: a.id).glass.overallTransparency == 48)
        host.previewGlass(nil, on: selected.id)
        let saved = await host.updateDisplaySettings(id: selected.id) { $0.glass.overallTransparency = 51 }
        #expect(saved)
        #expect(store.value.preferredDisplayID == a.id)
        #expect(store.value.displays[a.id]?.glass.overallTransparency == 51)
        #expect(store.value.displays[b.id]?.glass.overallTransparency == 73)
        #expect(resolve([a, b], window: b.id).target == b)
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
