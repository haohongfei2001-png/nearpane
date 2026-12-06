import Testing
@testable import NearpaneCore

struct PublicBoundaryPresentationTests {
    private let screen = ScreenGeometry(id: "main", frame: .init(width: 1440, height: 900),
        visibleFrame: .init(x: 0, y: 30, width: 1440, height: 840))

    @Test(arguments: SurfaceEdge.allCases)
    func inwardPresentationExpandsTheCorrectEdgeAndClearingRestoresConfiguration(_ edge: SurfaceEdge) throws {
        var configuration = HostConfiguration()
        configuration.edge = edge
        let original = configuration
        let baseline = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen])
        let frame: SurfaceRect, expected: SurfaceRect
        switch edge {
        case .left:
            frame = .init(x: 100, y: 250, width: 240, height: 300)
            expected = .init(x: 340, y: 30, width: 1100, height: 840)
        case .right:
            frame = .init(x: 1070, y: 250, width: 240, height: 300)
            expected = .init(x: 0, y: 30, width: 1070, height: 840)
        case .top:
            frame = .init(x: 250, y: 500, width: 480, height: 180)
            expected = .init(x: 0, y: 400, width: 1440, height: 470)
        case .bottom:
            frame = .init(x: 250, y: 140, width: 480, height: 180)
            expected = .init(x: 0, y: 30, width: 1440, height: 550)
        }
        let reservations = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen],
            presentationFrames: [screen.id: frame])
        let expanded = try #require(reservations.first)
        #expect(expanded.ordinary == expected)
        #expect(try PublicBoundaryPolicy.correction(expanded.usable, reservations: reservations) == expected)
        #expect(expanded.ordinary.geometry.intersection(baseline[0].ordinary.geometry) == expanded.ordinary.geometry)
        #expect(configuration == original)
        #expect(try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen],
            presentationFrames: [:]) == baseline)
    }

    @Test(arguments: SurfaceEdge.allCases)
    func aShortRailNeverShrinksTheConfiguredReservation(_ edge: SurfaceEdge) throws {
        var configuration = HostConfiguration()
        configuration.edge = edge
        let baseline = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen])
        let rail: SurfaceRect
        switch edge {
        case .left: rail = .init(x: 6, y: 400, width: 44, height: 132)
        case .right: rail = .init(x: 1390, y: 400, width: 44, height: 132)
        case .top: rail = .init(x: 500, y: 820, width: 132, height: 44)
        case .bottom: rail = .init(x: 500, y: 36, width: 132, height: 44)
        }
        #expect(try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen],
            presentationFrames: [screen.id: rail]) == baseline)
    }

    @Test func secondaryDisplayUsesTheMenuBarOriginAndFloatingStillReservesNothing() throws {
        let upperLeft = ScreenGeometry(id: "upper-left", frame: .init(x: -1600, y: 900, width: 1600, height: 1000),
            visibleFrame: .init(x: -1600, y: 930, width: 1600, height: 940))
        var configuration = HostConfiguration()
        var settings = DisplaySettings()
        settings.edge = .bottom
        settings.placement = .docked
        configuration.displays[upperLeft.id] = settings
        let screens = [screen, upperLeft]
        let baseline = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: screens)
        let frames = [upperLeft.id: SurfaceRect(x: -1200, y: 1100, width: 700, height: 180)]
        let expanded = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: screens,
            presentationFrames: frames)
        #expect(expanded.first(where: { $0.displayID == screen.id }) == baseline.first(where: { $0.displayID == screen.id }))
        let secondary = try #require(expanded.first(where: { $0.displayID == upperLeft.id }))
        #expect(secondary.usable == .init(x: -1600, y: -970, width: 1600, height: 940))
        #expect(secondary.ordinary == .init(x: -1600, y: -970, width: 1600, height: 590))

        configuration.displays[upperLeft.id]?.placement = .floating
        let floating = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: screens,
            presentationFrames: frames)
        #expect(floating.map(\.displayID) == [screen.id])
        #expect(try floating == PublicBoundaryPolicy.reservations(configuration: configuration, screens: screens))
    }
}
