import AppKit
import NearpaneCore
import Testing
@testable import NearpaneUI

struct NativeSplitPickerPresentationTests {
    private let display = CGRect(x: 0, y: 0, width: 1024, height: 768)
    private let home = StageGroupScope(display: UUID(), nativeSpace: UUID())

    @MainActor @Test func earlyHandoffRequiresBothDifferentNativeTileCommands() {
        #expect(NativeSplitMenuHandoff.hasNativeTileChoices(["Left of Screen", "Right of Screen"]))
        #expect(NativeSplitMenuHandoff.hasNativeTileChoices(["Left", "Right"]))
        #expect(NativeSplitMenuHandoff.hasNativeTileChoices(["Tile Window to Right of Screen", "Tile Window to Left of Screen"]))
        for titles: [String?] in [[], ["Left of Screen"], ["Left of Screen", nil],
                                  ["Left of Screen", "Left of Screen"], ["Left", "Right of Screen"],
                                  ["Full Screen", "Zoom"], ["Left of Screen", "Right of Screen", "Zoom"]] {
            #expect(!NativeSplitMenuHandoff.hasNativeTileChoices(titles))
        }
    }

    @MainActor @Test func menuReturnUsesTheRegisteredDisplayAndCurrentOrdinarySpace() {
        let space: [String: Any] = ["id64": UInt64(12), "type": 0, "uuid": home.nativeSpace.uuidString]
        let display: [String: Any] = ["Display Identifier": home.display.uuidString, "Current Space": space, "Spaces": [space]]
        #expect(NativeSplitMenuHandoff.currentOrdinaryHome([display], home: 12, scope: home))
        #expect(!NativeSplitMenuHandoff.currentOrdinaryHome([display, display], home: 12, scope: home))
        #expect(!NativeSplitMenuHandoff.currentOrdinaryHome([display], home: 16, scope: home))
        for edit: [String: Any] in [["Current Space": ["id64": UInt64(12), "type": 4]],
                                    ["Spaces": [space, space]], ["Display Identifier": UUID().uuidString],
                                    ["Spaces": [["id64": UInt64(12), "type": 0, "uuid": UUID().uuidString]]]] {
            #expect(!NativeSplitMenuHandoff.currentOrdinaryHome([display.merging(edit) { _, new in new }], home: 12, scope: home))
        }
    }

    // In 47301718191, source #52 had forward [20, 16] while ordinary 12 stayed current.
    private func nativeSpace(window: UInt32 = 52, forward: [UInt64] = [20, 16],
                             original: [UInt64] = [12], managed: [UInt64: Int] = [12: 0, 16: 4],
                             raw: [UInt64: Int] = [12: 0, 16: 4, 20: 3],
                             reverse: [UInt64: [UInt32]] = [12: [], 16: [52], 20: [52]]) -> UInt64? {
        NativeSplitMembership.resolve(window: window, home: 12, original: original, forward: forward, source: true,
                                      managedKind: { managed[$0] }, rawKind: { raw[$0] ?? -1 }, members: { reverse[$0] })
    }

    @Test func newPickerSpaceIsScopedToTheOriginalDisplayAndHome() {
        var catalog = NativeSplitMembership.PickerCatalog(scope: home, fullscreen: [7])
        catalog.update(fullscreen: [7])
        #expect(catalog.appeared.isEmpty)
        catalog.update(fullscreen: [7, 16])
        #expect(catalog.appeared == [16])
        catalog.update(fullscreen: [16])
        #expect(catalog.appeared == [16])
        catalog.update(fullscreen: [])
        #expect(catalog.appeared.isEmpty)

        let anotherHome = StageGroupScope(display: home.display, nativeSpace: UUID())
        let anotherDisplay = StageGroupScope(display: UUID(), nativeSpace: home.nativeSpace)
        for scope in [anotherHome, anotherDisplay] {
            // The new scope starts with its own existing fullscreen catalog.
            var other = NativeSplitMembership.PickerCatalog(scope: scope, fullscreen: [16])
            other.update(fullscreen: [16])
            #expect(other.scope != catalog.scope)
            #expect(other.appeared.isEmpty)
        }
    }

    @Test func originalFullHeightPaneIsDistinctFromTheTargetAndOrdinaryPanel() {
        #expect(NativeSplitMembership.pane(CGRect(x: 0, y: 0, width: 510, height: 768), on: display))
        #expect(NativeSplitMembership.pane(CGRect(x: 514, y: 0, width: 510, height: 768), on: display))
        let target = CGRect(x: 400, y: 386, width: 250, height: 202)
        let ordinaryPanel = CGRect(x: 778, y: 35, width: 240, height: 568)
        let otherDisplay = CGRect(x: 1024, y: 0, width: 1024, height: 768)
        for frame in [target, ordinaryPanel, display, .zero, CGRect(x: 4, y: 0, width: 510, height: 768),
                      CGRect(x: 0, y: 0, width: 510, height: 740)] {
            #expect(!NativeSplitMembership.pane(frame, on: display))
        }
        #expect(!NativeSplitMembership.pane(CGRect(x: 0, y: 0, width: 510, height: 768), on: otherDisplay))
    }

    @Test func aMissingOrOneSidedReadCannotDismissTheOriginalPicker() {
        let pane = NativeSplitMembership.PickerSource(window: .init(pid: 34559, birth: 1796375420182301, number: 52), space: 16)
        #expect(!pane.departed(forward: { nil }, members: { [] }))
        #expect(!pane.departed(forward: { [12] }, members: { nil }))
        #expect(!pane.departed(forward: { [20, 16] }, members: { [] }))
        #expect(!pane.departed(forward: { [12] }, members: { [52] }))
        var reads: [[UInt64]] = [[12], [20, 16]]
        #expect(!pane.departed(forward: { reads.removeFirst() }, members: { [] }))
        #expect(pane.departed(forward: { [12] }, members: { [] }))
        var catalog = NativeSplitMembership.PickerCatalog(scope: home, fullscreen: [7])
        catalog.update(fullscreen: [7, 16])
        catalog.presented = pane
        catalog.update(fullscreen: [16])
        #expect(catalog.presented == pane)
        catalog.update(fullscreen: [7])
        #expect(catalog.presented == nil)
    }

    @MainActor @Test func aWithdrawnAppKitPanelMustBeRemovedIfItsOwnWindowServerRowStillIntersects() {
        let row: [String: Any] = [kCGWindowNumber as String: UInt32(68), kCGWindowOwnerPID as String: pid_t(3445),
            kCGWindowIsOnscreen as String: true, kCGWindowAlpha as String: 1.0,
            kCGWindowBounds as String: CGRect(x: 778, y: 35, width: 240, height: 376).dictionaryRepresentation]
        func intersects(_ visible: [[String: Any]]?, number: UInt32 = 68, owner: pid_t = 3445,
                        screen: CGRect? = nil) -> Bool {
            DisplayPanels.pickerPanelOnScreen(number: number, owner: owner, visible: visible, displays: [screen ?? display])
        }
        #expect(intersects([row]))
        #expect(!intersects([row], number: 69))
        #expect(!intersects([row], owner: 3446))
        #expect(!intersects([row], screen: CGRect(x: -1024, y: 0, width: 1024, height: 768)))
        #expect(!intersects(nil))
        #expect(!intersects([]))
        #expect(!intersects([row, row]))
    }

    @MainActor @Test func nativePickerAndPairWithdrawR4UntilTheOrdinaryHomeReturns() {
        // nil delegates back to the ordinary/fullscreen planner, including its user preferences.
        let sequence: [PanelContent?] = [(false, false), (true, false), (false, true), (false, false)].map {
            DisplayPanels.nativeSplitContent(.full, picker: $0.0, paired: $0.1)
        }
        #expect(sequence == [nil, .hidden, .hidden, nil])
        #expect(DisplayPanels.nativeSplitContent(.spacesOnly, picker: false, paired: true) == .hidden)
        #expect(DisplayPanels.nativeSplitContent(.compact, picker: false, paired: true) == .hidden)
        #expect(DisplayPanels.nativeSplitContent(.full, picker: true, paired: true) == .hidden)
        // R4 cannot replace the screenshot/file or music presentation policy
        // with a blanket veto. Their native fullscreen tool path remains separate.
        for toolContent in [PanelContent.toolsOnly, .voiceOnly, .trayOnly, .hidden] {
            #expect(DisplayPanels.nativeSplitContent(toolContent, picker: false, paired: true) == nil)
            #expect(DisplayPanels.nativeSplitContent(toolContent, picker: true, paired: false) == nil)
        }
    }

    @MainActor @Test func theOriginalHandoffWithdrawsR4BeforePickerMetadataAndUntilStableReturn() {
        var returnState = NativeSplitResumeStability()
        // The Dock can report ordinary while the original source/menu is still
        // native. No complete picker or paired directory has arrived yet.
        func content(_ source: NativeSplitResumeStability.Source, observation: UInt64) -> PanelContent? {
            let handoff = !returnState.permits(source, observation: observation)
            return DisplayPanels.nativeSplitContent(.full, picker: false, paired: false, handoff: handoff)
        }
        #expect(content(.unavailable, observation: 100) == .hidden)
        #expect(content(.ordinary, observation: 101) == .hidden)
        #expect(content(.ordinary, observation: 101) == .hidden)
        #expect(content(.ordinary, observation: 102) == nil)
        #expect(content(.unavailable, observation: 103) == .hidden)
        #expect(DisplayPanels.nativeSplitContent(.spacesOnly, picker: false, paired: false, handoff: true) == .hidden)
        #expect(DisplayPanels.nativeSplitContent(.compact, picker: false, paired: false, handoff: true) == .hidden)
        for toolContent in [PanelContent.toolsOnly, .voiceOnly, .trayOnly, .hidden] {
            #expect(DisplayPanels.nativeSplitContent(toolContent, picker: false, paired: false, handoff: true) == nil)
        }
    }

    @Test func originalSourceMustBeInTheNewNativeSpaceAndItsPrivateCompanion() {
        #expect(nativeSpace() == 16)
        #expect(nativeSpace(forward: [16, 20]) == 16)
        #expect(nativeSpace(window: 54) == nil)
        #expect(nativeSpace(forward: [20, 20]) == nil)
        #expect(nativeSpace(forward: [12, 16]) == nil)
        #expect(nativeSpace(original: [12, 16]) == nil)
        #expect(nativeSpace(managed: [12: 0, 16: 0]) == nil)
        #expect(nativeSpace(managed: [12: 0, 16: 4, 20: 3]) == nil)
        #expect(nativeSpace(raw: [12: 0, 16: 4, 20: 4]) == nil)
        #expect(nativeSpace(reverse: [12: [52], 16: [52], 20: [52]]) == nil)
        #expect(nativeSpace(reverse: [12: [], 16: [54], 20: [52]]) == nil)
        #expect(nativeSpace(reverse: [12: [], 16: [52, 52], 20: [52]]) == nil)
        #expect(nativeSpace(reverse: [12: [], 16: [52], 20: [52, 54]]) == nil)
        #expect(nativeSpace(reverse: [12: [], 16: [52]]) == nil)
    }
}
