import AppKit
import SwiftUI
import Testing
import NearpaneCore
@testable import NearpaneHost
@testable import NearpaneUI

@MainActor struct NativeWorkbenchServicesTests {
    #if DEBUG && canImport(SaytileKit) && canImport(RiftletCore)
    @Test func screenshotReentryRequiresBothControlsForTheOriginalRecordInOneSnapshot() async throws {
        let id = UUID().uuidString
        let bookmark = try #require(SettingsModuleLifecycleAcceptance.ScreenshotBookmark(
            tile: "archive-capture-" + id, title: "截图 1"))
        let copy = ["identifier": "screenshot-library-copy"]
        let title = ["identifier": "screenshot-detail-title-" + id, "role": "AXHeading", "label": "截图 1"]
        var other = title
        other["identifier"] = "screenshot-detail-title-" + UUID().uuidString
        var stale = title
        stale["label"] = "截图 2"
        let snapshots = [[], [title], [copy], [copy, other], [copy, stale], [copy, title]]
        var index = 0
        let restored = await SettingsModuleLifecycleAcceptance.waitUntil {
            defer { index += 1 }
            return bookmark.matches(snapshots[min(index, snapshots.count - 1)])
        }
        #expect(restored && index == snapshots.count)
    }

    private func modulePanel(_ host: HostSession, modules: EmbeddedModules, compact: Bool, navigation nav: SettingsNavigation) -> NSPanel {
        // Single-column rows are shorter than the old cards. Keep the compact
        // fixture shorter than the list so that revealing a hidden row is still exercised.
        let size = compact ? CGSize(width: 740, height: 348) : CGSize(width: 920, height: 660)
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000) : CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        nav.showModules()
        let settings = SettingsView(host: host, inventory: SettingsScreenInventory(),
            previewExposure: SettingsPreviewExposure(), navigation: nav, domains: modules, placementChanged: {})
        let view = NSHostingView(rootView: settings.frame(width: size.width, height: size.height)
            .environment(\.accessibilityEnabled, true))
        view.sizingOptions = []
        panel.contentView = view
        panel.orderFront(nil)
        view.layoutSubtreeIfNeeded()
        return panel
    }

    @Test(arguments: [true, false])
    func missingBundledResourcesOfferTheCompleteAppInsteadOfAStandaloneInstall(compact: Bool) async throws {
        _ = NSApplication.shared
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let installation = OfficialModuleStore(root: base.appendingPathComponent("Modules"),
            catalog: nil, hostBuild: PublicReleasePreset.build)
        let modules = EmbeddedModules(support: base.appendingPathComponent("Nearpane"),
                                      testSession: base, installation: installation)
        let id = BuiltinCatalog.screenshots
        var config = HostConfiguration()
        config.modules = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.clock, BuiltinCatalog.voice, id]
            .map { .init(id: $0, enabled: $0 != id) }
        let host = modules.makeHost(store: MemoryConfigurationStore(config))
        await host.start()
        defer { if host.isRunning { host.stop() } }
        let navigation = SettingsNavigation()
        let panel = modulePanel(host, modules: modules, compact: compact, navigation: navigation)
        defer { panel.orderOut(nil); panel.close() }
        let key = "module-recover-app-" + id
        try await SettingsModuleLifecycleAcceptance.revealControl(key, in: panel)
        let frame = try #require(UnifiedWorkbenchAcceptance.nativeControlFrame(key, in: panel, roles: ["AXLink", "AXButton"]))
        #expect(panel.frame.contains(frame))
        let toggles = UnifiedWorkbenchAcceptance.nativeControlObservations("module-enabled-" + id,
            named: [], roles: ["AXSwitch", "AXCheckBox"], in: panel)
        try #require(toggles.count == 1)
        #expect(toggles[0]["enabled"] as? Bool == false)
        #expect(!UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("module-actions-" + id, in: panel))
        #expect(!UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("module-download-" + id, in: panel))
        #expect(!UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("module-uninstall-" + id, in: panel))
        #expect(!installation.isInstalled(id))
        host.stop()
        await modules.finishStopping(restoreWindows: false)
    }

    @Test(arguments: [true, false], [false, true])
    func disabledHistoryOpensReadOnlyInTheOriginalLibraryPage(compact: Bool, both: Bool) async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("Nearpane")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let modules = EmbeddedModules(support: root, testSession: base)
        var config = HostConfiguration()
        let id = BuiltinCatalog.memo
        let disabled: Set<String> = both ? [id, BuiltinCatalog.tasks] : [id]
        config.modules = [BuiltinCatalog.tasks, BuiltinCatalog.screenshots, BuiltinCatalog.clock, BuiltinCatalog.voice, id]
            .map { .init(id: $0, enabled: !disabled.contains($0)) }
        let host = modules.makeHost(store: MemoryConfigurationStore(config))
        await host.start()
        defer { if host.isRunning { host.stop() } }
        let notebook = modules.notebook
        try #require(notebook.activate())
        let record = try #require(notebook.appendTextBlock())
        try #require(notebook.updateRecord(record, body: "Retained memo"))
        let task = "Retained task"
        try #require(notebook.appendTaskBlock(body: task) != nil)
        try #require(await modules.finishNotebookSaving())
        let retained = await RetainedModuleHistory.available(in: modules, disabled: disabled)
        try #require(retained == disabled)
        func writingFiles() throws -> [String: Data] {
            var files = [String: Data]()
            for name in try fm.contentsOfDirectory(atPath: root.path) where name.hasPrefix("sidebar-notebook.") {
                files[name] = try Data(contentsOf: root.appendingPathComponent(name))
            }
            return files
        }
        let board = modules.workbenchPasteboard
        try #require(board.name != NSPasteboard.Name.general)
        defer { board.releaseGlobally() }
        let before = try writingFiles()
        try #require(!before.isEmpty)
        let navigation = SettingsNavigation()
        let panel = modulePanel(host, modules: modules, compact: compact, navigation: navigation)
        defer { panel.orderOut(nil); panel.close() }
        let view = try #require(panel.contentView)
        let size = view.bounds.size
        let key = "module-history-" + id
        let liveTarget = both ? BuiltinCatalog.screenshots : BuiltinCatalog.tasks
        for target in [key, "module-open-" + liveTarget, "module-enabled-" + id, key] {
            try await SettingsModuleLifecycleAcceptance.revealControl(target, in: panel)
            let frame = try #require(UnifiedWorkbenchAcceptance.nativeControlFrame(target, in: panel))
            #expect(panel.frame.contains(frame))
        }
        if compact && !both {
            // Exercise a second layout pass after the first frame lookup. It
            // must not leave a formerly visible target outside the viewport.
            var queue: [NSView] = [view]
            var areas = [NSScrollView]()
            while let child = queue.popLast() {
                queue.append(contentsOf: child.subviews)
                if let area = child as? NSScrollView, area.bounds.width > size.width / 2,
                   !area.isHiddenOrHasHiddenAncestor, area.alphaValue > 0 { areas.append(area) }
            }
            try #require(areas.count == 1)
            let scroll = try #require(areas.first)
            let document = try #require(scroll.documentView)
            let displaced = Task { @MainActor in
                scroll.contentView.scroll(to: .zero)
                scroll.reflectScrolledClipView(scroll.contentView)
                view.layoutSubtreeIfNeeded()
                guard let frame = UnifiedWorkbenchAcceptance.nativeControlFrame(key, in: panel) else { return true }
                return !scroll.documentVisibleRect.contains(document.convert(panel.convertFromScreen(frame), from: nil))
            }
            try await SettingsModuleLifecycleAcceptance.revealControl(key, in: panel)
            try #require(await displaced.value)
            let restored = try #require(UnifiedWorkbenchAcceptance.nativeControlFrame(key, in: panel))
            try #require(scroll.documentVisibleRect.contains(document.convert(panel.convertFromScreen(restored), from: nil)))
        }
        for (owner, expected, excluded) in [(id, "Retained memo", task), (BuiltinCatalog.tasks, task, "Retained memo")] where disabled.contains(owner) {
            let button = "module-history-" + owner
            if owner != id { try await SettingsModuleLifecycleAcceptance.revealControl(button, in: panel) }
            try #require(try await UnifiedWorkbenchAcceptance.press(button, in: panel, diagnostics: base))
            let page = owner == id ? "memoArchive" : "tasksArchive"
            try #require(await SettingsModuleLifecycleAcceptance.waitUntil {
                navigation.selectedSectionIdentifier == "library" && navigation.selectedPageIdentifier == page &&
                    UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("retained-history-" + owner, in: panel)
            })
            #expect(panel.attachedSheet == nil)
            let readable = await SettingsModuleLifecycleAcceptance.waitUntil {
                guard let root = panel.contentView else { return false }
                var stack = [root]
                while let view = stack.popLast() {
                    stack.append(contentsOf: view.subviews)
                    if let body = view as? NSTextView, body.accessibilityIdentifier() == "history-readonly-body" {
                        return !body.isEditable && body.isSelectable && !body.visibleRect.isEmpty &&
                            body.string.contains(expected) && !body.string.contains(excluded)
                    }
                }
                return false
            }
            try #require(readable)
            board.clearContents()
            try #require(try await UnifiedWorkbenchAcceptance.press("history-copy", in: panel, diagnostics: base))
            let copied = await SettingsModuleLifecycleAcceptance.waitUntil {
                guard let text = board.string(forType: .string) else { return false }
                return text.contains(expected) && !text.contains(excluded)
            }
            try #require(copied)
            try #require(try await UnifiedWorkbenchAcceptance.press("main-nav-modules", in: panel, diagnostics: base))
            try #require(await SettingsModuleLifecycleAcceptance.waitUntil {
                navigation.selectedPageIdentifier == "modules" && panel.attachedSheet == nil
            })
            #expect(host.registry.states[owner] == .disabled)
            #expect(try writingFiles() == before)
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
