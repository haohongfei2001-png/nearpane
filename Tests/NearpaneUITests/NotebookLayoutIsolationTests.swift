import AppKit
import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor
@Suite(.serialized)
struct NotebookLayoutIsolationTests {
    @Test(arguments: [true, false])
    func disabledNotebookIsNotMigratedByPanelLayout(publicRelease: Bool) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("nearpane-notebook-layout-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let legacy: [String: Any] = ["memo": "Keep this disabled module's data unchanged.",
                                     "calculation": "1+2", "tasks": [], "words": []]
        let bytes = try JSONSerialization.data(withJSONObject: legacy, options: .sortedKeys)
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let backup = root.appendingPathComponent("sidebar-notebook.v1-backup.json")
        try bytes.write(to: primary)
        var config = HostConfiguration()
        // Notebook is an embedded, available module in both release modes.
        // Explicitly disable it: an enabled public notebook legitimately opens
        // and migrates its data when its writing surface is instantiated.
        config.modules = [.init(id: BuiltinCatalog.memo, enabled: false)]
        let host = HostSession(store: MemoryConfigurationStore(config), provider: UnavailableDesktopProvider(),
                               includeSampleModules: false, publicRelease: publicRelease,
                               moduleMayStart: { _ in true })
        let modules = EmbeddedModules(support: root, testSession: root)
        await host.start()
        #expect(host.registry.preferences.first { $0.id == BuiltinCatalog.memo }?.enabled == false)
        let panel = EdgeWindowController(host: host, modules: modules)
        let screen = ScreenGeometry(id: "notebook-isolation", frame: .init(width: 1440, height: 900),
                                    visibleFrame: .init(y: 30, width: 1440, height: 870))
        for edge in [SurfaceEdge.left, .top] {
            await host.setPlacement(edge: edge, displayID: screen.id)
            panel.place(on: screen, primary: screen.id, content: .toolsOnly)
        }
        #expect(panel.window?.isVisible == false)
        #expect(try Data(contentsOf: primary) == bytes)
        #expect(!FileManager.default.fileExists(atPath: backup.path))
        panel.close()
        host.stop()
        await modules.finishStopping()

        // Positive control: the same fixture really migrates when the notebook
        // is explicitly opened, so the preceding assertion detects eager reads.
        let opened = SidebarNotebook(directory: root)
        #expect(opened.activeRecord?.body == legacy["memo"] as? String)
        #expect(try Data(contentsOf: backup) == bytes)
        #expect(try Data(contentsOf: primary) != bytes)
    }
}
