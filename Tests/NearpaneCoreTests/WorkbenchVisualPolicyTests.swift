import Foundation
import Testing
@testable import NearpaneCore

struct WorkbenchVisualPolicyTests {
    @Test func retiredGeometryIsPreservedWithoutRemainingAnActiveOverride() throws {
        var legacy = DisplaySettings()
        legacy.visualStyleRevision = 0
        legacy.measures = [.reservedWidth: .init(18, .percent), .panelHeight: .init(500),
            .voiceHeight: .init(300), .textSize: .init(21), .labelSize: .init(15),
            .cornerRadius: .init(38), .copySize: .init(30)]
        legacy.glass.overallTransparency = 35
        legacy.glass.outerTransparency = 60
        legacy.glass.innerTransparency = 20
        legacy.glass.rimWidth = .init(24)
        legacy.edge = .left
        legacy.anchor = .bottom
        legacy.placement = .floating
        legacy.floatingPosition = .init(x: 100, y: 140)
        legacy.policy = .pinned
        let current = legacy.applyingWorkbenchVisualPolicy()
        #expect(current.visualStyleRevision == WorkbenchVisualPolicy.revision)
        #expect(current.measures == [.panelWidth: .init(18, .percent), .textSize: .init(16), .labelSize: .init(12)])
        #expect(current.retiredVisualOverrides == legacy.measures)
        #expect(current.glass.overallTransparency == 35)
        #expect(current.glass.outerTransparency == nil && current.glass.innerTransparency == nil && current.glass.rimWidth == nil)
        #expect(current.retiredGlassOverrides == legacy.glass)
        #expect(current.edge == legacy.edge && current.anchor == legacy.anchor && current.placement == legacy.placement)
        #expect(current.floatingPosition == legacy.floatingPosition && current.policy == legacy.policy)
        #expect(current.fullscreenTools == legacy.fullscreenTools && current.toolAnchor == legacy.toolAnchor)
        #expect(current.applyingWorkbenchVisualPolicy() == current)
        let data = try JSONEncoder().encode(current)
        let decoded = try JSONDecoder().decode(DisplaySettings.self, from: data)
        #expect(decoded == current)
    }

    @Test func newDisplayDefaultsMatchPresentedGeometryWhileOldJSONStillMigrates() throws {
        let current = DisplaySettings()
        #expect(current.visualStyleRevision == WorkbenchVisualPolicy.revision)
        #expect(current.applyingWorkbenchVisualPolicy() == current)
        let old = try JSONDecoder().decode(DisplaySettings.self, from: Data("{}".utf8))
        #expect(old.visualStyleRevision == 0)
        #expect(old.applyingWorkbenchVisualPolicy().visualStyleRevision == WorkbenchVisualPolicy.revision)
    }

    @Test func anUnconfiguredDisplayReservesTheExactNewPanelThicknessAndMargin() throws {
        let bounds = SurfaceRect(width: 1920, height: 1080)
        let screen = ScreenGeometry(id: "new", frame: bounds, visibleFrame: bounds)
        let committed = DisplaySettings()
        let presented = committed.applyingWorkbenchVisualPolicy()
        for edge in SurfaceEdge.allCases {
            let panel = try #require(presented.panel(on: screen, fallbackEdge: edge))
            let work = try DesktopWorkArea(display: screen.id, screen: bounds, usable: bounds,
                primary: true, settings: committed, fallbackEdge: edge).ordinary
            let thickness = edge.isHorizontal ? panel.height : panel.width
            #expect((edge.isHorizontal ? bounds.height - work.height : bounds.width - work.width) == thickness + (edge == .top ? 0 : WorkbenchVisualPolicy.outerEdgeInset) + DesktopWorkArea.avoidanceClearance)
            if edge == .right { #expect(work.geometry.maxX == panel.x - DesktopWorkArea.avoidanceClearance) }
            if edge == .left { #expect(work.x == panel.geometry.maxX + DesktopWorkArea.avoidanceClearance) }
        }
    }

    @Test func publicBoardsAnchorDirectlyToTheSystemUsableEdges() throws {
        let screen = ScreenGeometry(id: "retina", frame: .init(width: 1920, height: 1080),
            visibleFrame: .init(x: 0, y: 42, width: 1920, height: 1010), backingScale: 2)
        let settings = DisplaySettings().applyingWorkbenchVisualPolicy()
        let right = try #require(settings.panel(on: screen, fallbackEdge: .right, heightFraction: 0.3))
        #expect(screen.visibleFrame.geometry.maxX - right.geometry.maxX == 0)
        #expect(screen.visibleFrame.geometry.maxY - right.geometry.maxY == 0)
        #expect(right.width == 240)
        let left = try #require(settings.panel(on: screen, fallbackEdge: .left, heightFraction: 0.3))
        #expect(left.x - screen.visibleFrame.x == 0)
        #expect(left.y == right.y && left.height == right.height)
        let top = try #require(settings.panel(on: screen, fallbackEdge: .top, heightFraction: 0.3))
        let bottom = try #require(settings.panel(on: screen, fallbackEdge: .bottom, heightFraction: 0.3))
        #expect(top.geometry.maxY == screen.visibleFrame.geometry.maxY)
        #expect(bottom.y == screen.visibleFrame.y)
    }

    @Test @MainActor func firstHorizontalThicknessSaveIsNotRetiredAsLegacyHeight() async {
        let host = HostSession(store: MemoryConfigurationStore(.init()), includeSampleModules: false)
        await host.start()
        defer { host.stop() }
        #expect(host.configuration.displays["new-screen"] == nil)
        var next = DisplaySettings()
        next.edge = .bottom
        next.measures[.panelHeight] = .init(224)
        await host.setDisplaySettings(next, id: "new-screen")
        #expect(host.configuration.displays["new-screen"]?.measures[.panelHeight] == .init(224))
        #expect(host.configuration.displays["new-screen"]?.retiredVisualOverrides[.panelHeight] == nil)
    }

    @Test func widthUsesTheActualDisplayWithBoundedControlsAndNoSeparateReservation() {
        var settings = DisplaySettings()
        settings.measures[.panelWidth] = .init(18, .percent)
        settings = settings.applyingWorkbenchVisualPolicy()
        #expect(WorkbenchVisualPolicy.width(in: 1440, settings: settings) == 240)
        #expect(WorkbenchVisualPolicy.continuousWidth(in: 1440, settings: settings) == 259.2)
        #expect(WorkbenchVisualPolicy.width(in: 5120, settings: settings) == 414)
        #expect(WorkbenchVisualPolicy.width(in: 180, settings: settings) == 180)
        #expect(WorkbenchVisualPolicy.widthRange(in: .infinity) == 0...0)
        settings.measures[.panelWidth] = .init(1)
        #expect(WorkbenchVisualPolicy.width(in: 1440, settings: settings) == 240)
        settings.measures[.panelWidth] = .init(900)
        #expect(WorkbenchVisualPolicy.width(in: 1440, settings: settings) == 414)
    }

    @Test func horizontalThicknessHasItsOwnBoundedControlAndLegacyHeightIsRetired() {
        var legacy = DisplaySettings()
        legacy.visualStyleRevision = 1
        legacy.measures[.panelHeight] = .init(900)
        let migrated = legacy.applyingWorkbenchVisualPolicy()
        #expect(migrated.measures[.panelHeight] == nil)
        #expect(migrated.retiredVisualOverrides[.panelHeight] == .init(900))
        #expect(WorkbenchVisualPolicy.height(in: 1080, settings: migrated) == 240)
        var current = migrated
        current.measures[.panelHeight] = .init(224)
        #expect(current.applyingWorkbenchVisualPolicy().measures[.panelHeight] == .init(224))
        #expect(WorkbenchVisualPolicy.height(in: 1080, settings: current) == 182)
        #expect(WorkbenchVisualPolicy.height(in: 100, settings: current) == 100)
        #expect(WorkbenchVisualPolicy.heightRange(in: .nan) == 0...0)
    }

    @MainActor @Test func migrationDoesNotWriteUntilAnExistingUserActionSavesAndKeepsOtherChoices() async {
        var original = HostConfiguration()
        original.accent = .teal
        original.edge = .left
        original.preferredDisplayID = "saved-display"
        original.clockTimeZoneID = "Asia/Shanghai"
        original.modules = [.init(id: BuiltinCatalog.screenshots, enabled: false),
                            .init(id: BuiltinCatalog.voice, enabled: true)]
        var display = DisplaySettings()
        display.measures[.voiceHeight] = .init(280)
        display.measures[.panelWidth] = .init(260)
        original.displays["saved-display"] = display
        let store = MemoryConfigurationStore(original)
        let host = HostSession(store: store, includeSampleModules: false)
        await host.start()
        defer { host.stop() }
        #expect(store.value == original)
        #expect(host.configuration.modules == original.modules)
        #expect(host.configuration.accent == .teal && host.configuration.edge == .left)
        #expect(host.configuration.preferredDisplayID == original.preferredDisplayID)
        #expect(host.configuration.clockTimeZoneID == original.clockTimeZoneID)
        #expect(host.configuration.displays["saved-display"]?.measures[.voiceHeight] == nil)
        #expect(host.configuration.displays["saved-display"]?.retiredVisualOverrides[.voiceHeight] == .init(280))
        await host.setAccent(.orange)
        #expect(store.value.displays["saved-display"]?.retiredVisualOverrides[.voiceHeight] == .init(280))
        #expect(store.value.modules == original.modules)
    }

    @Test func retainedValuesRemainSubjectToConfigurationValidation() {
        var configuration = HostConfiguration()
        var display = DisplaySettings().applyingWorkbenchVisualPolicy()
        display.measures[.textSize] = .init(14)
        display.retiredVisualOverrides[.textSize] = .init(.infinity)
        configuration.displays["screen"] = display
        #expect(throws: ConfigurationError.self) { try configuration.validated() }
    }
}
