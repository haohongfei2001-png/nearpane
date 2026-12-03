import Foundation
import Testing
import NearpaneCore
import WindowGeometryCore
@testable import NearpaneDesktopReader

struct FullscreenToolbarEvidenceTests {
    let element = UUID(), toolbarElement = UUID()
    let frame = SurfaceRect(x: 0, y: 33, width: 1470, height: 923)
    let toolbarFrame = SurfaceRect(x: 0, y: 33, width: 1470, height: 52)

    func main(fullscreen: Bool? = true, axNumber: UInt32? = 7) -> WindowObservation {
        .init(id: "main", displayID: "display", bounds: frame, membership: .unknown,
            confidence: .corroboratedMetadata,
            metadata: .init(number: 7, pid: 120, launchMicroseconds: 995, element: element,
                globalFrame: frame, frontToBack: 1, minimized: false, fullScreen: fullscreen,
                axFrame: frame, isOnscreen: true, axStandardWindowNumber: axNumber, onActiveDesktop: true))
    }

    func toolbar(number: UInt32 = 8, pid: Int32 = 120, launch: UInt64 = 995,
                 display: String = "display", rect: SurfaceRect? = nil, standard: Bool = false) -> WindowObservation {
        let rect = rect ?? toolbarFrame
        return .init(id: "toolbar-\(number)", displayID: display, bounds: rect, membership: .unknown,
            confidence: standard ? .corroboratedMetadata : .unknown,
            metadata: .init(number: number, pid: pid, launchMicroseconds: launch,
                element: standard ? UUID() : nil, globalFrame: rect, frontToBack: 0,
                minimized: standard ? false : nil, fullScreen: standard ? false : nil,
                axFrame: standard ? rect : nil, isOnscreen: true,
                axStandardWindowNumber: standard ? number : nil, onActiveDesktop: true))
    }

    var relation: [UUID: [AXFullscreenToolbar]] {
        [element: [.init(element: toolbarElement, frame: toolbarFrame.geometry)]]
    }

    @Test func exactAXToolbarRelationshipCanExplainOnlyItsUniqueCGSurface() {
        let original = [toolbar(), main()]
        let owners = FullscreenToolbarEvidence.owners(in: original, toolbars: relation)
        let expected: [UInt32: ManagedWindowID] = [8: .init(pid: 120, launch: 995, number: 7, element: element)]
        #expect(owners == expected)
        #expect(original[0].metadata?.element == nil && original[0].confidence == .unknown)
        #expect(original.allSatisfy { $0.membership == .unknown })
    }

    @Test func unknownForeignRecycledStandardOrChangingSurfaceNeverReceivesAParent() {
        let surfaces = [toolbar(pid: 121), toolbar(launch: 996), toolbar(display: "other"),
            toolbar(rect: .init(x: 0, y: 34, width: 1470, height: 52)), toolbar(standard: true)]
        for surface in surfaces {
            #expect(FullscreenToolbarEvidence.owners(in: [surface, main()], toolbars: relation).isEmpty)
        }
        for parent in [main(fullscreen: nil), main(fullscreen: false), main(axNumber: nil), main(axNumber: 9)] {
            #expect(FullscreenToolbarEvidence.owners(in: [toolbar(), parent], toolbars: relation).isEmpty)
        }
        #expect(FullscreenToolbarEvidence.owners(in: [toolbar(), main()], toolbars: [:]).isEmpty)
        #expect(FullscreenToolbarEvidence.owners(in: [toolbar(), main()], toolbars:
            [UUID(): [.init(element: toolbarElement, frame: toolbarFrame.geometry)]]).isEmpty)
    }

    @Test func duplicateCGSurfaceOrAXToolbarCannotBeResolvedByGeometry() {
        let duplicatedCG = [toolbar(), toolbar(number: 9), main()]
        #expect(FullscreenToolbarEvidence.owners(in: duplicatedCG, toolbars: relation).isEmpty)
        let duplicatedAX = [element: [AXFullscreenToolbar(element: toolbarElement, frame: toolbarFrame.geometry),
                                     AXFullscreenToolbar(element: UUID(), frame: toolbarFrame.geometry)]]
        #expect(FullscreenToolbarEvidence.owners(in: [toolbar(), main()], toolbars: duplicatedAX).isEmpty)
    }

    @Test func secondReadMustRetainTheSameToolbarElementOwnerAndFrame() {
        #expect(FullscreenToolbarEvidence.matchingReads(relation, relation) == relation)
        let changed: [[UUID: [AXFullscreenToolbar]]] = [[:],
            [UUID(): [.init(element: toolbarElement, frame: toolbarFrame.geometry)]],
            [element: [.init(element: UUID(), frame: toolbarFrame.geometry)]],
            [element: [.init(element: toolbarElement, frame: Rect(0,34,1470,52))]]]
        for next in changed {
            #expect(FullscreenToolbarEvidence.matchingReads(relation, next).isEmpty)
        }
    }
}
