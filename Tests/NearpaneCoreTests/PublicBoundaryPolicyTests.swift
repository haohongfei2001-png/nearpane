import Foundation
import Testing
@testable import NearpaneCore

struct PublicBoundaryPolicyTests {
    @Test(arguments: [0.0, 0.5, 1.0, 2.0])
    func actualOverlapAlwaysRequiresCorrection(inset: Double) throws {
        let screen = SurfaceRect(width: 1200, height: 900)
        let cases: [(SurfaceRect, SurfaceRect)] = [
            (.init(x: 248, y: 0, width: 952, height: 900), .init(x: 248 - inset, y: 50, width: 600, height: 400)),
            (.init(width: 952, height: 900), .init(x: 352 + inset, y: 50, width: 600, height: 400)),
            (.init(x: 0, y: 248, width: 1200, height: 652), .init(x: 50, y: 248 - inset, width: 600, height: 400)),
            (.init(width: 1200, height: 652), .init(x: 50, y: 252 + inset, width: 600, height: 400))
        ]
        for (area, window) in cases {
            let rule = PublicBoundaryReservation(displayID: "one", screen: screen, usable: screen, ordinary: area)
            let fit = try PublicBoundaryPolicy.correction(window, reservations: [rule])
            #expect((fit == nil) == (inset == 0))
            #expect(!rule.overlapsReservedStrip(fit ?? window))
            #expect(try PublicBoundaryPolicy.correction(fit ?? window, reservations: [rule]) == nil)
        }
    }

    @Test(arguments: [true, false])
    func ordinaryWindowsAvoidOnlyTheSettledRail(top: Bool) throws {
        let screen = SurfaceRect(width: 1200, height: 900)
        let area = SurfaceRect(x: 0, y: top ? 248 : 0, width: 1200, height: 652)
        let rail = SurfaceRect(x: 520, y: top ? 86 : 574, width: 80, height: 240)
        let rule = PublicBoundaryReservation(displayID: "one", screen: screen, usable: screen,
                                             ordinary: area, displacedRail: rail)
        let window = SurfaceRect(x: 330, y: top ? 248 : 252, width: 600, height: 400)
        let fit = try #require(try PublicBoundaryPolicy.correction(window, reservations: [rule]))
        #expect(fit.width == window.width && fit.height == window.height && !rule.overlapsReservedStrip(fit))
        #expect(try PublicBoundaryPolicy.correction(fit, reservations: [rule]) == nil)
        let neighbor = SurfaceRect(x: 30, y: window.y, width: 300, height: 400)
        #expect(try PublicBoundaryPolicy.correction(neighbor, reservations: [rule]) == nil)
    }

    @Test func closedWindowProofDoesNotDiscardUnreadableRecovery() {
        let record = PublicBoundaryRecord(pid: 42, launch: 1, window: 7, bundle: "test.application",
                                          original: .init(width: 800, height: 600), applied: .init(width: 700, height: 600))
        #expect(record.isClosed(.absent, accessibilityWindowExists: false))
        #expect(!record.isClosed(.absent))
        #expect(!record.isClosed(.absent, accessibilityWindowExists: true))
        #expect(record.isClosed(.present(owner: 43)))
        #expect(!record.isClosed(.present(owner: 43), accessibilityWindowExists: true))
        #expect(!record.isClosed(.present(owner: 42)))
        #expect(!record.isClosed(.unavailable))
        #expect(!record.isClosed(.present(owner: 0)))
    }

    @Test func partiallyRestoredSizeRetainsDurableRecoveryOwnership() throws {
        let original = SurfaceRect(x: 100, y: 60, width: 1100, height: 700)
        let applied = SurfaceRect(x: 80, y: 40, width: 900, height: 600)
        var record = PublicBoundaryRecord(pid: 42, launch: 1, window: 7, bundle: "test.application", original: original, applied: applied)
        record.prepareRecovery(from: applied, to: original)
        let restarted = try JSONDecoder().decode(PublicBoundaryRecord.self, from: JSONEncoder().encode(record))
        #expect(restarted.valid)
        #expect(restarted.owns(.init(x: 80, y: 40, width: 1100, height: 700)))
        #expect(restarted.owns(original))
        #expect(!restarted.owns(.init(x: 200, y: 150, width: 800, height: 500)))
    }

    @Test func completedWindowServerGeometryRequiresTheSameWindowAndProcessGeneration() {
        let original = SurfaceRect(x: 0, y: 33, width: 1470, height: 923)
        let applied = SurfaceRect(x: 0, y: 33, width: 1224, height: 923)
        let record = PublicBoundaryRecord(pid: 42, launch: 8, window: 7, bundle: "test.application",
                                          original: original, applied: applied)
        let correct = PublicBoundaryRecoverySample(pid: 42, launch: 8, window: 7, frame: original)
        #expect(PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: correct, after: correct,
            visibleAreas: [original], ordinaryConfirmed: true))
        #expect(!PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: nil, after: correct,
            visibleAreas: [original], ordinaryConfirmed: true))
        #expect(!PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: correct, after: nil,
            visibleAreas: [original], ordinaryConfirmed: true))
        // Native fullscreen can have this same WindowServer frame while its
        // ordinary restore frame is still adjusted. Unknown is not ordinary.
        #expect(!PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: correct, after: correct,
            visibleAreas: [original], ordinaryConfirmed: false))
        #expect(!PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: correct, after: correct,
            visibleAreas: [original], ordinaryConfirmed: true, readableAXFrame: applied))
        #expect(!PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: correct, after: correct,
            visibleAreas: [], ordinaryConfirmed: true))

        let rejected = [
            PublicBoundaryRecoverySample(pid: 43, launch: 8, window: 7, frame: original),
            PublicBoundaryRecoverySample(pid: 42, launch: 9, window: 7, frame: original),
            PublicBoundaryRecoverySample(pid: 42, launch: 8, window: 10, frame: original),
            PublicBoundaryRecoverySample(pid: 42, launch: 8, window: 7, frame: applied),
            PublicBoundaryRecoverySample(pid: 42, launch: 8, window: 7,
                frame: .init(x: 0.5, y: 33, width: 1470, height: 923)),
            PublicBoundaryRecoverySample(pid: 42, launch: 8, window: 7,
                frame: .init(x: 0, y: 33, width: .infinity, height: 923))
        ]
        for sample in rejected {
            #expect(!PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: correct, after: sample,
                visibleAreas: [original], ordinaryConfirmed: true))
            #expect(!PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: sample, after: correct,
                visibleAreas: [original], ordinaryConfirmed: true))
        }
        let stillAdjusted = PublicBoundaryRecoverySample(pid: 42, launch: 8, window: 7, frame: applied)
        #expect(!PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: stillAdjusted, after: stillAdjusted,
            visibleAreas: [original], ordinaryConfirmed: true))
    }

    @Test func completedRecoveryMustMatchTheSafeTargetAfterADisplayDisconnect() throws {
        let original = SurfaceRect(x: -2000, y: 20, width: 900, height: 600)
        let visible = SurfaceRect(x: 0, y: 33, width: 1470, height: 923)
        let record = PublicBoundaryRecord(pid: 42, launch: 8, window: 7, bundle: "test.application",
                                          original: original, applied: .init(x: 0, y: 33, width: 800, height: 600))
        let offscreen = PublicBoundaryRecoverySample(pid: 42, launch: 8, window: 7, frame: original)
        #expect(!PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: offscreen, after: offscreen,
            visibleAreas: [visible], ordinaryConfirmed: true))
        let target = try #require(PublicBoundaryPolicy.recoveryTarget(original, visibleAreas: [visible]))
        let restored = PublicBoundaryRecoverySample(pid: 42, launch: 8, window: 7, frame: target)
        #expect(PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: restored, after: restored,
            visibleAreas: [visible], ordinaryConfirmed: true))
    }

    private let screen = ScreenGeometry(id: "display", frame: .init(width: 1440, height: 900),
                                        visibleFrame: .init(x: 0, y: 30, width: 1440, height: 840))

    @Test func upgradePreservesExplicitDisableAndPauseWithoutTreatingOldDefaultAsAChoice() throws {
        #expect(try PublicBoundaryPolicy.legacyEnabled(from: Data(#"{"mode":"off","ratio":0.5}"#.utf8)) == nil)
        #expect(try PublicBoundaryPolicy.legacyEnabled(from: Data(#"{"mode":"off","display":"previous-display"}"#.utf8)) == false)
        #expect(try PublicBoundaryPolicy.legacyEnabled(from: Data(#"{"mode":"paused"}"#.utf8)) == false)
        #expect(try PublicBoundaryPolicy.legacyEnabled(from: Data(#"{"mode":"active"}"#.utf8)) == true)
        #expect(try PublicBoundaryPolicy.legacyEnabled(from: Data(#"{"mode":"active","pendingStop":"disable"}"#.utf8)) == false)
    }

    @Test func visibleEmptySidebarKeepsItsReservationButExplicitWithdrawalReleasesIt() throws {
        var configuration = HostConfiguration()
        configuration.edge = .right
        let ordinary = try #require(try PublicBoundaryPolicy.reservation(configuration: configuration, screens: [screen]))
        configuration.modules = []
        #expect(try PublicBoundaryPolicy.reservation(configuration: configuration, screens: [screen]) == ordinary)
        #expect(ordinary.ordinary.width < ordinary.usable.width)

        // A frame may still be cached for one layout pass after withdrawal.
        let cached = [screen.id: SurfaceRect(x: 1200, y: 480, width: 240, height: 300)]
        configuration.surfaceHidden = true
        #expect(try PublicBoundaryPolicy.reservation(configuration: configuration, screens: [screen]) == nil)
        #expect(try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen],
            presentationFrames: cached).isEmpty)
        configuration.surfaceHidden = false
        let restored = try #require(try PublicBoundaryPolicy.reservations(configuration: configuration,
            screens: [screen], presentationFrames: cached).first)
        #expect(restored.ordinary.width == 1192)
    }

    @Test func allFourEdgesUseCommittedThicknessWithoutTilingSiblings() throws {
        for edge in SurfaceEdge.allCases {
            var configuration = HostConfiguration(); configuration.edge = edge
            let reservation = try #require(try PublicBoundaryPolicy.reservation(configuration: configuration, screens: [screen]))
            let corrected = try #require(try PublicBoundaryPolicy.correction(reservation.usable, reservation: reservation))
            #expect(corrected == reservation.ordinary)
            #expect(try PublicBoundaryPolicy.correction(corrected, reservation: reservation) == nil)
            if edge.isHorizontal { #expect(corrected.width == reservation.usable.width) }
            else { #expect(corrected.height == reservation.usable.height) }
        }
    }

    @Test func eachDockedDisplayGetsItsOwnReservationAndFloatingDisplaysStayUntouched() throws {
        let primary = ScreenGeometry(id: "primary", frame: .init(width: 1440, height: 900),
            visibleFrame: .init(x: 0, y: 30, width: 1440, height: 840))
        let secondary = ScreenGeometry(id: "secondary", frame: .init(x: 1440, y: 0, width: 1920, height: 1080),
            visibleFrame: .init(x: 1440, y: 30, width: 1920, height: 1020))
        let tertiary = ScreenGeometry(id: "tertiary", frame: .init(x: 3360, y: 0, width: 1280, height: 1024),
            visibleFrame: .init(x: 3360, y: 24, width: 1280, height: 976))
        var configuration = HostConfiguration()
        configuration.preferredDisplayID = "primary"
        var primarySettings = DisplaySettings(); primarySettings.edge = .right
        var secondarySettings = DisplaySettings(); secondarySettings.edge = .left; secondarySettings.placement = .docked
        var tertiarySettings = DisplaySettings(); tertiarySettings.edge = .bottom; tertiarySettings.placement = .docked
        configuration.displays["primary"] = primarySettings
        configuration.displays["secondary"] = secondarySettings
        configuration.displays["tertiary"] = tertiarySettings

        let reservations = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [primary, secondary, tertiary])
        #expect(reservations.count == 3)
        #expect(reservations.map(\.displayID) == ["primary", "secondary", "tertiary"])
        let reordered = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [primary, tertiary, secondary])
        #expect(reordered == reservations)
        let primaryReservation = try #require(reservations.first(where: { $0.displayID == "primary" }))
        let secondaryReservation = try #require(reservations.first(where: { $0.displayID == "secondary" }))
        #expect(primaryReservation.ordinary.width < primaryReservation.usable.width)
        #expect(secondaryReservation.ordinary.width < secondaryReservation.usable.width)

        let primaryCorrection = try #require(try PublicBoundaryPolicy.correction(primaryReservation.usable, reservations: reservations))
        let secondaryCorrection = try #require(try PublicBoundaryPolicy.correction(secondaryReservation.usable, reservations: reservations))
        #expect(primaryCorrection == primaryReservation.ordinary)
        #expect(secondaryCorrection == secondaryReservation.ordinary)

        // A single window spanning the two inward-facing reserved strips must
        // be moved fully into a usable area, not left overlapping the second display.
        let crossing = SurfaceRect(x: 1200, y: 100, width: 600, height: 500)
        let crossingCorrection = try #require(try PublicBoundaryPolicy.correction(crossing, reservations: reservations))
        let reversedCorrection = try #require(try PublicBoundaryPolicy.correction(crossing, reservations: Array(reservations.reversed())))
        #expect(crossingCorrection == reversedCorrection)
        #expect(crossingCorrection.x >= secondaryReservation.ordinary.x)

        configuration.displays["secondary"]?.placement = .floating
        let floating = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [primary, secondary, tertiary])
        #expect(floating.count == 2 && !floating.contains(where: { $0.displayID == "secondary" }))
        #expect(try PublicBoundaryPolicy.correction(secondary.visibleFrame, reservations: floating) == nil)
    }

    @Test func avoidanceDoesNotContainWindowsThatLeaveTheReservedStripClear() throws {
        let usable = SurfaceRect(x: -1000, y: -200, width: 1000, height: 800)
        let screen = usable
        let cases: [(SurfaceRect, SurfaceRect, SurfaceRect)] = [
            (.init(x: -800, y: -200, width: 800, height: 800),
             .init(x: -400, y: -100, width: 600, height: 500),
             .init(x: -900, y: -100, width: 600, height: 500)),
            (.init(x: -1000, y: -200, width: 800, height: 800),
             .init(x: -1200, y: -100, width: 600, height: 500),
             .init(x: -700, y: -100, width: 600, height: 500)),
            (.init(x: -1000, y: 0, width: 1000, height: 600),
             .init(x: -800, y: 250, width: 500, height: 500),
             .init(x: -800, y: -100, width: 500, height: 500)),
            (.init(x: -1000, y: -200, width: 1000, height: 600),
             .init(x: -800, y: -350, width: 500, height: 500),
             .init(x: -800, y: 100, width: 500, height: 500))
        ]
        for (ordinary, clear, blocked) in cases {
            let reservation = PublicBoundaryReservation(displayID: "display", screen: screen,
                usable: usable, ordinary: ordinary)
            #expect(!reservation.overlapsReservedStrip(clear))
            #expect(reservation.overlapsReservedStrip(blocked))
            #expect(try PublicBoundaryPolicy.correction(clear, reservation: reservation) == nil)
            #expect(try PublicBoundaryPolicy.correction(clear, reservations: [reservation]) == nil)
            let corrected = try #require(try PublicBoundaryPolicy.correction(blocked, reservation: reservation))
            #expect(corrected != blocked)
            #expect(try PublicBoundaryPolicy.correction(corrected, reservation: reservation) == nil)
        }
    }

    @Test func anotherDisplayIsNotDraggedIntoTheReservedDisplay() throws {
        let configuration = HostConfiguration()
        let reservation = try #require(try PublicBoundaryPolicy.reservation(configuration: configuration, screens: [screen]))
        #expect(try PublicBoundaryPolicy.correction(.init(x: -900, y: 100, width: 600, height: 500), reservation: reservation) == nil)
    }

    @Test(arguments: [false, true])
    func onePointIntrusionCanMoveAcrossVisibleDisplaysWithoutShrinking(stacked: Bool) throws {
        func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> SurfaceRect {
            stacked ? .init(x: y, y: x, width: height, height: width)
                    : .init(x: x, y: y, width: width, height: height)
        }
        let first = rect(0, 0, 1440, 900), next = rect(1440, 0, 1440, 900)
        let owner = PublicBoundaryReservation(displayID: "first", screen: first, usable: first,
            ordinary: rect(248, 0, 1192, 900))
        let outside = PublicBoundaryReservation(displayID: "next", screen: next, usable: next,
            ordinary: rect(1440, 0, 1192, 900))
        let input = rect(247, 100, 1800, 500), target = rect(248, 100, 1800, 500)
        let minimum = rect(0, 0, 1600, 300)
        for rules in [[owner], [owner, outside], [outside, owner]] {
            for areas in [[first, next], [next, first]] {
                #expect(try PublicBoundaryPolicy.correction(input, reservations: rules,
                    visibleAreas: areas) == target)
                #expect(try PublicBoundaryPolicy.correction(input, reservations: rules,
                    minimum: minimum, visibleAreas: areas) == target)
                #expect(try PublicBoundaryPolicy.correction(target, reservations: rules,
                    minimum: minimum, visibleAreas: areas) == nil)
                let budget = try #require(PublicBoundaryPolicy.thicknessConstraint(for: input, record: nil,
                    reservation: owner, reservations: rules, minimumWindowThickness: 1600, visibleAreas: areas))
                #expect(budget.maximumThickness == 248 - DesktopWorkArea.avoidanceClearance)
            }
        }
        let offset = rect(1440, 180, 1440, 900)
        let inset = PublicBoundaryReservation(displayID: "inset", screen: offset, usable: offset,
            ordinary: rect(1440, 220, 1440, 860))
        #expect(try PublicBoundaryPolicy.correction(input, reservations: [owner], minimum: minimum,
            visibleAreas: [first, offset]) == rect(248, 180, 1800, 500))
        #expect(try PublicBoundaryPolicy.correction(input, reservations: [inset, owner], minimum: minimum,
            visibleAreas: [offset, first]) == rect(248, 220, 1800, 500))
        let inward = PublicBoundaryReservation(displayID: "next", screen: next, usable: next,
            ordinary: rect(1688, 0, 1192, 900))
        #expect(throws: WorkspaceFailure.minimumSize) {
            try PublicBoundaryPolicy.correction(input, reservations: [owner, inward], minimum: minimum,
                visibleAreas: [first, next])
        }
        for other in [rect(1441, 0, 1440, 900), rect(1440, 540, 1440, 900)] {
            let areas = [first, other]
            #expect(try PublicBoundaryPolicy.correction(input, reservations: [owner],
                visibleAreas: areas) == rect(248, 100, 1192, 500))
            #expect(throws: WorkspaceFailure.minimumSize) {
                try PublicBoundaryPolicy.correction(input, reservations: [owner], minimum: minimum,
                    visibleAreas: areas)
            }
        }
    }

    @Test func owningStripOnlyMovesTheAffectedAxisAcrossTheSeam() throws {
        for vertical in [false, true] {
            func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> SurfaceRect {
                vertical ? .init(x: y, y: x, width: h, height: w) : .init(x: x, y: y, width: w, height: h)
            }
            let first = rect(0, 0, 1000, 800), next = rect(1000, 0, 1000, 800)
            let home = PublicBoundaryReservation(displayID: "a", screen: first, usable: first,
                ordinary: rect(0, 200, 1000, 600))
            let neighbour = PublicBoundaryReservation(displayID: "b", screen: next, usable: next,
                ordinary: rect(1000, 0, 800, 800))
            for order in [[home, neighbour], [neighbour, home], [home]] {
                let result = try PublicBoundaryPolicy.correction(rect(240, 192, 1200, 300),
                    reservations: order, minimum: rect(0, 0, 1100, 100), visibleAreas: [first, next])
                #expect(result == rect(240, 200, 1200, 300))
            }
        }
    }

    @Test func differentStripDepthsAcrossASeamKeepTheWindowAtItsFullSize() throws {
        for stacked in [false, true] {
            func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> SurfaceRect {
                stacked ? .init(x: y, y: x, width: h, height: w) : .init(x: x, y: y, width: w, height: h)
            }
            let first = rect(-1000, 0, 1000, 800)
            let next = rect(0, 0, 1000, 800)
            let shallow = PublicBoundaryReservation(displayID: "home", screen: first, usable: first,
                ordinary: rect(-1000, 76, 1000, 724))
            let deep = PublicBoundaryReservation(displayID: "next", screen: next, usable: next,
                ordinary: rect(0, 200, 1000, 600))
            let frame = rect(-760, 60, 1200, 300)
            let expected = rect(-760, 200, 1200, 300)
            // The centre is on the shallow side. Moving 16 pt leaves the
            // neighbour covered. A single-screen fit cannot meet the minimum.
            for order in [[shallow, deep], [deep, shallow]] {
                let areas = order.map(\.usable)
                let target = try PublicBoundaryPolicy.correction(frame, reservations: order,
                    minimum: rect(0, 0, 1100, 100), visibleAreas: areas)
                #expect(target == expected)
                #expect(try PublicBoundaryPolicy.correction(frame, reservations: order, visibleAreas: areas) == expected)
                #expect(try PublicBoundaryPolicy.correction(expected, reservations: order, visibleAreas: areas) == nil)
                let record = PublicBoundaryRecord(pid: 42, launch: 1, window: 7, bundle: "test.application",
                    original: frame, applied: expected)
                // Releasing the deeper strip reflows from the user's frame.
                #expect(try PublicBoundaryPolicy.adjustment(expected, record: record, reservations: [shallow],
                    minimum: rect(0, 0, 1100, 100), visibleAreas: areas) == rect(-760, 76, 1200, 300))
            }
        }
    }

    @Test func spanningWindowAlsoLeavesTheReservedStripClear() throws {
        let reservation = try #require(try PublicBoundaryPolicy.reservation(configuration: HostConfiguration(), screens: [screen]))
        let crossing = SurfaceRect(x: 1350, y: 100, width: 600, height: 500)
        let corrected = try #require(try PublicBoundaryPolicy.correction(crossing, reservation: reservation))
        #expect(corrected.x >= 1440)
        #expect(corrected.width == crossing.width)
    }

    @Test func perpendicularStripsCannotPushACrossingWindowOffTheDesktop() throws {
        let home = SurfaceRect(width: 1000, height: 800)
        let right = SurfaceRect(x: 1000, width: 1000, height: 800)
        let below = SurfaceRect(y: 800, width: 1000, height: 800)
        let cases: [(SurfaceRect, SurfaceRect, SurfaceRect, SurfaceRect)] = [
            (right, .init(x: 1000, y: 200, width: 1000, height: 600),
             .init(x: 700, width: 400, height: 100), .init(x: 600, width: 400, height: 100)),
            (right, .init(x: 1000, width: 1000, height: 600),
             .init(x: 700, y: 700, width: 400, height: 100), .init(x: 600, y: 700, width: 400, height: 100)),
            (below, .init(x: 200, y: 800, width: 800, height: 800),
             .init(y: 500, width: 100, height: 400), .init(y: 400, width: 100, height: 400)),
            (below, .init(y: 800, width: 800, height: 800),
             .init(x: 900, y: 500, width: 100, height: 400), .init(x: 900, y: 400, width: 100, height: 400))
        ]
        for (other, ordinary, crossing, expected) in cases {
            let reservation = PublicBoundaryReservation(displayID: "next", screen: other, usable: other, ordinary: ordinary)
            let moved = try #require(try PublicBoundaryPolicy.correction(crossing, reservations: [reservation],
                                                                        visibleAreas: [home, other]))
            #expect(moved == expected)
            #expect(try PublicBoundaryPolicy.correction(moved, reservation: reservation) == nil)
        }
    }

    @Test func crossingCorrectionCannotReenterAPreviouslyClearedStripOrLoseTheTitleBar() throws {
        let left = SurfaceRect(width: 1000, height: 800)
        let right = SurfaceRect(x: 1000, width: 1000, height: 800)
        let home = PublicBoundaryReservation(displayID: "home", screen: left, usable: left,
            ordinary: .init(x: 200, width: 800, height: 800))
        let next = PublicBoundaryReservation(displayID: "next", screen: right, usable: right,
            ordinary: .init(x: 1000, y: 200, width: 1000, height: 600))
        let wide = SurfaceRect(x: 280, width: 900, height: 100)
        for reservations in [[home, next], [next, home]] {
            let moved = try #require(try PublicBoundaryPolicy.correction(wide, reservations: reservations,
                minimum: .init(width: 850, height: 50)))
            #expect(moved == SurfaceRect(x: 280, y: 200, width: 900, height: 100))
            #expect(try PublicBoundaryPolicy.correction(moved, reservations: reservations) == nil)
            let large = SurfaceRect(x: 280, width: 900, height: 750)
            let fitted = try #require(try PublicBoundaryPolicy.correction(large, reservations: reservations))
            #expect(fitted == SurfaceRect(x: 200, width: 800, height: 750))
            #expect(throws: WorkspaceFailure.minimumSize) {
                try PublicBoundaryPolicy.correction(large, reservations: reservations, minimum: .init(width: 850, height: 50))
            }
        }
        // An unreserved screen (floating panel) still owns its user's window.
        let upper = SurfaceRect(y: -500, width: 1000, height: 500)
        let tall = SurfaceRect(x: 30, y: -400, width: 100, height: 620)
        let visible = try #require(try PublicBoundaryPolicy.correction(tall, reservations: [home], visibleAreas: [left, upper]))
        #expect(visible == SurfaceRect(x: 200, y: -400, width: 100, height: 620))
    }

    @Test func aPartlyVisibleWindowIsNotPushedOntoADisconnectedMonitor() throws {
        let main = SurfaceRect(width: 1000, height: 800)
        let right = SurfaceRect(x: 1000, width: 1000, height: 800)
        let boundary = PublicBoundaryReservation(displayID: "main", screen: main, usable: main,
            ordinary: .init(width: 750, height: 800))
        // 150 points of title bar are still visible on the reserved strip,
        // but the centre is 100 points beyond the surviving screen.
        let original = SurfaceRect(x: 850, y: 100, width: 500, height: 400)
        let safe = SurfaceRect(x: 250, y: 100, width: 500, height: 400)
        let onRight = SurfaceRect(x: 1000, y: 100, width: 500, height: 400)
        let minimum = SurfaceRect(width: 200, height: 100)
        #expect(try PublicBoundaryPolicy.correction(original, reservations: [boundary],
            visibleAreas: [main]) == safe)
        #expect(try PublicBoundaryPolicy.correction(safe, reservations: [boundary],
            visibleAreas: [main]) == nil)
        var record = PublicBoundaryRecord(pid: 42, launch: 12, window: 7, bundle: "test.app",
            original: original, applied: onRight)
        record.prepareRecovery(from: onRight, to: safe)
        let reopened = try JSONDecoder().decode(PublicBoundaryRecord.self, from: JSONEncoder().encode(record))
        #expect(try PublicBoundaryPolicy.adjustment(onRight, record: reopened,
            reservations: [boundary], minimum: minimum, visibleAreas: [main]) == safe)
        #expect(try PublicBoundaryPolicy.adjustment(safe, record: reopened,
            reservations: [boundary], minimum: minimum, visibleAreas: [main]) == nil)
        for screens in [[main, right], [right, main]] {
            #expect(try PublicBoundaryPolicy.adjustment(safe, record: reopened,
                reservations: [boundary], minimum: minimum, visibleAreas: screens) == onRight)
        }
        // A gap can also leave the centre on neither display. Prefer the
        // larger visible share, breaking ties consistently in both orders.
        let offset = SurfaceRect(x: 1200, width: 1000, height: 800)
        let mostlyRight = SurfaceRect(x: 880, y: 100, width: 500, height: 400)
        for screens in [[main, offset], [offset, main]] {
            #expect(try PublicBoundaryPolicy.correction(original, reservations: [boundary],
                visibleAreas: screens) == safe)
            #expect(try PublicBoundaryPolicy.correction(mostlyRight, reservations: [boundary],
                visibleAreas: screens) == SurfaceRect(x: 1200, y: 100, width: 500, height: 400))
        }
    }

    @Test func aSidewaysCorrectionCannotStrandTheTitleBarInAGapAboveTheDisplay() throws {
        let main = SurfaceRect(width: 1000, height: 800)
        let upperRight = SurfaceRect(x: 800, y: -800, width: 1000, height: 800)
        let boundary = PublicBoundaryReservation(displayID: "main", screen: main, usable: main,
            ordinary: .init(width: 750, height: 800))
        let original = SurfaceRect(x: 700, y: -150, width: 300, height: 600)
        for screens in [[main, upperRight], [upperRight, main]] {
            let corrected = try #require(try PublicBoundaryPolicy.correction(original,
                reservations: [boundary], visibleAreas: screens))
            #expect(corrected == SurfaceRect(x: 450, y: 0, width: 300, height: 600))
            #expect(PublicBoundaryPolicy.recoveryTarget(corrected, visibleAreas: screens) == corrected)
            #expect(!boundary.overlapsReservedStrip(corrected))
        }
    }

    @Test func disconnectedDisplayIsNotUsedAsRecoveryDestination() throws {
        let offscreen = SurfaceRect(x: -2000, y: 20, width: 900, height: 600)
        let visible = SurfaceRect(x: 0, y: 30, width: 1440, height: 840)
        let rescued = try #require(PublicBoundaryPolicy.recoveryTarget(offscreen, visibleAreas: [visible]))
        #expect(rescued.x >= visible.x && rescued.y >= visible.y)
        #expect(PublicBoundaryPolicy.recoveryTarget(visible, visibleAreas: [visible]) == visible)
    }

    @Test func aDisconnectedUpperScreenCannotLeaveOnlyTheBottomOfAWindowReachable() throws {
        let primary = SurfaceRect(x: 0, y: 25, width: 1440, height: 820)
        let secondary = SurfaceRect(x: 1440, y: 25, width: 1200, height: 900)
        let upper = SurfaceRect(x: 1440, y: -900, width: 1200, height: 900)
        let original = SurfaceRect(x: 1560, y: -440, width: 900, height: 610)
        let safe = SurfaceRect(x: 1560, y: 25, width: 900, height: 610)
        #expect(PublicBoundaryPolicy.recoveryTarget(original, visibleAreas: [upper, secondary]) == original)
        let record = PublicBoundaryRecord(pid: 42, launch: 12, window: 10, bundle: "test.app",
            original: original, applied: .init(x: 1560, y: -440, width: 820, height: 610))
        let sample = PublicBoundaryRecoverySample(pid: 42, launch: 12, window: 10, frame: original)
        for screens in [[primary, secondary], [secondary, primary]] {
            #expect(PublicBoundaryPolicy.recoveryTarget(original, visibleAreas: screens) == safe)
            #expect(!PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: sample, after: sample,
                visibleAreas: screens, ordinaryConfirmed: true))
            #expect(try PublicBoundaryPolicy.adjustment(record.applied, record: record,
                reservations: [], minimum: .init(width: 100, height: 50), visibleAreas: screens) == safe)
        }
        #expect(PublicBoundaryPolicy.recoveryTarget(original, visibleAreas: []) == nil)
    }

    @Test func recoveryDoesNotOverwriteALaterUserMove() {
        let original = SurfaceRect(x: 0, y: 0, width: 1200, height: 800)
        let adjusted = SurfaceRect(x: 0, y: 30, width: 1000, height: 770)
        let record = PublicBoundaryRecord(pid: 100, launch: 1, window: 22, bundle: "test.app", original: original, applied: adjusted)
        #expect(record.valid)
        #expect(record.owns(adjusted))
        #expect(!record.owns(.init(x: 200, y: 130, width: 800, height: 600)))
        #expect(record.id != PublicBoundaryRecord(pid: 100, launch: 2, window: 22, bundle: "test.app", original: original, applied: adjusted).id)
    }
}
