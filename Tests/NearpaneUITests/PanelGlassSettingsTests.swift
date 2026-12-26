import AppKit
import SwiftUI
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor struct PanelGlassSettingsTests {
    @Test(arguments: [false, true])
    func returningToOriginalGlassWinsEvenWithAnOldViewSnapshot(finishBeforeRelease: Bool) async {
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        defer { host.stop() }
        let edit = PanelGlassEditSession()
        let preview: (PanelGlassSettings?) -> Void = { host.previewGlass($0, on: "right") }
        let apply: @MainActor (PanelGlassSettings) async -> Void = { value in
            await host.updateDisplaySettings(id: "right") { $0.glass = value }
        }
        var custom = PanelGlassSettings()
        custom.overallTransparency = 73
        edit.change(custom, preview: preview)
        let first = edit.commit(preview: preview, apply: apply)
        edit.change(.init(), preview: preview)
        if finishBeforeRelease { await first?.value }
        let last = edit.commit(preview: preview, apply: apply)
        await first?.value
        await last?.value
        #expect(edit.draft == nil)
        #expect(host.configuration.displays["right"]?.glass.overallTransparency == nil)
        #expect(host.panelPresentationSettings(on: "right").glass == .init())
    }

    @Test func draggingGlassPreviewsReversalsAndCommitsOnlyTheReleasedValue() async {
        let store = MemoryConfigurationStore()
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        let edit = PanelGlassEditSession()
        let exposure = SettingsPreviewExposure()
        exposure.update(visible: true, miniaturized: false, appHidden: false, sessionUnavailable: false)
        let preview: (PanelGlassSettings?) -> Void = { exposure.previewGlass($0, host: host, display: "right") }
        var saves = 0
        let apply: @MainActor (PanelGlassSettings) async -> Void = { value in
            saves += 1
            await host.updateDisplaySettings(id: "right") { $0.glass = value }
        }
        for value in [30.0, 60, 90, 45] {
            var glass = PanelGlassSettings(); glass.overallTransparency = value
            edit.change(glass, preview: preview)
            #expect(host.panelPresentationSettings(on: "right").glass == glass)
            #expect(host.panelPresentationSettings(on: "left").glass == .init())
            #expect(saves == 0 && store.value.displays["right"] == nil)
        }
        let commit = edit.commit(preview: preview, apply: apply)
        #expect(edit.commit(preview: preview, apply: apply) == nil)
        await commit?.value
        #expect(saves == 1 && store.value.displays["right"]?.glass.overallTransparency == 45)
        #expect(edit.draft == nil)

        var cancelled = PanelGlassSettings(); cancelled.overallTransparency = 80
        edit.change(cancelled, preview: preview)
        exposure.withdraw()
        edit.withdraw(preview: preview)
        #expect(edit.commit(preview: preview, apply: apply) == nil)
        #expect(host.panelPresentationSettings(on: "right").glass.overallTransparency == 45)
        #expect(store.value.displays["right"]?.glass.overallTransparency == 45 && saves == 1)
    }

    @Test func anOlderGlassSaveCannotClearANewerUnsignedPreview() async throws {
        let edit = PanelGlassEditSession()
        var visible: PanelGlassSettings?
        let preview: (PanelGlassSettings?) -> Void = { visible = $0 }
        var release: CheckedContinuation<Void, Never>?
        var first = PanelGlassSettings(); first.overallTransparency = 40
        edit.change(first, preview: preview)
        let save = edit.commit(preview: preview) { _ in
            await withCheckedContinuation { release = $0 }
        }
        for _ in 0..<100 where release == nil { await Task.yield() }
        let completion = try #require(release)
        var second = PanelGlassSettings(); second.overallTransparency = 70
        edit.change(second, preview: preview)
        completion.resume()
        await save?.value
        #expect(visible == second && edit.draft == second)
        edit.withdraw(preview: preview)
        #expect(visible == nil && edit.draft == nil)
    }

    @Test func enteringUnifiedTransparencyKeepsBothPanelRolesContinuous() {
        for dark in [false, true] {
            var custom = PanelGlassSettings()
            custom.overallTransparency = PanelGlassSettings().resolvedTransparency(dark: dark).overallTransparency
            for role in [SurfaceGlassRole.tool, .space] {
                let before = SurfaceGlassAppearance(settings: .init(), role: role, dark: dark, opaque: false)
                let after = SurfaceGlassAppearance(settings: custom, role: role, dark: dark, opaque: false)
                #expect(after.opacity == before.opacity && after.materialOpacity == before.materialOpacity)
                var lighter = custom
                lighter.overallTransparency = 70
                let adjusted = SurfaceGlassAppearance(settings: lighter, role: role, dark: dark, opaque: false)
                #expect(adjusted.opacity < after.opacity && adjusted.materialOpacity < after.materialOpacity)
            }
        }
    }

    @Test func legacyLayerPreferencesRemainDecodableAndTheirRecoveryValuesArePreserved() throws {
        var saved = try JSONDecoder().decode(PanelGlassSettings.self, from: Data(#"{"outerTransparency":70}"#.utf8))
        saved.rimWidth = Measure(4, .percent)
        let adaptive = saved.restoringRecommendedTransparency
        #expect(adaptive.usesRecommendedTransparency && adaptive.rimWidth == saved.rimWidth)
        for dark in [false, true] {
            let old = SurfaceGlassLevels(saved, dark: dark, reduceTransparency: false)
            #expect(old.outerTint == 0.30)
            #expect(old.innerTint == (dark ? 0.10 : 0.20))
            #expect(old.innerMaterial == 1)
            let factory = SurfaceGlassLevels(adaptive, dark: dark, reduceTransparency: false)
            #expect(factory.outerMaterial < 1 && factory.innerMaterial > factory.outerMaterial)
            #expect(factory.innerMaterial > 0.65 && factory.outerTint > 0.22)
            #expect(factory.innerTint > factory.outerTint)
            // Entering manual adjustment keeps every unedited optical value continuous.
            let explicit = adaptive.resolvedTransparency(dark: dark)
            let same = SurfaceGlassLevels(explicit, dark: dark, reduceTransparency: false)
            #expect(factory.outerMaterial == same.outerMaterial && factory.innerMaterial == same.innerMaterial)
            #expect(factory.outerTint == same.outerTint && factory.innerTint == same.innerTint)
        }
    }

    @Test func fullWindowMaterialIsWithdrawnWithoutHidingOrFadingForegroundSiblings() throws {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 640))
        let material = PanelGlassMaterial(frame: container.bounds)
        let label = NSTextField(labelWithString: "合成文字")
        container.addSubview(material)
        container.addSubview(label)
        let layout = LayoutComposer.compose(width: 240, height: 640, pinnedCount: 0, expanded: false)
        var settings = DisplaySettings()
        settings.glass.outerTransparency = 100
        settings.glass.innerTransparency = 0
        for transparency in [0.0, 50, 100] {
            settings.glass.overallTransparency = transparency
            material.configure(size: material.bounds.size, layout: layout, settings: settings)
            #expect(material.isHidden && material.alphaValue == 1)
            #expect(label.superview === container && !label.isHidden && label.alphaValue == 1)
            #expect(!label.isDescendant(of: material))
            // Retired local layers do not reintroduce a second public opacity control.
            var unified = PanelGlassSettings()
            unified.overallTransparency = transparency
            for role in [SurfaceGlassRole.tool, .space] {
                let actual = SurfaceGlassAppearance(settings: settings.glass, role: role, dark: false, opaque: false)
                let expected = SurfaceGlassAppearance(settings: unified, role: role, dark: false, opaque: false)
                #expect(actual.opacity == expected.opacity && actual.materialOpacity == expected.materialOpacity)
            }
        }
    }

    @Test func masterAtFullTransparencyClearsBothRolesAndPreservesLegacyValuesForRecovery() {
        var settings = PanelGlassSettings()
        settings.outerTransparency = 55
        settings.innerTransparency = 82
        settings.overallTransparency = 100
        let clear = SurfaceGlassLevels(settings, dark: true, reduceTransparency: false)
        #expect(clear.outerMaterial == 0 && clear.innerMaterial == 0 && clear.outerTint == 0 && clear.innerTint == 0)
        #expect(clear.foldedTint == 0)
        for role in [SurfaceGlassRole.tool, .space] {
            let current = SurfaceGlassAppearance(settings: settings, role: role, dark: true, opaque: false)
            #expect(current.opacity == 0 && current.materialOpacity == 0)
        }
        settings.overallTransparency = 0
        let restored = SurfaceGlassLevels(settings, dark: false, reduceTransparency: false)
        #expect(restored.outerTint == 0.45 && restored.innerTint == 0.18)
        #expect(restored.outerMaterial < 1 && restored.innerMaterial < 1)
    }

    @Test func boundedSpaceOnlyPanelsLeaveTheGlobalBlurHiddenAndForegroundOpaque() async throws {
        _ = NSApplication.shared
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let panel = EdgeWindowController(host: host)
        defer { panel.close(); host.stop() }
        let frame = SurfaceRect(width: 800, height: 1200)
        let screen = ScreenGeometry(id: "secondary-mask", frame: frame, visibleFrame: frame)
        var config = DisplaySettings()
        config.glass.overallTransparency = 100
        let window = try #require(panel.window)
        let surface = try #require(window.contentView)
        let material = try #require(surface.subviews.first as? PanelGlassMaterial)
        for width in [20.0, 240] {
            config.measures[.panelWidth] = .init(width)
            await host.setDisplaySettings(config, id: screen.id)
            panel.place(on: screen, primary: "main-fixture", content: .spacesOnly)
            #expect(material.isHidden)
            let supportedWidth = WorkbenchVisualPolicy.width(in: screen.visibleFrame.width, settings: config)
            #expect(window.frame.width == supportedWidth && window.alphaValue == 1 && material.alphaValue == 1)
            let foreground = surface.subviews.dropFirst().filter { !$0.isHidden }
            #expect(!foreground.isEmpty && foreground.allSatisfy { $0.alphaValue == 1 && !$0.isDescendant(of: material) })
            #expect(!window.isVisible)
        }
    }

    @Test func retiredRimDoesNotCreateAContainerInsetOrChangeReservedWidth() throws {
        let frame = SurfaceRect(width: 1440, height: 900)
        let original = try DesktopWorkArea(display: "fixture", screen: frame, usable: frame, primary: true,
                                           settings: .init(), fallbackEdge: .right)
        var settings = DisplaySettings()
        for measure in [Measure(12), Measure(6, .percent)] {
            settings.glass.rimWidth = measure
            let layout = LayoutComposer.compose(width: 200, height: 800, pinnedCount: 0, expanded: false, settings: settings)
            for section in [layout.voice, layout.screenshots, layout.desktop] {
                let inset = SurfaceCardGeometry.frame(in: section, width: 200, settings: settings)
                #expect(inset.minX == section.x && inset.minY == section.y)
                #expect(section.x + section.width == inset.maxX && section.y + section.height == inset.maxY)
            }
            #expect(try DesktopWorkArea(display: "fixture", screen: frame, usable: frame, primary: true,
                                     settings: settings, fallbackEdge: .right) == original)
        }
        settings.glass.innerTransparency = 63
        #expect(settings.restoringSizes(group: .voice).glass == settings.glass)
        let reset = settings.restoringSizes(group: .panel)
        #expect(reset.glass.rimWidth == nil && reset.glass.innerTransparency == 63)
    }

    @Test func livePreviewDoesNotCommitOrLeakToAnotherDisplayAndSavedSettingsRoundTrip() async throws {
        let store = MemoryConfigurationStore()
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        var glass = PanelGlassSettings()
        glass.overallTransparency = 12.5
        glass.innerTransparency = 72
        glass.outerTransparency = 31
        glass.rimWidth = Measure(3.5, .percent)
        var committedEvents = 0
        host.presentationChanged = { committedEvents += 1 }
        host.previewGlass(glass, on: "right")
        #expect(host.panelPresentationSettings(on: "right").glass == glass)
        #expect(host.panelPresentationSettings(on: "left").glass == .init())
        #expect(store.value.displays["right"] == nil && committedEvents == 0)
        host.previewGlass(nil, on: "right")
        #expect(host.panelPresentationSettings(on: "right").glass == .init())
        let exposure = SettingsPreviewExposure()
        exposure.update(visible: true, miniaturized: false, appHidden: false, sessionUnavailable: false)
        exposure.previewGlass(glass, host: host, display: "right")
        exposure.update(visible: true, miniaturized: true, appHidden: false, sessionUnavailable: false)
        #expect(exposure.glassWithdrawal == 1 && host.panelPresentationSettings(on: "right").glass == .init())
        exposure.previewGlass(glass, host: host, display: "right")
        #expect(host.panelPresentationSettings(on: "right").glass == .init())
        var settings = DisplaySettings()
        settings.glass = glass
        await host.setDisplaySettings(settings, id: "right")
        let saved = try JSONEncoder().encode(store.value)
        let restored = try JSONDecoder().decode(HostConfiguration.self, from: saved).validated()
        let migrated = settings.applyingWorkbenchVisualPolicy()
        #expect(restored.displays["right"]?.glass == migrated.glass)
        #expect(restored.displays["right"]?.glass.overallTransparency == glass.overallTransparency)
        #expect(restored.displays["right"]?.glass.outerTransparency == nil)
        #expect(restored.displays["right"]?.glass.innerTransparency == nil)
        #expect(restored.displays["right"]?.glass.rimWidth == nil)
        #expect(restored.displays["right"]?.retiredGlassOverrides == glass)
        #expect(try JSONDecoder().decode(DisplaySettings.self, from: Data("{}".utf8)).glass == .init())
        var invalid = restored
        invalid.displays["right"]?.glass.overallTransparency = 101
        #expect(throws: ConfigurationError.self) { try invalid.validated() }
    }
}
