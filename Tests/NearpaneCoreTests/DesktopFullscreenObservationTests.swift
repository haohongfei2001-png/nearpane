import Foundation
import NearpaneCore
import Testing

struct DesktopFullscreenObservationTests {
    let fixture = NativeDesktopPreviewTests()

    func window(full: Bool?, number: UInt32 = 7, axNumber: UInt32? = 7, z: Int = 0,
                frame: SurfaceRect? = nil, axFrame: SurfaceRect? = nil,
                confidence: IdentityConfidence = .geometryOnly, element: UUID = UUID(),
                display selected: DisplayObservation? = nil, onScreen: Bool? = true,
                active: Bool? = nil) -> WindowObservation {
        let display = selected ?? fixture.portrait
        let bounds = frame ?? display.frame
        let metadata = ObservedWindowMetadata(number: number, pid: 120, launchMicroseconds: 995,
            element: element, globalFrame: bounds, frontToBack: z, minimized: false, fullScreen: full,
            axFrame: axFrame ?? bounds, isOnscreen: onScreen, axStandardWindowNumber: axNumber, onActiveDesktop: active)
        return .init(id: "sample-\(number)", displayID: display.id,
            bounds: .init(x: bounds.x - display.frame.x, y: bounds.y - display.frame.y, width: bounds.width, height: bounds.height),
            membership: .unknown, confidence: confidence, metadata: metadata)
    }

    @Test func currentFullscreenSpaceWithLateAXSuppressesOnlyItsOwnOrdinaryPanel() {
        var snapshot = fixture.sample([window(full: false)])
        let ordinary = snapshot.scopes
        let id = fixture.portrait.id
        snapshot.scopes = ordinary.map { scope in
            guard scope.displayID == id else { return scope }
            return .init(id: scope.id, displayID: id, records: [.init(id: scope.records[0].id, isCurrent: true, fullscreenUUID: UUID())])
        }
        #expect(snapshot.presentationDemand(for: id, now: fixture.date, uptime: 42).blocked)
        #expect(observe(snapshot) == .unknown)
        #expect(!snapshot.presentationDemand(for: fixture.landscape.id, now: fixture.date, uptime: 42).blocked)
        snapshot.scopes = ordinary
        #expect(!snapshot.presentationDemand(for: id, now: fixture.date, uptime: 42).blocked)
    }

    func observe(_ snapshot: DesktopSnapshot, display: String = "portrait") -> DesktopFullscreenObservation {
        snapshot.fullscreenObservation(for: display, now: fixture.date, uptime: 42)
    }

    @Test func independentAXFlagDistinguishesFillFromFullscreenEvenWithoutTitlesOrSpaceInventory() throws {
        let plain = fixture.sample([window(full: false)])
        #expect(observe(plain) == .ordinary(workspace: nil))
        let full = window(full: true)
        var snapshot = fixture.sample([full])
        snapshot.scopes = []
        snapshot.native?.spaces = .disabled
        let token = try #require(full.metadata?.element)
        #expect(observe(snapshot) == .native(window: .init(pid: 120, launch: 995, number: 7, element: token)))
        #expect(ManagedWindowID(full) == nil) // the presentation observation did not admit a WorkRect write
        #expect(observe(snapshot, display: fixture.landscape.id) == .unknown)
        let reported = fixture.sample([window(full: false)], rows: [fixture.proof])
        #expect(observe(reported) == .ordinary(workspace: reported.workspaceID(display: "portrait", record: "9")))
    }

    @Test func missingAttributesRebuiltIdentityThumbnailAndCrossDisplayFrameCannotOpenTools() throws {
        let thumbnail = SurfaceRect(x: -64, y: 602, width: 49, height: 76)
        let cases = [window(full: nil), window(full: true, axNumber: nil), window(full: true, axNumber: 55),
                     window(full: true, confidence: .ambiguous),
                     window(full: true, frame: thumbnail, axFrame: .init(x: -681, y: 64, width: 562, height: 422)),
                     window(full: true, frame: .init(x: -200, y: 0, width: 400, height: 640))]
        for candidate in cases { #expect(observe(fixture.sample([candidate])) == .unknown) }
        let foremost = window(full: true)
        let other = window(full: true, number: 9, axNumber: 9, z: 2)
        let owner = ManagedWindowID(pid: 120, launch: 995, number: 7,
                                    element: try #require(foremost.metadata?.element))
        #expect(observe(fixture.sample([foremost, other])) == .native(window: owner))
        #expect(observe(fixture.sample([window(full: false), other])) == .unknown)
        #expect(observe(fixture.sample([])) == .unknown)
    }

    @Test func multipleNativeWindowsKeepAStableAnchorWithoutInferringModeFromTheirLayout() throws {
        let left = window(full: true, frame: .init(x: -800, y: 0, width: 394, height: 1280))
        let right = window(full: true, number: 9, axNumber: 9, z: 1,
                           frame: .init(x: -394, y: 0, width: 394, height: 1280))
        let element = try #require(left.metadata?.element)
        let anchor = ManagedWindowID(pid: 120, launch: 995, number: 7, element: element)
        let together = fixture.sample([left, right])
        #expect(observe(together) == .native(window: anchor))
        #expect(ManagedWindowID(left) == nil && ManagedWindowID(right) == nil)
        let otherFocused = fixture.sample([
            window(full: true, z: 1, frame: left.metadata?.globalFrame, element: element),
            window(full: true, number: 9, axNumber: 9, z: 0, frame: right.metadata?.globalFrame,
                   element: try #require(right.metadata?.element))
        ])
        #expect(observe(otherFocused) == .native(window: anchor))
        // A lone positively identified native window does not become ordinary
        // merely because its content occupies only part of the display. System
        // overview visibility is handled separately by DisplayPanels.
        #expect(observe(fixture.sample([left])) == .native(window: anchor))
        for flag in [false, nil] as [Bool?] {
            var companion = together
            companion.windows[1].metadata?.fullScreen = flag
            #expect(observe(companion) == .native(window: anchor))
        }
        let separated = window(full: true, number: 9, axNumber: 9, z: 1,
                               frame: .init(x: -300, y: 0, width: 300, height: 1280))
        #expect(observe(fixture.sample([left, separated])) == .native(window: anchor))
        let overlap = window(full: true, number: 9, axNumber: 9, z: 1,
                             frame: .init(x: -500, y: 0, width: 500, height: 1280))
        #expect(observe(fixture.sample([left, overlap])) == .native(window: anchor))
        let third = window(full: true, number: 10, axNumber: 10, z: 2)
        #expect(observe(fixture.sample([left, right, third])) == .native(window: anchor))
        let unidentified = window(full: true, number: 9, axNumber: nil, z: 1)
        #expect(observe(fixture.sample([left, unidentified])) == .native(window: anchor))
    }

    func toolbar(owner: ManagedWindowID?, pid: Int32 = 120, launch: UInt64 = 995,
                 display: String = "portrait", frame: SurfaceRect? = nil, number: UInt32 = 8) -> WindowObservation {
        let parent = fixture.portrait.frame
        let rect = frame ?? SurfaceRect(x: parent.x, y: parent.y + 20, width: parent.width, height: 52)
        return .init(id: "toolbar-\(number)", displayID: display,
            bounds: .init(x: rect.x - parent.x, y: rect.y - parent.y, width: rect.width, height: rect.height),
            membership: .unknown, confidence: .unknown,
            metadata: .init(number: number, pid: pid, launchMicroseconds: launch, element: nil,
                globalFrame: rect, frontToBack: 0, minimized: nil, fullScreen: nil, isOnscreen: true,
                onActiveDesktop: true, fullscreenToolbarOwner: owner))
    }

    @Test func explicitlyOwnedNativeToolbarDoesNotHideItsFullscreenBoardOrGrantManagement() throws {
        let main = window(full: true, z: 1)
        let element = try #require(main.metadata?.element)
        let owner = ManagedWindowID(pid: 120, launch: 995, number: 7, element: element)
        let chrome = toolbar(owner: owner)
        var snapshot = fixture.sample([chrome, main]); snapshot.scopes = []; snapshot.native?.spaces = .disabled
        #expect(snapshot.isStructurallyValid)
        #expect(observe(snapshot) == .native(window: owner))
        #expect(snapshot.windows.count == 2 && snapshot.native?.rows.isEmpty == true)
        #expect(ManagedWindowID(chrome) == nil && !chrome.canWitnessCurrentSpace)
        #expect(!snapshot.capabilities.spaceSwitching && !snapshot.capabilities.windowActivation)
        let decoded = try JSONDecoder().decode(DesktopSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(observe(decoded) == .native(window: owner))

        // A toolbar's optional diagnostic receipt is not an extra permission
        // for the already identified native fullscreen owner's tool surface.
        snapshot.windows[0].metadata?.fullscreenToolbarOwner = nil
        let legacy = try JSONDecoder().decode(DesktopSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(observe(legacy) == .native(window: owner))
    }

    @Test func toolbarReceiptsCannotGrantWindowAuthorityAndDoNotWithdrawAnIdentifiedFullscreenSurface() throws {
        let main = window(full: true, z: 1)
        let element = try #require(main.metadata?.element)
        let owner = ManagedWindowID(pid: 120, launch: 995, number: 7, element: element)
        let incorrect = [toolbar(owner: nil), toolbar(owner: owner, pid: 121), toolbar(owner: owner, launch: 996),
            toolbar(owner: .init(pid: 120, launch: 995, number: 9, element: element)),
            toolbar(owner: .init(pid: 120, launch: 995, number: 7, element: UUID())),
            toolbar(owner: owner, display: fixture.landscape.id),
            toolbar(owner: owner, frame: .init(x: -810, y: 20, width: 800, height: 52))]
        for (index, chrome) in incorrect.enumerated() {
            // Missing optional evidence is fine; contradictory evidence still
            // makes the reader payload malformed and must not be accepted.
            #expect(observe(fixture.sample([chrome, main])) == (index == 0 ? .native(window: owner) : .unknown))
            #expect(ManagedWindowID(chrome) == nil)
        }
        var standard = window(full: false, number: 8, axNumber: 8)
        standard.metadata?.fullscreenToolbarOwner = owner
        #expect(observe(fixture.sample([standard, main])) == .unknown)
        #expect(observe(fixture.sample([toolbar(owner: owner), window(full: false, z: 1)])) == .unknown)
        #expect(observe(fixture.sample([toolbar(owner: nil), window(full: false, z: 1)])) == .ordinary(workspace: nil))
        let second = window(full: true, number: 9, axNumber: 9, z: 2)
        #expect(observe(fixture.sample([toolbar(owner: owner), main, second])) == .native(window: owner))
    }

    @Test func positiveNativeModeDoesNotRequireFullDisplayContentBounds() throws {
        let content = SurfaceRect(x: -720, y: 88, width: 720, height: 1192)
        for stageManager in [true, false] {
            let known = window(full: true, frame: content)
            let identity = ManagedWindowID(pid: 120, launch: 995, number: 7,
                                           element: try #require(known.metadata?.element))
            #expect(observe(fixture.sample([known], stageManager: stageManager)) == .native(window: identity))
            #expect(observe(fixture.sample([window(full: true, frame: content, onScreen: false)],
                                          stageManager: stageManager)) == .unknown)
            #expect(observe(fixture.sample([window(full: true, frame: content, active: false)],
                                          stageManager: stageManager)) == .unknown)
        }
        let usable = SurfaceRect(x: -800, y: 20, width: 800, height: 1260)
        let full = window(full: true, frame: usable)
        guard case .native = observe(fixture.sample([full], stageManager: true)) else {
            Issue.record("A corroborated fullscreen surface covering the usable display should be admitted")
            return
        }
    }

    @Test func actualBrowserNativeContentFrameAndOrdinaryMaximizedWindowHaveDifferentModes() throws {
        // Raw b8b24d63 cloud observation: the browser's own native-fullscreen
        // window has identical AX/CG bounds [0,88,1024,680] on a 1024x768 screen.
        let display = DisplayObservation(id: "actual-browser-display", frame: .init(width: 1024, height: 768),
            rotationDegrees: 0, backingScale: 1, usable: .init(y: 31, width: 1024, height: 674))
        let content = SurfaceRect(x: 0, y: 88, width: 1024, height: 680)
        func sample(_ items: WindowObservation...) -> DesktopSnapshot {
            var snapshot = fixture.sample(items)
            snapshot.displays = [display]; snapshot.scopes = []; snapshot.native?.spaces = .disabled
            return snapshot
        }
        let full = window(full: true, frame: content, display: display)
        let owner = ManagedWindowID(pid: 120, launch: 995, number: 7,
                                    element: try #require(full.metadata?.element))
        let native = sample(full)
        #expect(native.isStructurallyValid)
        #expect(observe(native, display: display.id) == .native(window: owner))
        #expect(ManagedWindowID(full) == nil)
        let companion = window(full: true, number: 9, axNumber: 9, z: 1,
            frame: .init(x: 512, y: 88, width: 512, height: 680), display: display)
        #expect(observe(sample(full, companion), display: display.id) == .native(window: owner))
        #expect(observe(sample(window(full: false, frame: content, display: display)), display: display.id) == .ordinary(workspace: nil))
        #expect(observe(sample(window(full: false, frame: display.frame, display: display)), display: display.id) == .ordinary(workspace: nil))
        #expect(observe(sample(window(full: nil, frame: content, display: display)), display: display.id) == .unknown)
    }

    @Test func ordinaryReturnWithStageManagerPeripheralSurfacesKeepsUnknownWorkWindowsConservative() throws {
        let display = DisplayObservation(id: "desktop", frame: .init(width: 1920, height: 1080),
            rotationDegrees: 0, backingScale: 2, usable: .init(y: 30, width: 1920, height: 1050))
        let frame = SurfaceRect(x: 140, y: 173, width: 980, height: 752), token = UUID()
        func ordinary(z: Int = 0) -> WindowObservation {
            .init(id: "ordinary-music", displayID: display.id, bounds: frame,
                membership: .unknown, confidence: .corroboratedMetadata,
                metadata: .init(number: 131928, pid: 71702, launchMicroseconds: 995, element: token,
                    globalFrame: frame, frontToBack: z, minimized: false, fullScreen: false,
                    axFrame: frame, isOnscreen: true, axStandardWindowNumber: 131928, onActiveDesktop: true))
        }
        let main = ordinary()
        // Exact shapes from the installed 5a70 reader's post-fullscreen sample.
        let shapes: [SurfaceRect] = [
            .init(x: 1792, y: 114, width: 112, height: 163), .init(x: 1761, y: 285, width: 143, height: 170),
            .init(x: 1692, y: 512, width: 7, height: 4), .init(x: 1692, y: 509, width: 108, height: 127),
            .init(x: 1751, y: 475, width: 154, height: 144), .init(x: 1821, y: 657, width: 84, height: 149),
            .init(x: 1742, y: 805, width: 146, height: 191), .init(x: 1757, y: 805, width: 148, height: 191)
        ]
        func surface(_ shape: SurfaceRect, index: Int = 0, z: Int = 1) -> WindowObservation {
            .init(id: "surface-\(index)", displayID: display.id, bounds: shape,
                membership: .unknown, confidence: .unknown,
                metadata: .init(number: UInt32(index + 100), pid: 300, launchMicroseconds: 996, element: nil,
                    globalFrame: shape, frontToBack: z, minimized: nil, fullScreen: nil,
                    isOnscreen: true, onActiveDesktop: true))
        }
        let peripheral = shapes.enumerated().map { surface($0.element, index: $0.offset, z: $0.offset + 1) }
        func snapshot(_ windows: [WindowObservation], stage: Bool = true) -> DesktopSnapshot {
            let request = DesktopReadRequest(session: UUID(), revision: 2, parentPID: 101,
                fixtureWindows: nil, anchors: [], experimentalSpaces: false)
            return .observed(request, from: fixture.date, to: fixture.date, build: "fixture", topology: "one",
                consistent: true, separateSpaces: true, displays: [display], scopes: [], windows: windows,
                evidence: .init(population: .workWindows, accessibility: .available, spaces: .disabled,
                    rows: [], windowLimitReached: false, beganUptime: 40, endedUptime: 41, stageManagerEnabled: stage))
        }
        let sample = snapshot([main] + peripheral)
        let returned = observe(sample, display: display.id)
        #expect(sample.isStructurallyValid && returned == .ordinary(workspace: nil))
        #expect(sample.windows == [main] + peripheral)
        #expect(peripheral.allSatisfy { ManagedWindowID($0) == nil && !$0.canWitnessCurrentSpace })
        #expect(!sample.capabilities.spaceSwitching && !sample.capabilities.windowActivation)
        var transition = FullscreenTransitionCoordinator()
        transition.observe(.init(session: sample.sessionID, revision: 1, validUntil: 52,
            observation: .native(window: .init(pid: 71702, launch: 995, number: 131928, element: token))), uptime: 40)
        transition.observe(.init(session: sample.sessionID, revision: 2, validUntil: 52, observation: returned), uptime: 42)
        #expect(transition.phase == .ordinary && transition.returnEvidence == .unconfirmedSource)

        #expect(observe(snapshot([main] + peripheral, stage: false), display: display.id) == .ordinary(workspace: nil))
        for bounds in [display.frame, SurfaceRect(x: 1200, y: 400, width: 180, height: 160)] {
            #expect(observe(snapshot([main, surface(bounds)]), display: display.id) == .ordinary(workspace: nil))
        }
        #expect(observe(snapshot([ordinary(z: 1), surface(shapes[0], z: 0)]), display: display.id) == .unknown)
    }

    @Test func invalidatedPermissionAndLateOrTransientReadCannotAuthorizeAnOverlay() {
        let full = window(full: true)
        var snapshot = fixture.sample([full])
        snapshot.freshness = .transient
        #expect(observe(snapshot) == .unknown)
        snapshot.freshness = .fresh
        #expect(snapshot.fullscreenObservation(for: "portrait", now: fixture.date, uptime: 54) == .unknown)
        for status in [AXReadStatus.partial, .denied] {
            snapshot.native = .init(population: .workWindows, accessibility: status, spaces: .observed,
                rows: [], windowLimitReached: false, beganUptime: 40, endedUptime: 41)
            if status == .denied { #expect(observe(snapshot) == .unknown) }
            else if case .native = observe(snapshot) {} else { Issue.record("An unrelated AX failure must not withdraw identified fullscreen tools") }
        }
        snapshot.native = .init(population: .workWindows, accessibility: .available, spaces: .observed,
            rows: [], windowLimitReached: true, beganUptime: 40, endedUptime: 41)
        if case .native = observe(snapshot) {} else { Issue.record("The roster size cannot revoke an identified fullscreen surface") }
    }

    @Test func completeEmptyPresentationReceiptReturnsFromFullscreenWithoutNamingAnySpace() throws {
        var snapshot = fixture.sample([])
        snapshot.scopes = []
        snapshot.native = .init(population: .workWindows, accessibility: .available, spaces: .disabled,
            rows: [], windowLimitReached: false, beganUptime: 40, endedUptime: 41,
            emptyDesktopDisplayIDs: [fixture.portrait.id])
        #expect(snapshot.isStructurallyValid)
        #expect(observe(snapshot) == .ordinary(workspace: nil))
        #expect(observe(snapshot, display: fixture.landscape.id) == .unknown)
        #expect(snapshot.userSpaceSemantics == .unknown && snapshot.scopes.isEmpty && snapshot.native?.rows.isEmpty == true)
        #expect(!snapshot.capabilities.spaceSwitching && !snapshot.capabilities.windowActivation)

        var transition = FullscreenTransitionCoordinator()
        let native = ManagedWindowID(pid: 91, launch: 10, number: 7, element: UUID())
        transition.observe(.init(session: snapshot.sessionID, revision: 1, validUntil: 52,
                                 observation: .native(window: native)), uptime: 40)
        transition.clickStatusStrip()
        transition.observe(.init(session: snapshot.sessionID, revision: 2, validUntil: 52,
                                 observation: observe(snapshot)), uptime: 42)
        #expect(transition.phase == .ordinary && !transition.toolsOpen)
        #expect(transition.returnEvidence == .unconfirmedSource && transition.origin == nil)

        let encoded = try JSONEncoder().encode(snapshot)
        let restored = try JSONDecoder().decode(DesktopSnapshot.self, from: encoded)
        #expect(observe(restored) == .ordinary(workspace: nil))
        var legacy = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var evidence = try #require(legacy["native"] as? [String: Any])
        evidence.removeValue(forKey: "emptyDesktopDisplayIDs")
        legacy["native"] = evidence
        let old = try JSONDecoder().decode(DesktopSnapshot.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(old.isStructurallyValid && observe(old) == .unknown)
    }

    @Test func invalidEmptyReceiptCannotEraseUnknownWindowsOrBypassScopeAndFreshness() {
        func empty(population: DesktopReadPopulation = .workWindows, access: AXReadStatus = .available,
                   limited: Bool = false, catalog: Bool? = nil, ids: [String] = ["portrait"]) -> DesktopSnapshot {
            var result = fixture.sample([])
            result.scopes = []
            result.native = .init(population: population, accessibility: access, spaces: .disabled,
                rows: [], windowLimitReached: limited, beganUptime: 40, endedUptime: 41,
                catalogComplete: catalog, emptyDesktopDisplayIDs: ids)
            return result
        }
        for invalid in [empty(population: .markedFixture), empty(access: .partial), empty(access: .denied),
                        empty(limited: true), empty(catalog: true), empty(ids: ["missing"]),
                        empty(ids: ["portrait", "portrait"])] {
            #expect(!invalid.isStructurallyValid && observe(invalid) == .unknown)
        }
        var unknown = empty()
        unknown.windows = [window(full: nil)]
        #expect(!unknown.isStructurallyValid && observe(unknown) == .unknown)
        var moving = empty()
        moving.freshness = .transient
        #expect(!moving.isStructurallyValid && observe(moving) == .unknown)
        var conflictingInventory = empty()
        conflictingInventory.native?.spaces = .observed
        conflictingInventory.scopes = [.init(id: "scope", displayID: "portrait",
            records: [.init(id: "fullscreen", isCurrent: true, fullscreenUUID: UUID())])]
        #expect(!conflictingInventory.isStructurallyValid && observe(conflictingInventory) == .unknown)
        #expect(empty().fullscreenObservation(for: "portrait", now: fixture.date, uptime: 54) == .unknown)
    }
}
