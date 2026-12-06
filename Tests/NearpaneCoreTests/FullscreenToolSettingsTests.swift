import Foundation
import Testing
@testable import NearpaneCore

struct FullscreenToolSettingsTests {
    private func screen(_ x: Double, _ y: Double, id: String = "rotated") -> ScreenGeometry {
        ScreenGeometry(id: id, frame: .init(x: x, y: y, width: 800, height: 1280),
                       visibleFrame: .init(x: x, y: y + 10, width: 800, height: 1230))
    }

    @Test func newProfilesEnableTheRailWithoutOverwritingLegacyOptOuts() throws {
        #expect(DisplaySettings().fullscreenTools.enabled)
        let old = try JSONDecoder().decode(DisplaySettings.self, from: Data(#"{"placement":"floating"}"#.utf8))
        #expect(!old.fullscreenTools.enabled)
        #expect(old.placement == .floating && old.toolAnchor == nil)
        #expect(old.fullscreenToolFrame(on: screen(-800, -40), expanded: false, count: 2) == nil)
        for selected in [false, true] {
            var saved = DisplaySettings()
            saved.fullscreenTools.enabled = selected
            saved.fullscreenTools.corner = .bottomLeft
            saved.fullscreenTools.voice = false
            let restored = try JSONDecoder().decode(DisplaySettings.self, from: JSONEncoder().encode(saved))
            #expect(restored.fullscreenTools == saved.fullscreenTools)
        }
    }

    @Test func explicitLegacyCaptureOptOutDisablesFullscreenWhileVoiceDoesNot() throws {
        let captured = try JSONDecoder().decode(FullscreenToolSettings.self,
            from: Data(#"{"enabled":true,"capture":false,"voice":true,"corner":"bottomLeft"}"#.utf8))
        #expect(!captured.enabled && !captured.capture && captured.voice)
        #expect(captured.corner == .bottomLeft && !captured.allows(.capture) && !captured.allows(.lyrics))
        let restored = try JSONDecoder().decode(FullscreenToolSettings.self, from: JSONEncoder().encode(captured))
        #expect(restored == captured)

        let voiceOnly = try JSONDecoder().decode(FullscreenToolSettings.self,
            from: Data(#"{"enabled":true,"voice":false}"#.utf8))
        #expect(voiceOnly.enabled && voiceOnly.capture && !voiceOnly.voice)
        #expect(voiceOnly.allows(.capture) && voiceOnly.allows(.lyrics))
    }

    @Test func explicitlyEnablingTheUnifiedSwitchSurvivesRestartAfterLegacyCaptureOptOut() throws {
        var settings = try JSONDecoder().decode(FullscreenToolSettings.self,
            from: Data(#"{"enabled":true,"capture":false,"voice":false}"#.utf8))
        #expect(!settings.enabled)
        settings.setEnabledByUser(false)
        #expect(!settings.capture)
        settings.setEnabledByUser(true)
        let restored = try JSONDecoder().decode(FullscreenToolSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored.enabled && restored.capture && !restored.voice)
        #expect(restored.allows(.capture) && restored.allows(.lyrics))
    }

    @Test func retiredFloatingPositionRemainsRecoverableButCannotDetachTheSidebar() throws {
        let original = screen(-800, -40)
        var settings = DisplaySettings()
        settings.edge = .left
        settings.fullscreenTools.voice = false
        settings.fullscreenTools.corner = .bottomLeft
        settings.saveFullscreenToolFrame(.init(x: -500, y: 320, width: 136, height: 34), on: original)
        let old = try #require(settings.toolAnchor)
        #expect(old.anchor.x == 300 && old.anchor.y == 360)
        let moved = screen(1600, 500)
        let persisted = try JSONDecoder().decode(DisplaySettings.self, from: JSONEncoder().encode(settings))
        let workspace = try #require(FullscreenWorkspaceLayout(on: moved, settings: persisted,
            enabledModuleIDs: [BuiltinCatalog.voice]))
        let expanded = try #require(persisted.fullscreenToolFrame(on: moved, expanded: true, count: 1, workspace: workspace))
        let rail = try #require(persisted.fullscreenToolFrame(on: moved, expanded: false, count: 1))
        #expect(expanded.x == rail.x && expanded.y == rail.y)
        #expect(expanded.x == moved.visibleFrame.x + FullscreenRailMetrics.edgeInset)
        #expect(rail.width == 44 && rail.height == 44)
        #expect(persisted.toolAnchor == old)
        #expect(persisted.fullscreenTools.allows(.capture)) // No second set of module toggles.
        #expect(!persisted.fullscreenTools.voice)
        #expect(persisted.fullscreenToolFrame(on: moved, expanded: true, count: 0) == nil)
    }

    @Test func workspaceUsesTheEnabledOrderAndSharedWidthWithoutSpacesOrDuplicateModules() throws {
        var settings = DisplaySettings()
        settings.measures[.panelWidth] = Measure(300)
        let order = [BuiltinCatalog.lyrics, BuiltinCatalog.desktop, BuiltinCatalog.memo,
                     BuiltinCatalog.voice, BuiltinCatalog.clock, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics]
        let layout = try #require(FullscreenWorkspaceLayout(on: screen(0, 0), settings: settings,
            enabledModuleIDs: order, lyricsHeight: 192))
        let expected = [BuiltinCatalog.lyrics, BuiltinCatalog.memo, BuiltinCatalog.voice,
                        BuiltinCatalog.clock, BuiltinCatalog.screenshots]
        #expect(layout.visibleModuleIDs == expected)
        #expect(layout.width == 300 && layout.content.windowArea.height == 0)
        let frames = try expected.map { try #require(layout.content.frame(for: $0)) }
        for index in frames.indices.dropFirst() {
            #expect(frames[index].y >= frames[index - 1].y + frames[index - 1].height)
        }
        #expect(frames.allSatisfy { $0.width == layout.width })
    }

    @Test func inactiveLyricsAndSpacesAloneDoNotCreateAnEmptyFullscreenEntry() throws {
        #expect(FullscreenWorkspaceLayout(on: screen(0, 0), settings: .init(),
            enabledModuleIDs: [BuiltinCatalog.desktop, BuiltinCatalog.lyrics], lyricsHeight: 0) == nil)
        let clock = try #require(FullscreenWorkspaceLayout(on: screen(0, 0), settings: .init(),
            enabledModuleIDs: [BuiltinCatalog.desktop, BuiltinCatalog.lyrics, BuiltinCatalog.clock], lyricsHeight: 0))
        #expect(clock.visibleModuleIDs == [BuiltinCatalog.clock])
        #expect(clock.content.additionalTools[BuiltinCatalog.lyrics] == nil)
        let paused = try #require(FullscreenWorkspaceLayout(on: screen(0, 0), settings: .init(),
            enabledModuleIDs: [BuiltinCatalog.lyrics], lyricsHeight: 192))
        #expect(paused.visibleModuleIDs == [BuiltinCatalog.lyrics])
        #expect(paused.content.additionalTools[BuiltinCatalog.lyrics]?.height == 192)
    }

    @Test func allFourEdgesKeepTheRailAndOriginalBoardsAnchoredWithoutRotatingText() throws {
        let screen = screen(-800, 500)
        for edge in [SurfaceEdge.left, .right, .top, .bottom] {
            var settings = DisplaySettings()
            settings.edge = edge
            settings.measures[.panelHeight] = .init(224)
            let before = settings
            let workspace = try #require(FullscreenWorkspaceLayout(on: screen, settings: settings,
                enabledModuleIDs: [BuiltinCatalog.screenshots, BuiltinCatalog.lyrics], trayRows: 2, lyricsHeight: 192))
            let rail = try #require(settings.fullscreenToolFrame(on: screen, expanded: false, count: 2, workspace: workspace))
            let expanded = try #require(settings.fullscreenToolFrame(on: screen, expanded: true, count: 2, workspace: workspace))
            #expect(workspace.content.isHorizontal == edge.isHorizontal)
            #expect(workspace.content.frame(for: BuiltinCatalog.desktop) == nil)
            #expect(workspace.content.windowArea.width * workspace.content.windowArea.height == 0)
            #expect(screen.visibleFrame.geometry.intersection(expanded.geometry) == expanded.geometry)
            if edge.isHorizontal {
                #expect(rail.width == 82 && rail.height == 44)
                // Three complete single-column cells fit this 224pt bar. The
                // remaining sequence stays reachable through native scrolling.
                #expect(workspace.content.screenshots.width == 126 && workspace.content.screenshots.height == 213)
                #expect(workspace.content.screenshots.y == (edge == .bottom ? 11 : 0))
                #expect(workspace.content.additionalTools[BuiltinCatalog.lyrics]?.height == 224)
                #expect(workspace.content.additionalTools[BuiltinCatalog.lyrics]!.x > workspace.content.screenshots.x)
                let last = workspace.content.additionalTools[BuiltinCatalog.lyrics]!
                #expect(workspace.content.contentWidth == last.x + last.width)
            } else {
                #expect(rail.width == 44 && rail.height == 82)
                #expect(workspace.content.screenshots.height == 144)
                #expect(workspace.content.additionalTools[BuiltinCatalog.lyrics]?.height == 192)
            }
            switch edge {
            case .left: #expect(rail.x == expanded.x)
            case .right: #expect(rail.x + rail.width == expanded.x + expanded.width)
            case .top: #expect(rail.y + rail.height == expanded.y + expanded.height)
            case .bottom: #expect(rail.y == expanded.y)
            }
            #expect(settings == before)
        }
    }

    @Test func obstructionAvoidanceSlidesAlongTheEdgeAndNeverDetaches() throws {
        let screen = screen(0, 0)
        var settings = DisplaySettings()
        settings.edge = .right
        let plain = try #require(settings.fullscreenToolFrame(on: screen, expanded: false, count: 2))
        let avoiding = try #require(settings.fullscreenToolFrame(on: screen, expanded: false, count: 2,
                                                               confirmedControls: [plain]))
        #expect(avoiding.x == plain.x)
        #expect(avoiding.geometry.intersection(plain.geometry) == nil)
        #expect(avoiding.y < plain.y)
        #expect(settings.fullscreenToolFrame(on: screen, expanded: false, count: 2,
                                            confirmedControls: [screen.visibleFrame]) == nil)
    }

    @Test func smallScreensRetainControlSizeAndScrollTheRemainingContent() throws {
        let rect = SurfaceRect(width: 900, height: 300)
        let screen = ScreenGeometry(id: "small", frame: rect, visibleFrame: rect)
        let settings = DisplaySettings()
        let order = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics,
                     BuiltinCatalog.memo, BuiltinCatalog.clock]
        let layout = try #require(FullscreenWorkspaceLayout(on: screen, settings: settings,
            enabledModuleIDs: order, lyricsHeight: 192))
        #expect(layout.visibleModuleIDs == order)
        #expect(layout.content.contentHeight > layout.viewportHeight)
        #expect(layout.height <= screen.visibleFrame.height - 2 * FullscreenRailMetrics.edgeInset)
        let rail = try #require(settings.fullscreenToolFrame(on: screen, expanded: false, count: 20))
        #expect(rail.width == FullscreenRailMetrics.thickness)
        #expect(rail.height == screen.visibleFrame.height - 2 * FullscreenRailMetrics.edgeInset)
    }
}
