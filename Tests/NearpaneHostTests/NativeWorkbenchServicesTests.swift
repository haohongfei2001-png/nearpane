import AppKit
import SwiftUI
import Testing
import NearpaneCore
@testable import NearpaneHost
@testable import NearpaneUI

@MainActor struct NativeWorkbenchServicesTests {
    #if DEBUG && canImport(SaytileKit) && canImport(RiftletCore)
    @Test(arguments: [true, false])
    func disabledHistoryIsReachableBeyondTheVisibleModuleRows(compact: Bool) async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("Nearpane")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let modules = EmbeddedModules(support: root, testSession: base)
        var config = HostConfiguration()
        let id = BuiltinCatalog.memo
        config.modules = [BuiltinCatalog.tasks, BuiltinCatalog.screenshots, BuiltinCatalog.clock, BuiltinCatalog.voice, id]
            .map { .init(id: $0, enabled: $0 != id) }
        let host = modules.makeHost(store: MemoryConfigurationStore(config))
        await host.start()
        defer { if host.isRunning { host.stop() } }
        let notebook = modules.notebook
        try #require(notebook.activate())
        let record = try #require(notebook.appendTextBlock())
        try #require(notebook.updateRecord(record, body: "Retained memo"))
        try #require(await modules.finishNotebookSaving())
        let retained = await RetainedModuleHistory.available(in: modules, disabled: [id])
        try #require(retained.contains(id))
        let size = compact ? CGSize(width: 740, height: 520) : CGSize(width: 920, height: 660)
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000) : CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        defer { panel.orderOut(nil); panel.close() }
        let nav = SettingsNavigation()
        nav.showModules()
        let settings = SettingsView(host: host, inventory: SettingsScreenInventory(),
            previewExposure: SettingsPreviewExposure(), navigation: nav, domains: modules, placementChanged: {})
        let view = NSHostingView(rootView: settings.frame(width: size.width, height: size.height)
            .environment(\.accessibilityEnabled, true))
        view.sizingOptions = []
        panel.contentView = view
        panel.orderFront(nil)
        view.layoutSubtreeIfNeeded()
        let key = "module-history-" + id
        for target in [key, "module-open-" + BuiltinCatalog.tasks, "module-enabled-" + id, key] {
            try await SettingsModuleLifecycleAcceptance.revealControl(target, in: panel)
            let frame = try #require(UnifiedWorkbenchAcceptance.nativeControlFrame(target, in: panel))
            #expect(panel.frame.contains(frame))
        }
        #expect(host.registry.states[id] == .disabled)
        #expect(notebook.continuousText.contains("Retained memo"))
        host.stop()
        await modules.finishStopping(restoreWindows: false)
    }
    #endif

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
