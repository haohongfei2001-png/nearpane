#if DEBUG && canImport(NearpaneLyricsModule)
import AppKit
import SwiftUI
import Testing
@testable import NearpaneHost
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct IsolatedWindowReadback {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V2_SAMPLE_DIR"] != nil))
    func replayAgedViewportInAnIsolatedWindow() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let modules = EmbeddedModules(support: directory.appendingPathComponent("Nearpane"), testSession: directory)
        let lyrics = try #require(modules.lyrics)
        try lyrics.start()
        lyrics.setHostHidden(false)
        defer { lyrics.stop() }
        try #require(modules.installLyricsVerificationState("playing"))
        let panel = NSPanel(contentRect: NSRect(x: 50, y: 60, width: 224, height: 160),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.ignoresMouseEvents = true
        let view = NSHostingView(rootView: HostLyricsCard(lyrics: lyrics)
            .frame(width: 224, height: 160).environment(\.accessibilityEnabled, true))
        view.sizingOptions = []
        view.frame = NSRect(x: 0, y: 0, width: 224, height: 160)
        panel.contentView = view
        panel.orderFront(nil)
        defer { panel.orderOut(nil); panel.close() }
        try await Task.sleep(for: .milliseconds(150))
        view.layoutSubtreeIfNeeded()
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V2_SAMPLE_DIR"]))
        try #require(modules.lyricsVerificationHasCurrentPosition)
        try await Task.sleep(for: .seconds(16))
        try #require(!modules.lyricsVerificationHasCurrentPosition)
        let result = try await SidebarLyricsViewportAcceptance.verify(in: panel, modules: modules, output: output, name: "replay-expired")
        try #require(result["passed"] as? Bool == true)
    }
}
#endif
