import Foundation
import NearpaneCore
import Testing

struct DesktopFullscreenObservationTests {
    let fixture = NativeDesktopPreviewTests()

    func window(full: Bool?, number: UInt32 = 7, axNumber: UInt32? = 7, z: Int = 0,
                frame: SurfaceRect? = nil, axFrame: SurfaceRect? = nil,
                confidence: IdentityConfidence = .geometryOnly) -> WindowObservation {
        let display = fixture.portrait
        let bounds = frame ?? display.frame
        let metadata = ObservedWindowMetadata(number: number, pid: 120, launchMicroseconds: 995,
            element: UUID(), globalFrame: bounds, frontToBack: z, minimized: false, fullScreen: full,
            axFrame: axFrame ?? bounds, isOnscreen: true, axStandardWindowNumber: axNumber)
        return .init(id: "sample-\(number)", displayID: display.id,
            bounds: .init(x: bounds.x - display.frame.x, y: bounds.y - display.frame.y, width: bounds.width, height: bounds.height),
            membership: .unknown, confidence: confidence, metadata: metadata)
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

    @Test func missingAttributesRebuiltIdentityThumbnailAndIncompleteDisplayCannotOpenTools() {
        let thumbnail = SurfaceRect(x: -64, y: 602, width: 49, height: 76)
        let cases = [window(full: nil), window(full: true, axNumber: nil), window(full: true, axNumber: 55),
                     window(full: true, confidence: .ambiguous),
                     window(full: true, frame: thumbnail, axFrame: .init(x: -681, y: 64, width: 562, height: 422)),
                     window(full: true, frame: .init(x: -200, y: 0, width: 400, height: 640))]
        for candidate in cases { #expect(observe(fixture.sample([candidate])) == .unknown) }
        let foremost = window(full: true)
        let other = window(full: true, number: 9, axNumber: 9, z: 2)
        #expect(observe(fixture.sample([foremost, other])) == .unknown)
        #expect(observe(fixture.sample([window(full: false), other])) == .unknown)
        #expect(observe(fixture.sample([])) == .unknown)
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

        // Old readers and unproved geometry keep their existing unknown result.
        snapshot.windows[0].metadata?.fullscreenToolbarOwner = nil
        let legacy = try JSONDecoder().decode(DesktopSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(observe(legacy) == .unknown)
    }

    @Test func toolbarReceiptCannotAuthorizeAnotherOwnerGenerationWindowDisplayOrOrdinarySurface() throws {
        let main = window(full: true, z: 1)
        let element = try #require(main.metadata?.element)
        let owner = ManagedWindowID(pid: 120, launch: 995, number: 7, element: element)
        let incorrect = [toolbar(owner: nil), toolbar(owner: owner, pid: 121), toolbar(owner: owner, launch: 996),
            toolbar(owner: .init(pid: 120, launch: 995, number: 9, element: element)),
            toolbar(owner: .init(pid: 120, launch: 995, number: 7, element: UUID())),
            toolbar(owner: owner, display: fixture.landscape.id),
            toolbar(owner: owner, frame: .init(x: -810, y: 20, width: 800, height: 52))]
        for chrome in incorrect { #expect(observe(fixture.sample([chrome, main])) == .unknown) }
        var standard = window(full: false, number: 8, axNumber: 8)
        standard.metadata?.fullscreenToolbarOwner = owner
        #expect(observe(fixture.sample([standard, main])) == .unknown)
        #expect(observe(fixture.sample([toolbar(owner: owner), window(full: false, z: 1)])) == .unknown)
        let second = window(full: true, number: 9, axNumber: 9, z: 2)
        #expect(observe(fixture.sample([toolbar(owner: owner), main, second])) == .unknown)
    }

    @Test func matchingSmallFramesAndAnAXFullscreenFlagCannotExposeToolsOnTheDesktop() throws {
        let thumbnail = SurfaceRect(x: -64, y: 602, width: 49, height: 76)
        for stageManager in [true, false] {
            let small = fixture.sample([window(full: true, frame: thumbnail)], stageManager: stageManager)
            #expect(observe(small) == .unknown)
        }
        let usable = SurfaceRect(x: -800, y: 20, width: 800, height: 1260)
        let full = window(full: true, frame: usable)
        guard case .native = observe(fixture.sample([full], stageManager: true)) else {
            Issue.record("A corroborated fullscreen surface covering the usable display should be admitted")
            return
        }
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
            #expect(observe(snapshot) == .unknown)
        }
        snapshot.native = .init(population: .workWindows, accessibility: .available, spaces: .observed,
            rows: [], windowLimitReached: true, beganUptime: 40, endedUptime: 41)
        #expect(observe(snapshot) == .unknown)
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
