import AppKit
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor private final class FieldWithInputMethod: PanelDimensionTextField {
    let input = NSTextView(frame: .zero)
    override func currentEditor() -> NSText? { input }
}

@MainActor struct PanelSizeDraftTests {
    @Test func verticalPressureFixtureAdmitsBothFileRowsAndOneWholeGroupAfterStowing() throws {
        let screen = ScreenGeometry(id: "hosted", frame: .init(width: 1280, height: 720),
                                    visibleFrame: .init(width: 1280, height: 615))
        let order = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.memo,
                     BuiltinCatalog.clock, BuiltinCatalog.desktop]
        let usage = SidebarUsageState(voiceInUse: true, trayHasContent: true)
        for edge in [SurfaceEdge.left, .right] {
            var settings = DisplaySettings()
            settings.edge = edge
            settings.measures[.panelWidth] = .init(360, .points)
            let available = try #require(settings.applyingWorkbenchVisualPolicy().panel(on: screen, fallbackEdge: edge))
            let layouts = [0, 3, 8, 0].map { count in
                LayoutComposer.compose(width: available.width, height: available.height, pinnedCount: 0,
                    expanded: false, settings: settings, trayRows: 2, notesHeight: 108,
                    toolOrder: order, edge: edge, spaceCount: count, usage: usage)
            }
            #expect(layouts.map { $0.screenshots.height } == [144, 76, 76, 144])
            #expect(layouts.map { $0.additionalTools[BuiltinCatalog.memo]?.height } == [108, 80, 80, 108])
            #expect(layouts.allSatisfy { $0.voice.height == 144 && $0.contentHeight <= available.height })
            for layout in layouts[1...2] {
                #expect(layout.windowArea.height >= layout.spaceCardSize.height)
                #expect(layout.windowArea.y + layout.windowArea.height <= available.height)
            }
        }
    }

    @Test func allWorkbenchModulesUseTheSameFittedGeometryAndPausedVoiceState() throws {
        let frame = SurfaceRect(width: 1440, height: 832)
        let screen = ScreenGeometry(id: "workbench", frame: frame, visibleFrame: frame)
        let order = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics, BuiltinCatalog.memo]
        for paused in [false, true] {
            let sizing = try #require(PanelSizeLayout(settings: .init(), screen: screen, edge: .right,
                content: .full, voice: true, tray: true, floating: false, toolOrder: order,
                voiceCompact: paused, trayRows: 2, lyricsHeight: 192, pinnedCount: 1))
            let layout = LayoutComposer.compose(width: sizing.frame.width, height: sizing.frame.height,
                pinnedCount: 1, expanded: false, referenceHeight: sizing.referenceHeight,
                voiceCompact: paused, trayRows: 2, lyricsHeight: 192, toolOrder: order,
                displayAspectRatio: frame.width / frame.height)
            #expect(sizing.form == .full)
            #expect(layout.voice.height >= 80)
            #expect(layout.collapsedTools.isEmpty)
            #expect(layout.additionalTools[BuiltinCatalog.lyrics]?.height == 192)
            #expect(layout.windowArea.height >= 95.99)
        }
        var short = DisplaySettings()
        short.measures[.panelHeight] = Measure(120)
        let compact = try #require(PanelSizeLayout(settings: short, screen: screen, edge: .right,
            content: .toolsOnly, voice: false, tray: false, floating: false,
            toolOrder: [BuiltinCatalog.memo, BuiltinCatalog.clock]))
        #expect(compact.form == .full)
    }

    @Test func layoutRefreshAndAXLeaveMarkedTextWithTheInputMethodUntilCommit() {
        let field = FieldWithInputMethod(frame: .zero)
        field.isEditable = true
        var edits: [String] = []
        field.edited = { edits.append($0) }
        field.display("10")
        let entireField = NSRange(location: 0, length: 2)
        field.input.setMarkedText("十", selectedRange: NSRange(location: 1, length: 0), replacementRange: entireField)
        let changed = Notification(name: NSControl.textDidChangeNotification, object: field)
        field.controlTextDidChange(changed)
        field.display("10")
        field.setAccessibilityValue("80")
        #expect(field.input.hasMarkedText() && field.input.string == "十" && edits.isEmpty)
        field.input.insertText("12", replacementRange: field.input.markedRange())
        field.controlTextDidChange(changed)
        #expect(!field.input.hasMarkedText() && edits == ["12"])
        field.setAccessibilityValue("12.5")
        #expect(field.input.string == "12.5" && edits == ["12", "12.5"])
    }

    @Test func successiveNativeFieldEditsReachOneDraftBeforeFocusChangesOrApply() throws {
        let saved = DisplaySettings()
        let session = PanelSizeEditing(saved)
        let width = PanelDimensionTextField(frame: .zero)
        let height = PanelDimensionTextField(frame: .zero)
        let widthValue = session.dimension(\.width), heightValue = session.dimension(\.height)
        width.edited = { widthValue.wrappedValue.enter($0) }
        height.edited = { heightValue.wrappedValue.enter($0) }
        width.setAccessibilityValue("55")
        height.setAccessibilityValue("62.5")
        #expect(width.stringValue == "55" && height.stringValue == "62.5")
        let rect = SurfaceRect(width: 800, height: 1280)
        let screen = ScreenGeometry(id: "secondary", frame: rect, visibleFrame: rect)
        let applied = try #require(session.draft.settings(over: saved, on: screen, edge: .right))
        #expect(applied.measures[.panelWidth] == Measure(100 * saved.panelExtentRange(for: .panelWidth, on: screen, edge: .right).upperBound / screen.visibleFrame.width, .percent))
        #expect(applied.measures[.panelHeight] == Measure(62.5, .percent))
        #expect(saved.measures.isEmpty)
        // A subsequent typed edit uses the same draft and retains the other field.
        width.stringValue = "18.125"
        width.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: width))
        #expect(session.draft.width.measure == Measure(18.125, .percent))
        #expect(session.draft.height.measure == Measure(62.5, .percent))
    }

    @Test func liveDraftAndResetOnlyCommitTheChosenDisplayOnApply() async throws {
        let store = MemoryConfigurationStore()
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        let screenFrame = SurfaceRect(x: -800, width: 800, height: 1280)
        let screen = ScreenGeometry(id: "secondary", frame: screenFrame, visibleFrame: screenFrame)
        var other = DisplaySettings()
        other.visualStyleRevision = 0
        other.measures[.panelHeight] = Measure(73, .percent)
        await host.setDisplaySettings(other, id: "main")
        var expectedOther = other
        expectedOther.visualStyleRevision = WorkbenchVisualPolicy.revision
        expectedOther.measures = [:]
        expectedOther.retiredVisualOverrides = [.panelHeight: Measure(73, .percent)]
        var settings = DisplaySettings()
        settings.visualStyleRevision = 0
        settings.measures[.reservedWidth] = Measure(113)
        settings.measures[.textPadding] = Measure(11.25)
        await host.setDisplaySettings(settings, id: screen.id)
        // The legacy dimension draft is still a pure compatibility value; the
        // Host commits its normalized form without discarding retired inputs.
        var expectedSettings = settings
        expectedSettings.visualStyleRevision = WorkbenchVisualPolicy.revision
        expectedSettings.measures = [.panelWidth: Measure(113)]
        expectedSettings.retiredVisualOverrides = [.reservedWidth: Measure(113), .textPadding: Measure(11.25)]
        let domainState = host.registry.states
        var didChange = 0
        host.presentationChanged = { didChange += 1 }

        var draft = PanelSizeDraft(settings)
        draft.width.enter("2.5")
        draft.height.enter("1.5625")
        let atMinimum = try #require(draft.settings(over: settings, on: screen, edge: .right)?.panel(on: screen, fallbackEdge: .right))
        #expect(atMinimum.width == settings.panelExtentRange(for: .panelWidth, on: screen, edge: .right).lowerBound && atMinimum.height == PanelSizeMetrics.minimumSide)
        draft.width.convert(to: .points, extent: 800)
        draft.width.enter("186.375")
        #expect(didChange == 0 && store.value.displays[screen.id] == expectedSettings)

        settings.measures[.rowGap] = Measure(5.5) // An independent settings change while the size editor is open.
        await host.setDisplaySettings(settings, id: screen.id)
        expectedSettings.retiredVisualOverrides[.rowGap] = Measure(5.5)
        let edited = try #require(draft.settings(over: settings, on: screen, edge: .right))
        await host.setDisplaySettings(edited, id: screen.id)
        var expectedEdited = expectedSettings
        expectedEdited.measures[.panelWidth] = Measure(settings.panelExtentRange(for: .panelWidth, on: screen, edge: .right).lowerBound)
        expectedEdited.retiredVisualOverrides[.panelHeight] = Measure(1.5625, .percent)
        #expect(didChange == 2)
        #expect(edited.measures[.panelWidth] == Measure(settings.panelExtentRange(for: .panelWidth, on: screen, edge: .right).lowerBound) && edited.measures[.panelHeight] == Measure(1.5625, .percent))
        #expect(edited.measures[.rowGap] == Measure(5.5) && edited.measures[.reservedWidth] == Measure(113))
        host.stop()
        await host.start()
        #expect(store.value.displays["main"] == expectedOther && host.configuration.displays[screen.id] == expectedEdited)
        #expect(host.configuration.displays[screen.id]?.panel(on: screen, fallbackEdge: .right)?.width == 220)
        #expect(host.registry.states == domainState)
        draft = PanelSizeDraft()
        let reset = try #require(draft.settings(over: edited, on: screen, edge: .right))
        #expect(host.configuration.displays[screen.id] == expectedEdited)
        await host.setDisplaySettings(reset, id: screen.id)
        #expect(store.value.displays[screen.id] == expectedSettings && store.value.displays["main"] == expectedOther)
    }

    @Test func invalidOrPartialInputCannotReplaceTheOtherDimension() {
        let rect = SurfaceRect(width: 800, height: 1280)
        let screen = ScreenGeometry(id: "secondary", frame: rect, visibleFrame: rect)
        var prior = DisplaySettings()
        prior.measures[.panelHeight] = DisplayMetric.panelHeight.factory
        var draft = PanelSizeDraft(prior)
        for invalid in ["", "-", "nan", "inf", "101"] {
            draft.width.enter(invalid)
            #expect(draft.settings(over: prior, on: screen, edge: .right) == nil)
        }
        draft.width.enter("9.75")
        let valid = draft.settings(over: prior, on: screen, edge: .right)
        #expect(valid?.measures[.panelHeight] == prior.measures[.panelHeight])
        #expect(valid?.measures[.panelWidth] == Measure(100 * prior.panelExtentRange(for: .panelWidth, on: screen, edge: .right).lowerBound / screen.visibleFrame.width, .percent))
        #expect(prior.measures[.panelWidth] == nil)
    }
    @Test func previewAndCommitShareTheScreenBoundsWithoutRoundingFractionalInput() throws {
        let available = SurfaceRect(width: 800, height: 1280)
        let screen = ScreenGeometry(id: "secondary", frame: available, visibleFrame: available)
        var original = DisplaySettings()
        original.visualStyleRevision = 0
        original.measures[.sideInset] = Measure(12.25)
        original.measures[.topInset] = Measure(6)
        original.measures[.bottomInset] = Measure(17)
        var draft = PanelSizeDraft(original)
        draft.width.convert(to: .points, extent: 800)
        draft.height.convert(to: .points, extent: 1280)
        draft.width.enter("1e307")
        draft.height.enter("0")
        let clamped = try #require(draft.settings(over: original, on: screen, edge: .right))
        #expect(clamped.measures[.panelWidth] == Measure(original.panelExtentRange(for: .panelWidth, on: screen, edge: .right).upperBound))
        #expect(clamped.measures[.panelHeight] == Measure(PanelSizeMetrics.minimumSide))
        let layout = try #require(PanelSizeLayout(settings: clamped, screen: screen, edge: .right,
                                                 content: .full, voice: true, tray: true, floating: false))
        #expect(layout.frame.width == original.panelExtentRange(for: .panelWidth, on: screen, edge: .right).upperBound && layout.frame.height == PanelSizeMetrics.minimumSide)
        draft.height.enter("347.625")
        let resized = try #require(draft.settings(over: original, on: screen, edge: .right))
        #expect(resized.measures[.panelHeight] == Measure(347.625))
    }
}
