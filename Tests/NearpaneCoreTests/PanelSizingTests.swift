import Foundation
import Testing

@testable import NearpaneCore

struct PanelSizingTests {
    private let usable = SurfaceRect(x: -800, y: 0, width: 800, height: 1280)
    private var portrait: ScreenGeometry { ScreenGeometry(id: "portrait", frame: usable, visibleFrame: usable) }
    private var defaults: DisplaySettings { DisplaySettings().applyingWorkbenchVisualPolicy() }

    @Test func factoryUses240PointThicknessAndNaturalToolLength() throws {
        let settings = defaults
        let frame = try #require(settings.panel(on: portrait, fallbackEdge: .right))
        #expect(frame == SurfaceRect(x: -246, y: 6, width: 240, height: 1274))
        let tools = LayoutComposer.compose(width: frame.width, height: frame.height, pinnedCount: 0,
            expanded: false, settings: settings, content: .toolsOnly, spaceCount: 0)
        #expect(tools.voice.height == 144 && tools.screenshots.height == 52)
        #expect(tools.screenshots.y == 152 && tools.contentHeight == 204)
        #expect(tools.windowArea.height == 0)
        #expect(settings.sizeForm(width: frame.width, height: frame.height,
            content: .full, voice: true, tray: true) == .full)
    }

    @Test func editableRangesMatchCommittedPanelGeometryAndClearance() throws {
        let screen = ScreenGeometry(id: "range", frame: .init(width: 1440, height: 900),
            visibleFrame: .init(x: 0, y: 30, width: 1440, height: 840))
        for edge in SurfaceEdge.allCases {
            var settings = DisplaySettings()
            settings.edge = edge
            let axis: DisplayMetric = edge.isHorizontal ? .panelHeight : .panelWidth
            let range = settings.panelExtentRange(for: axis, on: screen, edge: edge)
            let extent = edge.isHorizontal ? screen.visibleFrame.height : screen.visibleFrame.width
            let committed = settings.committedPanelThickness(in: extent, edge: edge)
            #expect(range.contains(committed))
            #expect(range.lowerBound <= range.upperBound)
            if edge == .right || edge == .left {
                #expect(range == 220...420)
            } else {
                #expect(range == 160...280)
            }
        }
        let constrained = ScreenGeometry(id: "constrained", frame: .init(width: 430, height: 700),
            visibleFrame: .init(width: 430, height: 700))
        var settings = DisplaySettings()
        settings.edge = .right
        #expect(settings.panelExtentRange(for: .panelWidth, on: constrained, edge: .right) == 220...396)
        settings.measures[.panelWidth] = .init(420)
        #expect(settings.committedPanelThickness(in: constrained.visibleFrame.width, edge: .right) == 396)
        let constrainedWork = try DesktopWorkArea(display: constrained.id, screen: constrained.frame,
            usable: constrained.visibleFrame, primary: true, settings: settings, fallbackEdge: .right)
        #expect(constrainedWork.ordinary.width == PanelSizeMetrics.minimumSide)

        let narrow = ScreenGeometry(id: "narrow", frame: .init(width: 224, height: 500),
            visibleFrame: .init(width: 224, height: 500))
        settings.measures[.panelWidth] = nil
        #expect(settings.panelExtentRange(for: .panelWidth, on: narrow, edge: .right) == 190...190)
        #expect(settings.committedPanelThickness(in: narrow.visibleFrame.width, edge: .right) == 190)
    }

    @Test func supportedThicknessClampsWithoutResurrectingPerElementOverrides() throws {
        var legacy = DisplaySettings()
        legacy.visualStyleRevision = 0
        legacy.measures = [.panelWidth: .init(20.125), .panelHeight: .init(78.125, .percent),
                           .sideInset: .init(16000), .topInset: .init(16000), .bottomInset: .init(16000)]
        var settings = legacy.applyingWorkbenchVisualPolicy()
        let narrow = try #require(settings.panel(on: portrait, fallbackEdge: .right))
        #expect(narrow.width == 220 && narrow.height == 1274)
        #expect(settings.retiredVisualOverrides[.panelHeight] == legacy.measures[.panelHeight])
        #expect(settings.retiredVisualOverrides[.sideInset] == .init(16000))
        #expect(settings.measures[.sideInset] == nil)
        settings.measures[.panelWidth] = .init(17000)
        let wide = try #require(settings.panel(on: portrait, fallbackEdge: .right))
        #expect(wide.width == 420 && wide.height == narrow.height)
        #expect(usable.geometry.intersection(wide.geometry) == wide.geometry)
        settings.edge = .bottom
        settings.measures[.panelHeight] = .init(1)
        #expect(try #require(settings.panel(on: portrait, fallbackEdge: .right)).height == 160)
        settings.measures[.panelHeight] = .init(17000)
        #expect(try #require(settings.panel(on: portrait, fallbackEdge: .right)).height == 280)
    }

    @Test func smallScreensStillRejectImpossibleGeometryAndRetainReachableEntries() {
        let settings = defaults
        #expect(settings.sizeForm(width: .nan, height: 960, content: .full, voice: true, tray: true) == .icon)
        #expect(settings.sizeForm(width: 20, height: 20, content: .full, voice: true, tray: true) == .icon)
        #expect(settings.sizeForm(width: 100, height: 960, content: .full, voice: true, tray: true) == .compact)
        #expect(settings.sizeForm(width: 960, height: 100, content: .full, voice: true, tray: true, edge: .bottom) == .compact)
        #expect(settings.sizeForm(width: 240, height: 44, content: .voiceOnly, voice: true, tray: false) == .full)
    }

    @Test func pressureKeepsDirectBoardsWithoutFoldingTheWorkbench() {
        let settings = defaults
        let order = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics, BuiltinCatalog.desktop]
        for count in [5, 8, 20] {
            let layout = LayoutComposer.compose(width: 240, height: 958, pinnedCount: 0, expanded: false,
                settings: settings, trayRows: 2, lyricsHeight: 192, toolOrder: order, spaceCount: count)
            #expect(layout.voice.height == 80 && layout.screenshots.height == 76)
            #expect(layout.additionalTools[BuiltinCatalog.lyrics]?.height == 160)
            #expect(layout.collapsedTools.isEmpty)
            #expect(layout.spaceCardSize == SurfaceRect(width: 240, height: 142))
            #expect(settings.sizeForm(width: 240, height: 958, content: .full, voice: true, tray: true,
                trayRows: 2, lyricsHeight: 192, toolOrder: order, spaceCount: count) == .full)
        }
    }

    @Test func independentDisplaysAndRetiredPreferencesSurviveMigrationAndRestart() throws {
        var configuration = HostConfiguration()
        var primary = DisplaySettings(), other = DisplaySettings()
        primary.visualStyleRevision = 0
        other.visualStyleRevision = 0
        primary.measures = [.panelWidth: .init(17000), .panelHeight: .init(30.125, .percent), .voiceHeight: .init(178)]
        other.measures = [.panelWidth: .init(36.5), .panelHeight: .init(82, .percent), .cellWidth: .init(41)]
        other.edge = .bottom
        other.floatingPosition = .init(x: 13, y: 27)
        configuration.displays = ["primary": primary.applyingWorkbenchVisualPolicy(), "other": other.applyingWorkbenchVisualPolicy()]
        configuration.modules = [.init(id: BuiltinCatalog.lyrics, enabled: true),
                                 .init(id: BuiltinCatalog.voice, enabled: false)]
        let saved = try JSONEncoder().encode(configuration.validated())
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: saved).validated()
        #expect(decoded == configuration)
        let restored = try #require(decoded.displays["other"])
        #expect(restored.retiredVisualOverrides[.panelHeight] == other.measures[.panelHeight])
        #expect(restored.retiredVisualOverrides[.cellWidth] == other.measures[.cellWidth])
        #expect(restored.measures[.cellWidth] == nil && restored.edge == .bottom)
        #expect(restored.floatingPosition == other.floatingPosition)
        #expect(restored.applyingWorkbenchVisualPolicy() == restored)
        #expect(try #require(decoded.displays["primary"]).retiredVisualOverrides[.voiceHeight] == .init(178))
        // Recoverability is not permission to admit malformed old data.
        configuration.displays["other"]?.retiredVisualOverrides[.cellWidth] = .init(17000)
        #expect(throws: ConfigurationError.invalid) { try configuration.validated() }
    }

    @Test func legacyControlOverridesDoNotShrinkTargetsOrChangeTheSidebarsForm() {
        var legacy = DisplaySettings()
        legacy.visualStyleRevision = 0
        legacy.measures = [.voiceButtonWidth: .init(125), .voiceButtonHeight: .init(40),
                           .copySize: .init(48), .waveformSize: .init(155), .voiceHeight: .init(63)]
        let settings = legacy.applyingWorkbenchVisualPolicy()
        #expect(settings.retiredVisualOverrides == legacy.measures)
        #expect(settings.measures.isEmpty)
        #expect(settings.sizeForm(width: 240, height: 144, content: .voiceOnly, voice: true, tray: false) == .full)
        let layout = LayoutComposer.compose(width: 240, height: 144, pinnedCount: 0,
            expanded: false, settings: settings, content: .voiceOnly, trayEnabled: false, spaceCount: 0)
        #expect(layout.voice.height == 144)
    }

    @Test func fontChoicesBecomeFiniteReadablePointSizesAndPreserveTheirMigrationSource() {
        var legacy = DisplaySettings()
        legacy.visualStyleRevision = 0
        legacy.measures = [.textSize: .init(5, .percent), .labelSize: .init(0.01, .percent), .voiceHeight: .init(24, .percent)]
        let settings = legacy.applyingWorkbenchVisualPolicy()
        #expect(settings.measures[.textSize] == .init(12))
        #expect(settings.measures[.labelSize] == .init(10))
        #expect(settings.retiredVisualOverrides[.textSize] == legacy.measures[.textSize])
        #expect(settings.retiredVisualOverrides[.labelSize] == legacy.measures[.labelSize])
        for extent in [44.0, 144, 1280] {
            #expect(settings.readableFontSize(.textSize, in: extent) == 12)
            #expect(settings.readableFontSize(.labelSize, in: extent) == 10)
        }
        #expect(settings.applyingWorkbenchVisualPolicy() == settings)
    }

    @Test func changingContentLengthDoesNotChangeThicknessOrPersistentReservation() throws {
        for edge in SurfaceEdge.allCases {
            var settings = defaults
            settings.edge = edge
            let full = try #require(settings.panel(on: portrait, fallbackEdge: .right))
            let shortened = try #require(settings.panel(on: portrait, fallbackEdge: .right, heightFraction: 0.35))
            if edge.isHorizontal {
                #expect(full.height == 192 && shortened.height == full.height)
                #expect(shortened.width < full.width)
                #expect(abs((shortened.x + shortened.width / 2) - (full.x + full.width / 2)) < 0.0001)
            } else {
                #expect(full.width == 240 && shortened.width == full.width)
                #expect(shortened.height < full.height && shortened.geometry.maxY == full.geometry.maxY)
            }
            #expect(shortened.x >= full.x - 0.0001 && shortened.y >= full.y - 0.0001)
            #expect(shortened.geometry.maxX <= full.geometry.maxX + 0.0001)
            #expect(shortened.geometry.maxY <= full.geometry.maxY + 0.0001)
            let work = try DesktopWorkArea(display: portrait.id, screen: usable, usable: usable, primary: true,
                                          settings: settings, fallbackEdge: .right)
            #expect(edge.isHorizontal ? work.ordinary.height == usable.height - (edge == .top ? 200 : 206) : work.ordinary.width == usable.width - 254)
            #expect(work.frame(nativeFullscreen: true) == usable)
        }
    }

    @Test func fourEdgesReserveTheActualPanelAfterAppKitToQuartzConversion() throws {
        // The primary desktop top is y=1080 in AppKit. This secondary display
        // crosses below y=0; its visibleFrame excludes 20 pt at either end.
        let appKitScreen = SurfaceRect(x: -800, y: -200, width: 800, height: 1280)
        let appKitUsable = SurfaceRect(x: -800, y: -180, width: 800, height: 1240)
        func quartz(_ rect: SurfaceRect) -> SurfaceRect {
            .init(x: rect.x, y: 1080 - rect.y - rect.height, width: rect.width, height: rect.height)
        }
        let screen = ScreenGeometry(id: "offset-portrait", frame: appKitScreen, visibleFrame: appKitUsable)
        for edge in SurfaceEdge.allCases {
            var settings = defaults
            settings.edge = edge
            let appKitPanel = try #require(settings.panel(on: screen, fallbackEdge: .right))
            let panel = quartz(appKitPanel)
            let work = try DesktopWorkArea(display: screen.id, screen: quartz(appKitScreen), usable: quartz(appKitUsable),
                                          primary: false, settings: settings, fallbackEdge: .right).ordinary
            #expect(panel.y != appKitPanel.y)
            #expect(work.geometry.intersection(panel.geometry) == nil)
            #expect(quartz(appKitUsable).geometry.intersection(panel.geometry) == panel.geometry)
            switch edge {
            case .left: #expect(work.x == panel.geometry.maxX + DesktopWorkArea.avoidanceClearance)
            case .right: #expect(work.geometry.maxX == panel.x - DesktopWorkArea.avoidanceClearance)
            case .top: #expect(work.y == panel.geometry.maxY + DesktopWorkArea.avoidanceClearance)
            case .bottom: #expect(work.geometry.maxY == panel.y - DesktopWorkArea.avoidanceClearance)
            }
        }
    }

    @Test func floatingSecondaryDoesNotReserveButDockedAndPrimaryStillDo() throws {
        var settings = defaults
        settings.placement = .floating
        settings.floatingPosition = .init(x: 10000, y: -10000)
        let floating = try #require(settings.panel(on: portrait, fallbackEdge: .right, heightFraction: 0.3, floating: true))
        #expect(usable.geometry.intersection(floating.geometry) == floating.geometry)
        #expect(try DesktopWorkArea(display: portrait.id, screen: usable, usable: usable, primary: false,
            settings: settings, fallbackEdge: .right).ordinary == usable)
        #expect(try DesktopWorkArea(display: portrait.id, screen: usable, usable: usable, primary: true,
            settings: settings, fallbackEdge: .right).ordinary.width == usable.width - 254)
        settings.placement = .docked
        #expect(try DesktopWorkArea(display: portrait.id, screen: usable, usable: usable, primary: false,
            settings: settings, fallbackEdge: .right).ordinary.width == usable.width - 254)
    }

    @Test func invalidAndInsufficientReservationsRemainRejected() throws {
        var settings = defaults
        func work() throws -> SurfaceRect {
            try DesktopWorkArea(display: portrait.id, screen: usable, usable: usable, primary: false,
                                settings: settings, fallbackEdge: .right).ordinary
        }
        settings.measures[.panelWidth] = .init(0.5)
        #expect(try work().width == 566) // 220 pt supported minimum + 6 pt edge gap + 8 pt clearance.
        settings.measures[.reservedWidth] = .init(6)
        #expect(throws: DesktopWorkArea.ReservationError.narrowerThanPanel) { try work() }
        settings.measures[.panelWidth] = .init(340)
        settings.measures[.reservedWidth] = .init(360)
        #expect(try work().width == 432)
        settings.measures[.reservedWidth] = .init(100, .percent)
        #expect(throws: WorkspaceFailure.minimumSize) { try work() }
        settings.measures[.reservedWidth] = .init(780)
        #expect(throws: WorkspaceFailure.minimumSize) { try work() }
        settings.measures[.reservedWidth] = .init(.nan)
        #expect(throws: WorkspaceFailure.invalidLayout) { try work() }
        settings.measures[.reservedWidth] = nil
        settings.measures[.panelWidth] = .init(.infinity)
        #expect(throws: WorkspaceFailure.invalidLayout) { try work() }
        let invalid = SurfaceRect(x: 0, y: 0, width: -1, height: 100)
        #expect(settings.panel(on: .init(id: "invalid", frame: invalid, visibleFrame: invalid), fallbackEdge: .right) == nil)
        #expect(throws: WorkspaceFailure.display) {
            try DesktopWorkArea(display: "invalid", screen: invalid, usable: invalid, primary: true,
                                settings: defaults, fallbackEdge: .right)
        }
    }
}
