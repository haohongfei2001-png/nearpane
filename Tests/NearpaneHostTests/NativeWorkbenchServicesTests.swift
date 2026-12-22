import AppKit
import SwiftUI
import Testing
import NearpaneCore
@testable import NearpaneHost
@testable import NearpaneUI

@MainActor struct NativeWorkbenchServicesTests {
    @Test func retainedDataAndAbout() async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("Nearpane")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root.deletingLastPathComponent()) }
        let modules = EmbeddedModules(support: root, testSession: root.deletingLastPathComponent(), candidate: true)
        let host = HostSession(store: MemoryConfigurationStore(HostConfiguration()),
            provider: UnavailableDesktopProvider(), includeSampleModules: false,
            coreFactories: modules.factories, publicRelease: true)
        await host.start()
        let size = CGSize(width: 940, height: 660)
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let storage = NearpaneDataPanel()
        storage.configure(root: root, prepare: { true })
        defer { storage.hide() }
        let nav = SettingsNavigation()
        let env = ProcessInfo.processInfo.environment
        let bundle = env["NEARPANE_DEVELOPMENT_APP"].flatMap { Bundle(path: $0) } ?? Bundle.main
        let services = Form { Section { BundledDomainVersions(bundle: bundle) } }
            .formStyle(.grouped).controlSize(.small)
        let settings = SettingsView(host: host, inventory: SettingsScreenInventory(),
            previewExposure: SettingsPreviewExposure(), navigation: nav, domains: modules,
            applicationServices: AnyView(services), dataStorage: AnyView(storage.content(in: panel)),
            placementChanged: {})
        nav.select(.settings)
        let view = NSHostingView(rootView: settings.frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .light).transaction { $0.disablesAnimations = true })
        view.appearance = NSAppearance(named: .aqua)
        panel.contentView = view
        for (page, key) in [(SettingsPage.data, "storage"), (.app, "about")] {
            nav.page = page
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(400))
            view.layoutSubtreeIfNeeded()
            #expect(!panel.isVisible && !panel.isKeyWindow && nav.page == page)
            if let path = env["NEARPANE_VISUAL_V2_SAMPLE_DIR"] {
                let directory = URL(fileURLWithPath: path)
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: image)
                let bytes = try #require(image.representation(using: .png, properties: [:]))
                try bytes.write(to: directory.appendingPathComponent("work-\(key).png"))
            }
        }
        nav.exitSettings(availablePages: settings.availablePages)
        #expect(nav.page == .memoArchive)
        host.stop()
        await modules.finishStopping(restoreWindows: false)
    }
}
