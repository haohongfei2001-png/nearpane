import AppKit
import SwiftUI
import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

/// These tests never run NSApplication.run, orderFront, showWindow, makeKey or activate.
@MainActor
@Suite(.serialized)
struct HiddenWindowTests {
    @Test func noUsableDisplayOrRuntimeWithdrawalNeverOrdersFrontAndSavedCollapseRemainsPlaceable() async {
        _ = NSApplication.shared
        let store = MemoryConfigurationStore()
        let host = HostSession(store: store)
        await host.start()
        let controller = EdgeWindowController(host: host)
        let screen = ScreenGeometry(id: "menu", frame: .init(width: 1600, height: 900),
                                    visibleFrame: .init(y: 30, width: 1600, height: 870))
        let removed = ScreenGeometry(id: "gone", frame: screen.frame, visibleFrame: .init(width: 0, height: 0))
        controller.place(screens: [removed])
        #expect(!controller.hasPlacement)
        controller.presentIfNeeded()
        #expect(controller.window?.isVisible == false)
        await host.setSurfaceHidden(true)
        host.stop()
        await host.start()
        #expect(host.configuration.surfaceHidden && !host.configuration.surfaceMinimized)
        controller.place(screens: [removed, screen])
        #expect(controller.hasPlacement)
        controller.presentIfNeeded()
        #expect(controller.window?.frame.width == 240)
        #expect(controller.window?.isVisible == false)
        await host.setSurfaceHidden(false)
        await host.setSurfaceMinimized(true)
        host.stop()
        await host.start()
        #expect(host.configuration.surfaceMinimized && !host.configuration.surfaceHidden)
        controller.place(screens: [screen])
        // Placement alone stays hidden. A saved collapse uses the current
        // selector column, including its real hit areas and edge insets.
        #expect(controller.hasPlacement)
        #expect(controller.window?.frame.width == CGFloat(WorkbenchViewport.columnWidth))
        #expect(controller.window?.isVisible == false)
        controller.close()
        host.stop()
    }
    @Test func testNativePanelConstructsHiddenWithNoTitlebarAndNonactivatingPolicy() async {
        _ = NSApplication.shared
        let host = HostSession(store: MemoryConfigurationStore())
        let controller = EdgeWindowController(host: host)
        let panel = controller.window as? EdgePanel
        #expect(panel != nil)
        #expect(!(panel!.isVisible))
        #expect(panel!.title == "")
        #expect(!(panel!.styleMask.contains(.titled)))
        #expect(panel!.styleMask.contains(.nonactivatingPanel))
        #expect(panel!.becomesKeyOnlyIfNeeded)
        #expect(!(panel!.hidesOnDeactivate))
        #expect(panel!.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel!.level == .floating)
        // Only the inner-edge resize band belongs above the single host.
        // Before placement it must not intercept pointer or keyboard input.
        let layers = panel?.contentView?.subviews ?? []
        #expect(layers.count == 3)
        #expect(layers.first is PanelGlassMaterial)
        #expect(layers.dropFirst().first is NSHostingView<EdgeSurfaceView>)
        let grip = layers.last as? PanelResizeGrip
        #expect(grip?.frame.isEmpty == true)
        #expect(grip?.acceptsFirstResponder == false)
        controller.close()
    }

    @Test func testPlacementAndDisplayRemovalDoNotPresentWindowOrErasePreference() async {
        _ = NSApplication.shared
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        await host.setPlacement(edge: .right, displayID: "portrait")
        let controller = EdgeWindowController(host: host)
        let main = ScreenGeometry(id: "main", frame: .init(width: 1440, height: 900), visibleFrame: .init(y: 40, width: 1440, height: 830))
        let portrait = ScreenGeometry(id: "portrait", frame: .init(x: -1080, width: 1080, height: 1920),
                                      visibleFrame: .init(x: -1080, y: 30, width: 1080, height: 1890))
        controller.place(screens: [main, portrait])
        #expect(controller.window!.frame.width == 240)
        #expect(Double(controller.window!.frame.maxX) == portrait.visibleFrame.x + portrait.visibleFrame.width)
        controller.place(screens: [main])
        #expect(controller.window!.frame.width == 240)
        #expect(host.configuration.preferredDisplayID == "portrait")
        #expect(!(controller.window!.isVisible))
        controller.place(screens: [])
        #expect(!(controller.window!.isVisible))
        controller.close()
        host.stop()
    }
}
