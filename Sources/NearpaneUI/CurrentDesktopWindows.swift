import AppKit
import CReadOnlySpaces
import NearpaneCore
import NearpaneOrdinaryWindowRuntime
import OSLog

/// The publishing reader runs in a different task from the initial user action.
/// Carry only that action's cancellation across the boundary, never its authority.
final class InitialDirectoryReadCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}

/// One fast, metadata-only feed for all visible sidebar panels. The full reader
/// serves geometry and window management independently of the window switcher.
@MainActor @Observable final class CurrentDesktopWindows {
    typealias Read = NativeDesktopProvider.Read
    #if NEARPANE_P0_DIAGNOSTIC
    private let diagnosticLease = P0DiagnosticLease.installed()
    #endif
    private let read: Read
    private let sessionAvailable: @MainActor () -> Bool
    private let fingerprint: @Sendable () async -> Int?
    private let navigation: NativeSidebarNavigation
    private let session = UUID()
    @ObservationIgnored private var nativeRequestRevision: UInt64 = 0
    private(set) var revision: UInt64 = 0
    private(set) var snapshot: DesktopSnapshot?
    /// The latest normally completed read, independently of the UI publisher's turn.
    /// Bad results replace good ones; staged failures never grant management permission.
    @ObservationIgnored private(set) var managementSnapshot: DesktopSnapshot?
    @ObservationIgnored private var managementPendingReadID: UUID?
    @ObservationIgnored var makeIdleObserverReadContext: (@MainActor () -> IdleObserverReadContext?)?
    @ObservationIgnored var makeMinimizationObserverReadContext: (@MainActor (DesktopSnapshot) -> IdleObserverReadContext?)?
    @ObservationIgnored var makeManagementCaptureSuspension: (@MainActor () -> NativeSidebarNavigation.StageCaptureSuspension)?

    func suspendCapturesForManagement() -> NativeSidebarNavigation.StageCaptureSuspension? {
        if let makeManagementCaptureSuspension { return makeManagementCaptureSuspension() }
        return stageGallery?.suspendStageCaptures()
    }

    private func revokeManagementObservation() {
        directoryBoundary = nil
        discardForegroundDisplay()
        managementPendingReadID = nil
        managementSnapshot = nil
    }
    struct DepartingPictures {
        let snapshot: DesktopSnapshot
        let appearances: [DesktopWindowKey: UUID]
        let groups: [String: [NativeSpaceWindow: StageGroupDirectory.Group]]
        var cappedAppearance: UUID?

        mutating func retainAcrossCappedInventory(_ next: DesktopSnapshot) -> Bool {
            guard next.native?.windowLimitReached == true, snapshot.sessionID == next.sessionID,
                  snapshot.topologyConsistent, next.topologyConsistent,
                  snapshot.topologyFingerprint == next.topologyFingerprint, snapshot.separateSpaces == next.separateSpaces,
                  snapshot.native?.stageManagerEnabled == next.native?.stageManagerEnabled,
                  Set(snapshot.displays.map(\.id)) == Set(next.displays.map(\.id)) else { return false }
            let sameHomes = snapshot.displays.allSatisfy { display in
                func home(_ sample: DesktopSnapshot) -> SpaceRecord? {
                    let records = sample.scopes.filter { $0.displayID == display.id }.flatMap(\.records).filter(\.isCurrent)
                    return records.count == 1 ? records[0] : nil
                }
                guard let old = home(snapshot), let new = home(next), old.id == new.id,
                      old.ordinaryUUID != nil || old.fullscreenUUID != nil else { return false }
                return old.ordinaryUUID == new.ordinaryUUID && old.fullscreenUUID == new.fullscreenUUID
            }
            if sameHomes { cappedAppearance = UUID() }
            return sameHomes
        }
    }
    private(set) var departingPictures: DepartingPictures?

    private func holdDisplayedRoster() {
        guard departingPictures == nil, panelRequested, sessionAvailable(), let snapshot, snapshot.native?.windowLimitReached == false,
              snapshot.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) else { return }
        let groups = Dictionary(uniqueKeysWithValues: snapshot.displays.map { ($0.id, visibleGroups(in: snapshot, on: $0)) })
        departingPictures = DepartingPictures(snapshot: snapshot, appearances: lifetimes, groups: groups)
    }

    func pictureAppearance(of key: DesktopWindowKey) -> UUID? {
        if let departingPictures {
            guard let prior = departingPictures.appearances[key] else { return nil }
            return departingPictures.cappedAppearance ?? prior
        }
        return lifetimes[key]
    }
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var stageLifetimes = StageGroupWindowLifetimes()
    @ObservationIgnored private var lifetimes = [DesktopWindowKey: UUID]() {
        didSet { stageLifetimes.prune(lifetimes) }
    }
    @ObservationIgnored weak var boundSidebarPair: BoundSidebarPair?
    @ObservationIgnored private var sidebarWindows = NativeSidebarWindowHistory()
    private let readSidebarWindows: NativeSidebarWindowHistory.Read?
    @ObservationIgnored let windowAudit = NativeSidebarWindowAudit()
    @ObservationIgnored private var pendingAudit: NativeSidebarWindowAudit.Sample?
    let groups: StageGroupStore
    let stageEngine: StageWindowEngineHost
    @ObservationIgnored weak var stageGallery: DesktopWindowGallery?
    private(set) var groupIssue: String?
    @ObservationIgnored var splitPresentationChanged: (() -> Void)?
    private(set) var pairedDisplays = Set<String>()
    private(set) var splitPickerDisplays = Set<String>()
    @ObservationIgnored private var pickerCatalogs = [String: NativeSplitMembership.PickerCatalog]()
    var hasSplitPickerBaseline: Bool { !pickerCatalogs.isEmpty }
    @ObservationIgnored private var splitObservationAllowed = false
    @ObservationIgnored private var fullscreenHint = false
    @ObservationIgnored private var nativeFullscreenSeen = false
    @ObservationIgnored private var sampleNextSpace = false

    // A native fullscreen transition can withdraw every ordinary panel. Keep a
    // metadata-only lease long enough to recognize a pair without starting a capture.
    func configureSplitObservation(allowed: Bool, fullscreenHint: Bool) {
        guard allowed != splitObservationAllowed || fullscreenHint != self.fullscreenHint else { return }
        if allowed && !splitObservationAllowed { sampleNextSpace = true }
        splitObservationAllowed = allowed
        self.fullscreenHint = allowed && fullscreenHint
        if !allowed {
            sampleNextSpace = false
            nativeFullscreenSeen = false
            pickerCatalogs.removeAll()
            publishSplitPresentation([])
        }
        updateObservation()
    }

    private func publishSplitPresentation(_ displays: Set<String>, pickers: Set<String> = []) {
        guard displays != pairedDisplays || pickers != splitPickerDisplays else { return }
        splitPickerDisplays = pickers
        pairedDisplays = displays
        Task { [weak self] in self?.splitPresentationChanged?() }
    }

    private func sampleSplitPresentation(_ snapshot: DesktopSnapshot?) {
        guard splitObservationAllowed else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        let fresh = snapshot.flatMap { $0.nativeIsFresh(now: .now, uptime: uptime) ? $0 : nil }
        nativeFullscreenSeen = fresh?.scopes.contains { $0.records.contains { $0.isCurrent && $0.nativeKind == .fullscreen } } == true
        let pairs = fresh.map { value in
            Set(value.displays.compactMap { display in
                value.currentSplitView(on: display.id, now: .now, uptime: uptime) == nil ? nil : display.id
            })
        } ?? []
        if let fresh, fresh.isStructurallyValid, fresh.native?.spaces == .observed, fresh.native?.catalogComplete == true,
           fresh.native?.stageManagerEnabled == false {
            let pickers = observeSplitPickers(in: fresh)
            publishSplitPresentation(pairs, pickers: pickers)
        } else {
            // An unreadable publication is not a dismissal of a witnessed chooser.
            publishSplitPresentation(pairs, pickers: splitPickerDisplays)
        }
        sampleNextSpace = false
        if !observationRequested { updateObservation() }
    }

    private func observeSplitPickers(in snapshot: DesktopSnapshot) -> Set<String> {
        let records = snapshot.scopes.flatMap(\.records)
        var kinds = [UInt64: Int]()
        for record in records {
            // A listed record of unknown kind cannot be the unlisted type-3 companion.
            let kind = record.nativeKind?.rawValue ?? record.observedNativeType.flatMap(Int.init(exactly:)) ?? -1
            guard let id = UInt64(record.id), kinds.updateValue(kind, forKey: id) == nil else { return splitPickerDisplays }
        }
        var pickers = Set<String>()
        pickerCatalogs = pickerCatalogs.filter { id, _ in snapshot.displays.contains { $0.id == id } }
        for screen in snapshot.displays {
            guard let display = UUID(uuidString: screen.id),
                  let directory = snapshot.scopes.first(where: { $0.displayID == screen.id }),
                  let current = directory.records.first(where: \.isCurrent), let home = UInt64(current.id) else {
                if splitPickerDisplays.contains(screen.id) { pickers.insert(screen.id) }
                continue
            }
            guard let uuid = current.ordinaryUUID else {
                if current.nativeKind == .fullscreen || current.observedNativeType == 4 {
                    pickerCatalogs.removeValue(forKey: screen.id)
                } else if splitPickerDisplays.contains(screen.id) {
                    pickers.insert(screen.id)
                }
                continue
            }
            let scope = StageGroupScope(display: display, nativeSpace: uuid)
            let fullscreen = Set(directory.records.compactMap { record -> UInt64? in
                guard !record.isCurrent, let id = UInt64(record.id), kinds[id] == 4 else { return nil }
                return id
            })
            var catalog = pickerCatalogs[screen.id].flatMap { $0.scope == scope ? $0 : nil }
                ?? .init(scope: scope, fullscreen: fullscreen)
            catalog.update(fullscreen: fullscreen)
            defer { pickerCatalogs[screen.id] = catalog }
            if let source = catalog.presented, !source.departed() {
                pickers.insert(screen.id)
                continue
            }
            catalog.presented = nil
            guard !catalog.appeared.isEmpty else { continue }
            let registered = groups.groups(in: scope).flatMap { $0.members.map(\.windowHint) }
            if let source = NativeSplitMembership.pickerSource(on: screen, home: home, appeared: catalog.appeared,
                                                             kinds: kinds, registered: registered) {
                catalog.presented = source
                pickers.insert(screen.id)
                if !splitPickerDisplays.contains(screen.id) {
                    IndependentStageTrace.record("native-split-picker-presented", ["display": screen.id, "home": home,
                        "space": source.space, "pid": source.window.pid, "birth": source.window.birth, "window": source.window.number])
                }
            }
        }
        return pickers
    }

    func tracks(_ token: UUID, at location: NativeSidebarWindowLocation) -> Bool {
        panelRequested && sidebarWindows.tracks(token, at: location)
    }

    /// A member must still be on this physical display and its current ordinary desktop.
    private func groupWindow(_ window: WindowObservation, on screen: DisplayObservation,
                             current: SpaceRecord, rejected: ((String) -> Void)? = nil) -> StageGroupWindow? {
        func reject(_ reason: String) -> StageGroupWindow? { rejected?(reason); return nil }
        // Keep the original guard's short-circuit order. A diagnostic observes
        // the first failed predicate without repeating any live resolver.
        guard let nativeSpace = current.ordinaryUUID else { return reject("window/ordinary-space") }
        guard window.displayID == screen.id else { return reject("window/display") }
        guard let display = UUID(uuidString: screen.id) else { return reject("window/display-uuid") }
        guard window.membership == .known(recordIDs: [current.id]) else { return reject("window/membership") }
        guard let m = window.metadata else { return reject("window/metadata") }
        guard m.isOnscreen == true else { return reject("window/onscreen") }
        guard m.minimized != true else { return reject("window/minimized") }
        guard m.fullScreen != true else { return reject("window/fullscreen") }
        guard m.overviewOrdinaryRole != false else { return reject("window/ordinary-role") }
        guard m.overviewOrdinaryRole == true || window.canWitnessCurrentSpace else { return reject("window/current-space-witness") }
        guard let key = DesktopWindowKey(window) else { return reject("window/identity") }
        guard let lifetime = groupLifetime(of: key) else { return reject("window/group-lifetime") }
        let layout = screen.usable.flatMap { area in
            m.hasCatalogGeometry == true || m.presentation == .confirmed
                ? StageGroupWindow.relativeFrame(window.bounds, in: area) : nil
        }
        return .init(display: display, identity: .init(pid: key.pid, birth: key.birth, number: key.number),
                     lifetime: lifetime, layout: layout, nativeSpace: nativeSpace)
    }

    private func stageWindows(in snapshot: DesktopSnapshot, on screen: DisplayObservation) -> [StageGroupWindow] {
        guard snapshot.native?.stageManagerEnabled == false, snapshot.native?.windowLimitReached == false,
              let catalog = NativeSpaceCatalog(snapshot, displayID: screen.id, now: .now, uptime: ProcessInfo.processInfo.systemUptime),
              let row = catalog.rows.first(where: { $0.record.isCurrent && $0.record.ordinaryUUID != nil }) else { return [] }
        let observations = Dictionary(grouping: snapshot.windows.compactMap(DesktopWindowKey.init), by: { $0 })
        return ordered(row.windows).filter { w in
            guard let key = DesktopWindowKey(w), observations[key]?.count == 1 else { return false }
            guard stageEngine.cohortPermits(.init(pid: key.pid, birth: key.birth, number: key.number)) else { return false }
            if IndependentStagePolicy.candidateRequested && !IndependentStagePolicy.candidateIncludes(key.pid) { return false }
            return snapshot.isCurrentDesktopWindow(w)
        }.compactMap { groupWindow($0, on: screen, current: row.record) }
    }

    func groupWindow(_ member: NativeSidebarMember, in raw: DesktopSnapshot,
                     rejected: (([String: Any]) -> Void)? = nil) -> StageGroupWindow? {
        let snapshot = stageEngine.snapshotForGroups(raw)
        func reject(_ reason: String) -> StageGroupWindow? {
            guard let rejected else { return nil }
            func value<T>(_ optional: T?) -> Any { optional.map { $0 as Any } ?? NSNull() }
            var facts: [String: Any] = ["reason": reason, "snapshotRevision": snapshot.revision,
                "snapshotSession": snapshot.sessionID.uuidString, "snapshotWindows": snapshot.windows.count,
                "catalogComplete": value(snapshot.native?.catalogComplete), "catalogIssues": value(snapshot.native?.catalogIssues),
                "stageManagerEnabled": value(snapshot.native?.stageManagerEnabled),
                "sourceSessionMatches": member.source.session == snapshot.sessionID,
                "sourceTopologyMatches": member.source.topology == snapshot.topologyFingerprint,
                "sourceDisplay": member.source.display, "sourceSpace": member.source.space,
                "selectedPID": member.key.pid, "selectedBirth": member.key.birth, "selectedWindow": member.key.number,
                "selectionOnly": member.selectionOnly, "originalWindowPresent": member.originalWindow != nil]
            if let native = snapshot.native {
                let now = ProcessInfo.processInfo.systemUptime
                if native.beganUptime.isFinite, native.endedUptime.isFinite {
                    facts["nativeBeganUptime"] = native.beganUptime; facts["nativeEndedUptime"] = native.endedUptime
                    facts["nativeSampleMS"] = (native.endedUptime - native.beganUptime) * 1000
                    facts["nativeAgeMS"] = (now - native.beganUptime) * 1000
                    facts["nativeSinceEndMS"] = (now - native.endedUptime) * 1000
                }
            }
            // Include same-number rows so a conflicting owner/birth is visible.
            // These are existing metadata only: no titles, paths, AX or new reads.
            facts["selectedRows"] = snapshot.windows.compactMap { row -> [String: Any]? in
                guard let m = row.metadata, m.number == member.key.number else { return nil }
                let membership: Any
                switch row.membership { case .known(let ids): membership = ids; case .unknown: membership = NSNull() }
                return ["pid": m.pid, "birth": value(m.launchMicroseconds), "window": m.number,
                    "identityMatches": m.pid == member.key.pid && m.launchMicroseconds == member.key.birth,
                    "display": row.displayID, "displayMatches": row.displayID == member.source.display,
                    "knownMembership": membership, "membershipMatchesSource": row.membership == .known(recordIDs: [member.source.space]),
                    "overviewOrdinaryRole": value(m.overviewOrdinaryRole), "minimized": value(m.minimized),
                    "fullScreen": value(m.fullScreen), "isOnscreen": value(m.isOnscreen),
                    "onActiveDesktop": value(m.onActiveDesktop), "overviewSpaceID": value(m.overviewSpaceID),
                    "overviewIsPresented": value(m.overviewIsPresented), "hasCatalogGeometry": value(m.hasCatalogGeometry),
                    "sidebarOriginalWindowPresent": row.sidebarOriginalWindow != nil,
                    "originalWindowMatches": row.sidebarOriginalWindow == member.originalWindow,
                    "originalWindowConstraintSatisfied": member.originalWindow == nil || row.sidebarOriginalWindow == member.originalWindow,
                    "confidence": String(describing: row.confidence), "globalFrameValid": m.globalFrame.geometry.isValid,
                    "axElementPresent": m.element != nil, "axFramePresent": m.axFrame != nil,
                    "axStandardWindowNumber": value(m.axStandardWindowNumber)]
            }
            rejected(facts)
            return nil
        }
        guard snapshot.native?.stageManagerEnabled == false else { return reject("catalog/native-stage-manager") }
        guard let catalog = member.source.resolve(snapshot) else { return reject("catalog/source") }
        guard catalog.current.id == member.source.space else { return reject("catalog/current-space") }
        guard let window = member.resolve(snapshot) else { return reject("member/resolve") }
        guard snapshot.windows.filter({ DesktopWindowKey($0) == member.key }).count == 1 else { return reject("member/unique-identity") }
        guard DesktopWindowTarget(window, in: snapshot) != nil else { return reject("member/desktop-target") }
        return groupWindow(window, on: catalog.display, current: catalog.current, rejected: { _ = reject($0) })
    }

    /// An already bound card may request its exact AX original even when the
    /// shared directory missed that application's AX budget. This is only the
    /// cold selection candidate; the worker still classifies and binds it before
    /// any window operation. It never publishes an unclassified card or group.
    func initialGroupSelectionWindow(_ member: NativeSidebarMember, group: UUID,
                                     in snapshot: DesktopSnapshot) -> StageGroupWindow? {
        guard !member.selectionOnly, let location = member.location,
              snapshot.native?.accessibility != .denied, snapshot.native?.stageManagerEnabled == false,
              let catalog = member.source.resolve(snapshot), catalog.current.id == location.space,
              catalog.current.ordinaryUUID == location.spaceUUID else { return nil }
        let numbered = snapshot.windows.filter { $0.metadata?.number == member.key.number }
        // AXWindows omission reports false without minimized/fullscreen facts; the exact resolver still classifies that original.
        guard numbered.count == 1, let row = numbered.first, DesktopWindowKey(row) == member.key,
              row.displayID == member.source.display, row.membership == .known(recordIDs: [location.space]),
              member.originalWindow == nil || row.sidebarOriginalWindow == member.originalWindow,
              row.canRequestCurrentDesktopFocus, let metadata = row.metadata,
              metadata.overviewSpaceID.map({ $0 == location.space }) != false,
              metadata.overviewOrdinaryRole != false || (metadata.minimized == nil && metadata.fullScreen == nil),
              let appearance = lifetime(of: member.key), stillGroups(member, in: group, appearance: appearance),
              let lifetime = groupLifetime(of: member.key) else { return nil }
        return .init(display: location.display, identity: location.window, lifetime: lifetime,
                     nativeSpace: location.spaceUUID)
    }

    func join(_ moving: NativeSidebarMember, _ target: NativeSidebarMember, in snapshot: DesktopSnapshot,
              verifiedPair: BoundSidebarPair? = nil) throws {
        guard moving.source == target.source, let first = groupWindow(moving, in: snapshot),
              let second = groupWindow(target, in: snapshot) else { throw StageGroupError.staleBinding }
        try groups.observe([first, second])
        // The ordinary worker retained both original AX elements through a temporary reader outage.
        if let verifiedPair, verifiedPair === boundSidebarPair, verifiedPair.loss == nil,
           verifiedPair.pair.dragged == moving, verifiedPair.pair.target == target {
            for window in [first, second] where groups.needsRebinding(window) { try groups.rebind(window) }
        }
        try groups.join(first, to: second)
    }

    func visibleGroups(in raw: DesktopSnapshot, on screen: DisplayObservation) -> [NativeSpaceWindow: StageGroupDirectory.Group] {
        let snapshot = stageEngine.snapshotForGroups(raw)
        guard let id = UUID(uuidString: screen.id) else { return [:] }
        let visible = groups.projectedGroups(on: id, among: stageWindows(in: snapshot, on: screen))
        return Dictionary(uniqueKeysWithValues: visible.flatMap { group in group.members.map { ($0.windowHint, group) } })
    }

    func lifetime(of key: DesktopWindowKey) -> UUID? { lifetimes[key] }

    func stillGroups(_ member: NativeSidebarMember, in group: UUID, appearance: UUID) -> Bool {
        guard groups.loadIssue == nil, lifetime(of: member.key) == appearance, let bound = groupLifetime(of: member.key),
              let location = member.location else { return false }
        let scope = StageGroupScope(display: location.display, nativeSpace: location.spaceUUID)
        return groups.groups(in: scope).contains { saved in
            saved.id == group && saved.needsReorganization != true && saved.members.contains {
                $0.windowHint == location.window && groups.isBound($0, to: bound)
            }
        }
    }

    /// The live card supplies a new selection intent. Looking up its saved group
    /// here does not bind it, publish activity, or authorize a window operation.
    func selectionGroup(_ member: NativeSidebarMember, in raw: DesktopSnapshot) -> StageGroupDirectory.Group? {
        guard groups.loadIssue == nil, let location = member.location,
              raw.sessionID == member.source.session, raw.topologyFingerprint == member.source.topology,
              raw.windows.filter({ DesktopWindowKey($0) == member.key }).count == 1 else { return nil }
        let matches = groups.groups(in: .init(display: location.display, nativeSpace: location.spaceUUID)).filter {
            $0.needsReorganization != true && $0.members.contains { $0.windowHint == location.window }
        }
        return matches.count == 1 ? matches.first : nil
    }

    func stillIntendsGroup(_ member: NativeSidebarMember, group: StageGroupDirectory.Group, appearance: UUID) -> Bool {
        guard groups.loadIssue == nil, lifetime(of: member.key) == appearance,
              groupLifetime(of: member.key) != nil, let location = member.location,
              group.needsReorganization != true, group.nativeSpace == location.spaceUUID,
              group.members.contains(where: { $0.windowHint == location.window }) else { return false }
        return groups.groups(in: .init(display: location.display, nativeSpace: location.spaceUUID)).contains(group)
    }

    private struct RebindingRoster: Equatable {
        let home: OrdinaryDesktopIdentity
        let displays: [DisplayObservation]
        let windows: [StageGroupWindow]
        let frames: [NativeSpaceWindow: SurfaceRect]
        let appearances: [NativeSpaceWindow: UUID]
    }

    /// These facts come only from an already returned row. They neither classify
    /// an unknown surface nor ask the live directory or AX receiver for more data.
    private static func rebindingRowFacts(_ row: WindowObservation) -> [String: Any] {
        func known<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }
        var facts: [String: Any] = ["display": String(row.displayID.prefix(80)),
            "displayTruncated": row.displayID.count > 80, "metadataPresent": row.metadata != nil]
        switch row.membership {
        case .unknown: facts["membership"] = "unknown"
        case .known(let ids):
            facts["membership"] = "known"; facts["membershipCount"] = ids.count
            facts["membershipRecords"] = ids.prefix(8).map { String($0.prefix(80)) }
            facts["membershipTruncated"] = ids.count > 8 || ids.contains { $0.count > 80 }
        }
        if let meta = row.metadata {
            facts["pid"] = meta.pid; facts["birth"] = known(meta.launchMicroseconds); facts["window"] = meta.number
            facts["ordinaryRole"] = known(meta.overviewOrdinaryRole); facts["minimized"] = known(meta.minimized)
            facts["fullscreen"] = known(meta.fullScreen); facts["onscreen"] = known(meta.isOnscreen)
            facts["onActiveDesktop"] = known(meta.onActiveDesktop); facts["presented"] = known(meta.overviewIsPresented)
            facts["hasCatalogGeometry"] = known(meta.hasCatalogGeometry)
            let frame = meta.globalFrame
            let finite = [frame.x, frame.y, frame.width, frame.height].allSatisfy(\.isFinite)
            facts["frameFinite"] = finite
            facts["frame"] = finite ? [frame.x, frame.y, frame.width, frame.height] as Any : NSNull()
        }
        return facts
    }

    private static func rebindingDifference(_ before: RebindingRoster, _ after: RebindingRoster) -> [String: Any] {
        func identities(_ keys: Set<NativeSpaceWindow>) -> [String: Any] {
            let ordered = keys.sorted { ($0.pid, $0.birth, $0.number) < ($1.pid, $1.birth, $1.number) }
            return ["count": ordered.count, "truncated": ordered.count > 8,
                "identities": ordered.prefix(8).map { ["pid": $0.pid as Any, "birth": $0.birth, "window": $0.number] }]
        }
        let oldWindows = Dictionary(grouping: before.windows, by: \.identity)
        let newWindows = Dictionary(grouping: after.windows, by: \.identity)
        let oldKeys = Set(oldWindows.keys), newKeys = Set(newWindows.keys)
        let changedWindows = oldKeys.intersection(newKeys).filter { oldWindows[$0] != newWindows[$0] }
        let frameKeys = Set(before.frames.keys).union(after.frames.keys)
        let appearanceKeys = Set(before.appearances.keys).union(after.appearances.keys)
        let oldDisplays = Dictionary(grouping: before.displays, by: \.id)
        let newDisplays = Dictionary(grouping: after.displays, by: \.id)
        let displayIDs = Set(oldDisplays.keys).union(newDisplays.keys)
            .filter { oldDisplays[$0] != newDisplays[$0] }.sorted()
        return ["homeEqual": before.home == after.home, "displaysEqual": before.displays == after.displays,
            "windowsEqual": before.windows == after.windows, "framesEqual": before.frames == after.frames,
            "appearancesEqual": before.appearances == after.appearances,
            "beforeHome": ["display": String(before.home.display.prefix(80)), "record": String(before.home.record.prefix(80)),
                           "uuid": before.home.uuid.uuidString],
            "afterHome": ["display": String(after.home.display.prefix(80)), "record": String(after.home.record.prefix(80)),
                          "uuid": after.home.uuid.uuidString],
            "displayOrderEqual": before.displays.map(\.id) == after.displays.map(\.id),
            "changedDisplayCount": displayIDs.count, "changedDisplays": displayIDs.prefix(8).map { String($0.prefix(80)) },
            "changedDisplaysTruncated": displayIDs.count > 8 || displayIDs.contains { $0.count > 80 },
            "windowOrderEqual": before.windows.map(\.identity) == after.windows.map(\.identity),
            "addedWindows": identities(newKeys.subtracting(oldKeys)), "removedWindows": identities(oldKeys.subtracting(newKeys)),
            "changedWindows": identities(changedWindows),
            "changedFrames": identities(frameKeys.filter { before.frames[$0] != after.frames[$0] }),
            "changedAppearances": identities(appearanceKeys.filter { before.appearances[$0] != after.appearances[$0] })]
    }

    private func rebindingRoster(_ raw: DesktopSnapshot, source: NativeSidebarDestination,
                                 rejected: (([String: Any]) -> Void)? = nil) throws -> RebindingRoster {
        let sample = stageEngine.snapshotForGroups(raw)
        func reject(_ reason: String, row: WindowObservation? = nil, details: [String: Any] = [:]) {
            guard let rejected else { return }
            var facts = details
            facts["reason"] = reason; facts["revision"] = sample.revision
            facts["sourceDisplay"] = String(source.display.prefix(80)); facts["sourceSpace"] = String(source.space.prefix(80))
            facts["sourceUUID"] = source.uuid.uuidString
            facts["sourceSessionMatches"] = sample.sessionID == source.session
            facts["sourceTopologyMatches"] = sample.topologyFingerprint == source.topology
            facts["catalogComplete"] = sample.native?.catalogComplete.map { $0 as Any } ?? NSNull()
            facts["stageManagerEnabled"] = sample.native?.stageManagerEnabled.map { $0 as Any } ?? NSNull()
            facts["windowLimitReached"] = sample.native.map { $0.windowLimitReached as Any } ?? NSNull()
            if let row { facts["row"] = Self.rebindingRowFacts(row) }
            rejected(facts)
        }
        func checked(_ value: Bool, _ reason: String, row: WindowObservation? = nil) -> Bool {
            if !value { reject(reason, row: row) }
            return value
        }
        // Preserve the original short-circuit order. Optional binding failures
        // are split out only to identify the decision already made by this read.
        guard checked(source.kind == .ordinary, "source-kind"),
              checked(sample.native?.catalogComplete == true, "catalog-complete"),
              checked(sample.native?.stageManagerEnabled == false, "native-stage-manager"),
              checked(sample.native?.windowLimitReached == false, "window-limit") else {
            throw StageSwitchError.incomplete
        }
        guard let catalog = source.resolve(sample) else { reject("source-resolve"); throw StageSwitchError.incomplete }
        guard checked(catalog.current.id == source.space, "current-space"),
              checked(catalog.current.ordinaryUUID == source.uuid, "current-space-uuid") else { throw StageSwitchError.incomplete }
        guard let number = UInt64(source.space) else { reject("native-home-number"); throw StageSwitchError.incomplete }
        guard checked(number > 0, "native-home-positive") else { throw StageSwitchError.incomplete }
        let keys = try StageWindowEngineWitness.ordinaryRoster(sample.windows, on: source.display, current: source.space,
            rejected: rejected == nil ? nil : { facts in reject("ordinary-roster", details: ["candidate": facts]) }) { key in
            // Include other real windows in the physical census. A grant restricts writes;
            // filtering a bystander out here would make an unrelated window appear absent.
            if IndependentStagePolicy.candidateRequested && !IndependentStagePolicy.candidateIncludes(key.pid) { return false }
            guard let row = sample.windows.first(where: { DesktopWindowKey($0) == .init(pid: key.pid, birth: key.birth, number: key.number) }) else {
                reject("candidate-row", details: ["pid": key.pid, "birth": key.birth, "window": key.number])
                throw StageSwitchError.incomplete
            }
            guard let meta = row.metadata else { reject("candidate-metadata", row: row); throw StageSwitchError.incomplete }
            if meta.overviewOrdinaryRole == false || meta.minimized == true { return false }
            guard checked(meta.overviewOrdinaryRole == true, "candidate-ordinary-role", row: row),
                  checked(meta.minimized == false, "candidate-minimized", row: row),
                  checked(meta.fullScreen == false, "candidate-fullscreen", row: row),
                  checked(meta.isOnscreen == true, "candidate-onscreen", row: row),
                  checked(meta.globalFrame.geometry.isValid, "candidate-frame", row: row) else { throw StageSwitchError.incomplete }
            return true
        }
        let live = stageWindows(in: sample, on: catalog.display).sorted { $0.identity.number < $1.identity.number }
        guard checked(!live.isEmpty, "live-roster-empty") else { throw StageSwitchError.incomplete }
        let projected = Set(live.map(\.identity))
        guard projected == keys else {
            if rejected != nil {
                let differing = keys.symmetricDifference(projected).sorted { ($0.pid, $0.birth, $0.number) < ($1.pid, $1.birth, $1.number) }
                reject("live-roster-identities", details: ["candidateCount": keys.count, "liveCount": live.count,
                    "differenceCount": differing.count, "differencesTruncated": differing.count > 8,
                    "differences": differing.prefix(8).map { ["pid": $0.pid as Any, "birth": $0.birth, "window": $0.number,
                        "candidate": keys.contains($0), "live": projected.contains($0)] }])
            }
            throw StageSwitchError.incomplete
        }
        var frames = [NativeSpaceWindow: SurfaceRect](), appearances = [NativeSpaceWindow: UUID]()
        for window in live {
            let key = DesktopWindowKey(pid: window.identity.pid, birth: window.identity.birth, number: window.identity.number)
            guard let appearance = lifetime(of: key) else {
                reject("live-appearance", details: ["pid": key.pid, "birth": key.birth, "window": key.number])
                throw StageSwitchError.interrupted
            }
            guard let frame = sample.windows.first(where: { DesktopWindowKey($0) == key })?.metadata?.globalFrame else {
                reject("live-frame", details: ["pid": key.pid, "birth": key.birth, "window": key.number])
                throw StageSwitchError.interrupted
            }
            appearances[window.identity] = appearance; frames[window.identity] = frame
        }
        return .init(home: .init(display: source.display, record: source.space, uuid: source.uuid),
                     displays: sample.displays, windows: live, frames: frames, appearances: appearances)
    }

    /// Rebinding is part of this one real current-card click. The old authority
    /// must already be discharged; two new complete roster/AX/CG/home reads then
    /// establish current lifetimes for all participating groups together.
    func prepareGroupSelection(_ member: NativeSidebarMember, group: StageGroupDirectory.Group, appearance: UUID,
                               opening suppliedOpening: DesktopSnapshot? = nil,
                               current: @escaping @MainActor () -> Bool,
                               measure supplied: (@MainActor (NativeSpaceWindow, OrdinaryDesktopIdentity) async throws -> StageWindowPhysicalObservation?)? = nil) async throws -> DesktopSnapshot {
        let originalEpoch = epoch, started = ProcessInfo.processInfo.systemUptime
        let tracing = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil
        var step = "entry", rejectedBy = "none", completed = false
        var awaits = [[String: Any]]()
        var returnedDirectories = [[String: Any]]()
        var rebindingRejection: [String: Any]?, rebindingDifference: [String: Any]?
        let rejectRebinding: (([String: Any]) -> Void)? = tracing ? { facts in
            var details = facts; details["step"] = step
            rebindingRejection = details
        } : nil
        defer {
            var facts: [String: Any] = ["window": member.key.number,
                "completed": completed, "step": step, "rejectedBy": rejectedBy,
                "durationMS": (ProcessInfo.processInfo.systemUptime - started) * 1000, "awaits": awaits,
                "epochMatches": epoch == originalEpoch, "cancelled": Task.isCancelled,
                "appearanceMatches": lifetimes[member.key] == appearance,
                "groupLifetimePresent": groupLifetime(of: member.key) != nil,
                "revision": revision, "pendingRead": pending != nil, "holdsDispatch": stageEngine.holdsDispatch]
            if tracing && !completed {
                facts["returnedDirectories"] = returnedDirectories
                if let rebindingRejection { facts["rebindingRejection"] = rebindingRejection }
                if let rebindingDifference { facts["rebindingDifference"] = rebindingDifference }
            }
            IndependentStageTrace.record("group-selection-preparation-exit", facts)
        }
        func valid() -> Bool {
            // Keep the original short-circuit order. Diagnostics reuse these
            // decisions; they never perform another live navigation check.
            guard !Task.isCancelled else { rejectedBy = "cancelled"; return false }
            guard epoch == originalEpoch else { rejectedBy = "epochChanged"; return false }
            guard current() else { rejectedBy = "selectionNoLongerCurrent"; return false }
            guard stillIntendsGroup(member, group: group, appearance: appearance) else {
                rejectedBy = "groupIntentChanged"; return false
            }
            return true
        }
        func readDirectory(_ phase: String, staging: InitialDirectoryStaging? = nil) async -> DesktopSnapshot? {
            step = phase
            let began = ProcessInfo.processInfo.systemUptime
            let result: DesktopSnapshot?
            if let staging {
                let cancellation = staging.cancellation
                result = await withTaskCancellationHandler {
                    await readAfterAction(staging: staging)
                } onCancel: { cancellation.cancel() }
            } else { result = await readAfterAction() }
            awaits.append(["step": phase, "durationMS": (ProcessInfo.processInfo.systemUptime - began) * 1000,
                           "resultPresent": result != nil, "revision": result?.revision ?? 0])
            if result == nil { rejectedBy = "directoryUnavailable" }
            if tracing && returnedDirectories.count < 3 {
                var facts: [String: Any] = ["step": phase, "snapshotPresent": result != nil,
                    "selectedPID": member.key.pid, "selectedBirth": member.key.birth, "selectedWindow": member.key.number]
                if let result {
                    let matches = result.windows.filter { $0.metadata?.number == member.key.number }
                    facts["session"] = result.sessionID.uuidString; facts["revision"] = result.revision
                    facts["windowCount"] = result.windows.count; facts["numberMatches"] = matches.count
                    facts["exactIdentityMatches"] = matches.filter {
                        $0.metadata?.pid == member.key.pid && $0.metadata?.launchMicroseconds == member.key.birth
                    }.count
                    facts["matchingRows"] = matches.prefix(2).map { row -> [String: Any] in
                        guard let meta = row.metadata else { return [:] }
                        var entry: [String: Any] = ["pid": meta.pid, "birth": meta.launchMicroseconds.map { $0 as Any } ?? NSNull(),
                            "display": String(row.displayID.prefix(80)),
                            "ordinaryRole": meta.overviewOrdinaryRole.map { $0 as Any } ?? NSNull(),
                            "minimized": meta.minimized.map { $0 as Any } ?? NSNull(),
                            "fullscreen": meta.fullScreen.map { $0 as Any } ?? NSNull(),
                            "onscreen": meta.isOnscreen.map { $0 as Any } ?? NSNull(),
                            "frame": meta.globalFrame.geometry.isValid ? [meta.globalFrame.x, meta.globalFrame.y,
                                meta.globalFrame.width, meta.globalFrame.height] as Any : NSNull()]
                        switch row.membership {
                        case .unknown: entry["membership"] = "unknown"
                        case .known(let ids):
                            entry["membership"] = "known"; entry["membershipCount"] = ids.count
                            entry["membershipRecords"] = ids.prefix(8).map { String($0.prefix(80)) }
                            entry["membershipTruncated"] = ids.count > 8 || ids.contains { $0.count > 80 }
                        }
                        return entry
                    }
                    facts["matchingRowsTruncated"] = matches.count > 2
                    if let native = result.native {
                        facts["nativeBeganUptime"] = native.beganUptime.isFinite ? native.beganUptime as Any : NSNull()
                        facts["nativeEndedUptime"] = native.endedUptime.isFinite ? native.endedUptime as Any : NSNull()
                        facts["catalogComplete"] = native.catalogComplete.map { $0 as Any } ?? NSNull()
                        if let census = native.catalogCensus, let data = try? JSONEncoder().encode(census),
                           let counts = try? JSONSerialization.jsonObject(with: data) { facts["catalogCensus"] = counts }
                    }
                }
                returnedDirectories.append(facts)
            }
            return result
        }
        guard valid() else { throw StageSwitchError.interrupted }
        let coldHost = stageEngine.coldOpeningCurrent()
        let coldScope = coldHost == nil ? nil : member.location.map { StageGroupScope(display: $0.display, nativeSpace: $0.spaceUUID) }
        let originalDirectory = groups.directory
        let protected = Set(coldScope.map { scope in
            groups.groups(in: scope).filter { $0.needsReorganization != true }.flatMap { $0.members.map(\.windowHint) }
        } ?? [])
        let protectedKeys = protected.map { DesktopWindowKey(pid: $0.pid, birth: $0.birth, number: $0.number) }
        let originalAppearances = Dictionary(uniqueKeysWithValues: protectedKeys.compactMap { key in lifetimes[key].map { (key, $0) } })
        let originalGroupLifetimes = Dictionary(uniqueKeysWithValues: protectedKeys.compactMap { key in groupLifetime(of: key).map { (key, $0) } })
        func coldCurrent() -> Bool {
            valid() && coldHost?() == true && !protected.isEmpty && protected.count <= 64 &&
                originalAppearances.count == protected.count && originalGroupLifetimes.count == protected.count &&
                groups.directory == originalDirectory && originalAppearances.allSatisfy { lifetimes[$0.key] == $0.value } &&
                originalGroupLifetimes.allSatisfy { groupLifetime(of: $0.key) == $0.value }
        }
        func coldCandidate(_ failed: DesktopSnapshot) -> StageWindowEngineWitness.InitialOpeningCandidate? {
            guard let coldScope, coldCurrent() else { return nil }
            return StageWindowEngineWitness.coldOpeningCandidate(failed, display: member.source.display, scope: coldScope,
                session: member.source.session, topology: member.source.topology, authorized: protected,
                clock: { (.now, ProcessInfo.processInfo.systemUptime) })
        }
        // Register before the producer reaches any lifetime, sidebar, group or
        // management consumer. This is the first cold foreground read only.
        let staging: InitialDirectoryStaging? = coldHost != nil && coldCurrent()
            ? .coldOpening(eligible: { coldCandidate($0) != nil }) : nil
        let opening: DesktopSnapshot
        if let suppliedOpening {
            // A returned selection already obtained two new complete directory
            // and retained-AX samples in this same user job. Keep its latest
            // publication; a third read adds no binding evidence.
            step = "prepared-directory"
            guard valid(), suppliedOpening.sessionID == session, suppliedOpening.revision == revision,
                  managementSnapshot == suppliedOpening else { throw StageSwitchError.interrupted }
            opening = suppliedOpening
        } else {
            guard let fresh = await readDirectory("first-directory", staging: staging), valid() else { throw StageSwitchError.interrupted }
            opening = fresh
        }
        let first: DesktopSnapshot
        if let staging, staging.stagedRevision == opening.revision {
            guard let candidate = coldCandidate(opening) else { throw StageSwitchError.interrupted }
            first = try await StageWindowEngineWitness.readInitialDirectoryReplacement(opening, candidate: candidate,
                display: member.source.display, session: member.source.session, topology: member.source.topology,
                authorized: protected, current: coldCurrent,
                read: { await readDirectory("cold-opening-directory") })
        } else { first = opening }
        step = "first-home-catalog"
        let sample = stageEngine.snapshotForGroups(first)
        guard let catalog = member.source.resolve(sample), catalog.current.id == member.source.space,
              catalog.current.ordinaryUUID == member.source.uuid else { throw StageSwitchError.incomplete }
        let candidates = stageWindows(in: sample, on: catalog.display)
        if !candidates.contains(where: groups.needsRebinding) {
            step = "existing-group-binding"
            guard stillGroups(member, in: group.id, appearance: appearance) else { throw StageGroupError.staleBinding }
            completed = true
            return first // Normal already-bound selections keep their existing fast path.
        }
        step = "opening-rebinding-roster"
        guard !stageEngine.blocksWindowDispatch else { throw StageSwitchError.recoveryRequired }
        let before = try rebindingRoster(first, source: member.source, rejected: rejectRebinding), directory = groups.directory
        let native: (@Sendable (NativeSpaceWindow, OrdinaryDesktopIdentity) throws -> StageWindowPhysicalObservation?)?
        step = "directory-reader-access"
        if supplied == nil { native = try StageHostAccess.directoryReader() }
        else { native = nil }
        func physical(_ roster: RebindingRoster, phase: String) async throws -> [NativeSpaceWindow: StageWindowState] {
            let observations = try await StagePhysicalReadBatch.read(roster.windows.map(\.identity)) { identity in
                step = phase + "-before-read"
                guard valid(), !self.stageEngine.blocksWindowDispatch else { throw StageSwitchError.interrupted }
                let observed: StageWindowPhysicalObservation?
                step = phase + "-read"
                do {
                    let began = ProcessInfo.processInfo.systemUptime
                    defer { awaits.append(["step": phase + "-read", "window": identity.number,
                        "durationMS": (ProcessInfo.processInfo.systemUptime - began) * 1000]) }
                    if let supplied {
                        observed = try await supplied(identity, roster.home)
                    } else if let native {
                        // Pure AX/CG/Space reads must not prevent the UI from
                        // receiving real input or fresh system-ownership samples.
                        let home = roster.home
                        observed = try await Task.detached(priority: .userInitiated) { try native(identity, home) }.value
                    } else { throw StageSwitchError.unavailable }
                }
                step = phase + "-verify"
                guard valid(), !self.stageEngine.blocksWindowDispatch, let read = observed,
                      read.id.pid == identity.pid, read.id.launch == identity.birth, read.id.number == identity.number,
                      read.membership == UInt64(roster.home.record), read.onscreen, !read.minimized,
                      read.frame == roster.frames[identity] else { throw StageSwitchError.interrupted }
                return read
            }
            // A failed or cancelled batch drains every started native read and
            // publishes no partial observations to the rebinding transaction.
            var values = [NativeSpaceWindow: StageWindowState]()
            for window in roster.windows {
                guard let read = observations[window.identity] else { throw StageSwitchError.interrupted }
                values[window.identity] = .init(window: window.identity, lifetime: window.lifetime, frame: read.frame, visibility: .visible)
            }
            return values
        }
        let firstRead = try await physical(before, phase: "first-physical")
        guard let second = await readDirectory("second-directory"), second.sessionID == first.sessionID, second.revision > first.revision,
              valid(), !stageEngine.blocksWindowDispatch else { throw StageSwitchError.interrupted }
        step = "closing-rebinding-roster"
        let after = try rebindingRoster(second, source: member.source, rejected: rejectRebinding)
        let sameRoster = after == before
        if tracing && !sameRoster { rebindingDifference = Self.rebindingDifference(before, after) }
        guard sameRoster, try await physical(after, phase: "second-physical") == firstRead, valid(), !stageEngine.blocksWindowDispatch,
              second.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) else {
            throw StageSwitchError.interrupted
        }
        step = "rebind-current-scope"
        try groups.rebindCurrentScope(after.windows,
            in: .init(display: try requireDisplay(member.source.display), nativeSpace: member.source.uuid), unchanged: directory)
        step = "final-group-binding"
        guard stillGroups(member, in: group.id, appearance: appearance) else { throw StageGroupError.staleBinding }
        IndependentStageTrace.record("current-click-new-bindings", ["windows": after.windows.count, "group": group.id.uuidString])
        completed = true
        return second
    }

    private func requireDisplay(_ value: String) throws -> UUID {
        guard let id = UUID(uuidString: value) else { throw StageSwitchError.incomplete }
        return id
    }
    func pictureGroups(in snapshot: DesktopSnapshot, screen: DisplayObservation, area: SurfaceRect) -> ObservedPictureGroups? {
        let active = snapshot.scopes.filter { $0.displayID == screen.id }.flatMap(\.records).filter(\.isCurrent)
        guard active.count == 1, let space = active[0].ordinaryUUID, let display = UUID(uuidString:screen.id),
              snapshot.native?.stageManagerEnabled == false, snapshot.native?.catalogComplete == true else { return nil }
        let scope = StageGroupScope(display:display,nativeSpace:space)
        let candidates = stageWindows(in:snapshot,on:screen)
        let eligible = groups.projectedGroups(on:display,among:candidates)
        let stamped = Dictionary(grouping:candidates) { window in
            DesktopWindowKey(pid:window.identity.pid,birth:window.identity.birth,number:window.identity.number)
        }.compactMapValues { $0.count == 1 ? $0.first?.lifetime : nil }
        return .init(scope:scope,area:.init(x:area.x + screen.frame.x,y:area.y + screen.frame.y,width:area.width,height:area.height),
                     groups:groups.groups(in:scope),visible:Set(eligible.map(\.id)),lifetimes:stamped)
    }
    func groupLifetime(of key: DesktopWindowKey) -> UUID? {
        stageLifetimes.lifetime(of: key, appearance: lifetimes[key])
    }

    func confirmGroupLifetimes(previous: StageWindowSample?, current: StageWindowSample, inventory: DesktopSnapshot,
                               previousAppearances: [DesktopWindowKey: UUID], enrolled: [NativeSpaceWindow: UUID],
                               restoredOriginals: [NativeSpaceWindow: StageWindowState] = [:]) -> [DesktopWindowKey: UUID] {
        let originalCoverage = inventory.revision == nativeRequestRevision &&
            inventory.native?.confirmsBoundWindows(Set(enrolled.keys)) == true
        guard inventory.sessionID == session, (inventory.revision == revision || originalCoverage),
              sessionAvailable() else { return [:] }
        if let previous {
            stageLifetimes.confirm(first: previous, second: current, previousAppearances: previousAppearances,
                                   appearances: lifetimes, enrolled: enrolled, restoredOriginals: restoredOriginals)
        }
        return lifetimes.filter { key, _ in enrolled[.init(pid: key.pid, birth: key.birth, number: key.number)] != nil }
    }
    @ObservationIgnored private var epoch = UUID()
    private struct ReadOutcome: Sendable {
        let snapshot: DesktopSnapshot
        let producerID: UUID
        /// Travels with this exact task result even after its action has ended.
        let stagedFor: UUID?
        /// A superseded idle read may report native facts, but cannot lend its
        /// window roster to a joining caller or commit management evidence.
        var environmentOnly = false
    }
    fileprivate struct ReadIdentity: Equatable, Sendable {
        let epoch: UUID, revision: UInt64
        /// Nil only for a failure before any producer was created or joined.
        let producer: UUID?
    }
    @MainActor private final class ObserverReadReceipt {
        enum Disposition {
            case observer
            case initialSelection(NativeSidebarNavigation.R4InitialReadBoundary)
            case superseded
        }
        var identity: ReadIdentity
        var minimizationAttempt: IdleObserverReadAttempt?
        let navigationEpoch: UUID, selection: NativeSidebarNavigation.R4DisplayStamp?
        var disposition = Disposition.observer
        init(epoch: UUID, revision: UInt64, navigation: NativeSidebarNavigation) {
            identity = .init(epoch: epoch, revision: revision, producer: nil)
            navigationEpoch = navigation.ownershipEpoch
            selection = navigation.lastAcceptedR4Selection
        }
        func mayPublish(_ navigation: NativeSidebarNavigation) -> Bool {
            guard case .observer = disposition else { return false }
            guard navigation.ownershipEpoch == navigationEpoch,
                  navigation.lastAcceptedR4Selection == selection else {
                disposition = .superseded; return false
            }
            return true
        }
    }

    /// An admitted observer must drain its actual producer, but a newer R4
    /// input ends its right to mutate the roster or publish an old failure.
    /// Only a complete sample actually begun after that accepted input
    /// may still serve the existing one-shot initial-selection read.
    private func acceptsObserverResult(_ publication: ObserverReadReceipt?, _ value: DesktopSnapshot?) -> Bool {
        guard let publication else { return true }
        guard publication.navigationEpoch == navigation.ownershipEpoch else {
            publication.disposition = .superseded; return false
        }
        let boundary: NativeSidebarNavigation.R4InitialReadBoundary?
        switch publication.disposition {
        case .superseded: return false
        case .initialSelection(let admitted): boundary = admitted
        case .observer:
            if publication.selection == navigation.lastAcceptedR4Selection { return true }
            boundary = navigation.lastAcceptedR4Selection.flatMap { navigation.initialR4ReadBoundary(for: $0.job) }
        }
        guard let boundary, let value, value.native?.catalogComplete == true,
              value.native?.windowLimitReached == false,
              initialSelectionDirectoryIsCurrent(value, after: boundary) else {
            publication.disposition = .superseded; return false
        }
        publication.disposition = .initialSelection(boundary)
        return true
    }
    @MainActor private final class CreatorReadCompletion {
        var mayPublish = false, mayNotifyObserver = false
        var publishedFailure = false
        var producerFinishedUptime: TimeInterval = 0
    }
    private struct ForegroundDisplay {
        let snapshot: DesktopSnapshot
        let identity: ReadIdentity
        let stamp: NativeSidebarNavigation.R4DisplayStamp
        let metadata: StageMetadataReadScope?
        // This records an ended scope, not permission to use it again. The
        // original job must still finish successfully and pass every UI fence.
        var metadataEnded: Bool
    }
    @ObservationIgnored private let foregroundPublisher = UUID()
    @ObservationIgnored private var foregroundDisplay: ForegroundDisplay?
    @ObservationIgnored private var latestReadIdentity: ReadIdentity?
    @ObservationIgnored private var latestSelectionRead: (identity: ReadIdentity, stamp: NativeSidebarNavigation.R4DisplayStamp)?
    @ObservationIgnored private var displayedReadIdentity: ReadIdentity?
    /// A closing directory may be the next observation's opening boundary. The
    /// token carries no physical state or write permission and can be consumed
    /// once, synchronously, in its ready metadata reservation. A completed
    /// primitive may explicitly hand it to the next primitive of the same choice.
    struct DirectoryBoundary: Equatable { fileprivate let id: UUID }
    /// A local receipt from the actual private Reader call. Its initializer and
    /// provenance stay in this file; copying/mutating snapshot alone cannot lend
    /// it as a closing boundary. It never represents a published full catalogue.
    @MainActor final class BoundDirectoryRead {
        let snapshot: DesktopSnapshot
        fileprivate let identity: ReadIdentity, publication: DesktopSnapshot
        fileprivate let metadata: StageMetadataReadScope
        fileprivate let selection: NativeSidebarNavigation.R4DisplayStamp
        fileprivate let windows: Set<NativeSpaceWindow>
        private var retained = false
        fileprivate func consume(_ value: DesktopSnapshot, within metadata: StageMetadataReadScope) -> Bool {
            guard !retained else { return false }
            retained = true
            return snapshot == value && self.metadata == metadata
        }
        fileprivate init(snapshot: DesktopSnapshot, identity: ReadIdentity, publication: DesktopSnapshot,
                         metadata: StageMetadataReadScope, selection: NativeSidebarNavigation.R4DisplayStamp,
                         windows: Set<NativeSpaceWindow>) {
            self.snapshot = snapshot; self.identity = identity; self.publication = publication
            self.metadata = metadata; self.selection = selection; self.windows = windows
        }
    }
    private struct ClosingDirectory {
        let token: DirectoryBoundary
        var metadata: StageMetadataReadScope
        let identity: ReadIdentity, snapshot: DesktopSnapshot
        let boundRead: BoundDirectoryRead?
        let selection: NativeSidebarNavigation.R4DisplayStamp?
        let confirmedAt: TimeInterval
        var awaitingNextScope = false, inherited = false
    }
    @ObservationIgnored private var directoryBoundary: ClosingDirectory?
    @ObservationIgnored var directoryBoundaryClock: (@MainActor () -> TimeInterval)?

    /// The completed selection preparation can supply the first Witness directory,
    /// once, in the same foreground choice. This retains no physical observation
    /// or write permission; that Witness still binds or reads every target
    /// and obtains a fresh closing directory. An intervening producer, action or
    /// reservation revocation simply sends the caller down its fresh-read path.
    func prepareInitialDirectory(_ value: DesktopSnapshot,
        afterSelection selectionBoundary: NativeSidebarNavigation.R4InitialReadBoundary? = nil,
        current: @escaping @MainActor () -> Bool)
        -> (@MainActor (StageMetadataReadScope) -> DesktopSnapshot?)? {
        guard metadataReservation == nil, let identity = latestReadIdentity, identity.producer != nil else { return nil }
        let stamp: NativeSidebarNavigation.R4DisplayStamp
        if let selectionBoundary {
            // A joined observer keeps its original producer identity. Only its
            // actual post-input metadata may open this proof, not publish UI.
            guard initialSelectionDirectoryIsCurrent(value, after: selectionBoundary) else { return nil }
            stamp = selectionBoundary.stamp
        } else {
            guard let producer = latestSelectionRead, producer.identity == identity else { return nil }
            stamp = producer.stamp
        }
        guard navigation.isActiveR4DisplayStamp(stamp),
              initialDirectoryIsCurrent(value, identity: identity, allowingFinishingObserver: selectionBoundary != nil),
              current() else { return nil }
        var consumed = false
        return { [weak self] metadata in
            guard !consumed else { return nil }
            consumed = true
            guard let self, metadata.purpose == .witness, self.hasMetadataReadScope(metadata),
                  self.navigation.isActiveR4DisplayStamp(stamp),
                  selectionBoundary.map({ self.initialSelectionDirectoryIsCurrent(value, after: $0) }) != false,
                  self.initialDirectoryIsCurrent(value, identity: identity), current() else { return nil }
            return value
        }
    }

    private func initialSelectionDirectoryIsCurrent(_ value: DesktopSnapshot,
        after boundary: NativeSidebarNavigation.R4InitialReadBoundary) -> Bool {
        let now = directoryBoundaryClock?() ?? ProcessInfo.processInfo.systemUptime
        // This offer precedes the job's first write. Projection/AX work does not
        // create an earlier expiry than the directory's own freshness contract;
        // the same input and the subsequent Witness still authorize every write.
        guard navigation.isCurrentInitialR4ReadBoundary(boundary), let native = value.native,
              value.sampledFrom > boundary.afterDate, native.beganUptime > boundary.afterUptime,
              value.nativeIsFresh(now: .now, uptime: now) else { return false }
        return true
    }

    private func initialDirectoryIsCurrent(_ value: DesktopSnapshot, identity: ReadIdentity,
                                            allowingFinishingObserver: Bool = false) -> Bool {
        let now = directoryBoundaryClock?() ?? ProcessInfo.processInfo.systemUptime
        return !Task.isCancelled && events != nil && observationRequested && sessionAvailable() &&
            pending == nil && (allowingFinishingObserver || admittedObserver == nil) && managementPendingReadID == nil &&
            identity.epoch == epoch && identity.revision == revision && identity == latestReadIdentity &&
            managementSnapshot == value && value.sessionID == session && value.revision == revision &&
            value.isStructurallyValid && value.topologyConsistent && value.native?.catalogComplete == true &&
            value.native?.windowLimitReached == false && value.nativeIsFresh(now: .now, uptime: now)
    }

    func retainClosingDirectory(_ value: DesktopSnapshot, within metadata: StageMetadataReadScope,
                                boundRead: BoundDirectoryRead? = nil) -> DirectoryBoundary? {
        directoryBoundary = nil
        guard metadata.purpose != .focusPreparation, let identity = latestReadIdentity, identity.producer != nil else { return nil }
        if let boundRead {
            guard boundRead.consume(value, within: metadata), boundRead.identity == identity else { return nil }
        } else if value.native?.boundWindows != nil { return nil }
        let token = DirectoryBoundary(id: UUID())
        let selection = boundRead?.selection ?? (latestSelectionRead?.identity == identity ? latestSelectionRead?.stamp : nil)
        // The Witness calls this only after its complete physical, closing and
        // focus validation. Bound the following unobserved gap, not time spent
        // completing that proof. The native sample retains its original age.
        let closing = ClosingDirectory(token: token, metadata: metadata, identity: identity, snapshot: value,
            boundRead: boundRead, selection: selection,
            confirmedAt: directoryBoundaryClock?() ?? ProcessInfo.processInfo.systemUptime)
        guard directoryBoundaryIsCurrent(closing, within: metadata) else { return nil }
        directoryBoundary = closing
        return token
    }

    func hasClosingDirectory(_ token: DirectoryBoundary, within metadata: StageMetadataReadScope) -> Bool {
        guard let closing = directoryBoundary, closing.token == token, closing.metadata == metadata,
              !closing.awaitingNextScope, !closing.inherited || directorySelectionIsCurrent(closing),
              directoryBoundaryIsCurrent(closing, within: metadata) else { return false }
        return true
    }

    func consumeClosingDirectory(_ token: DirectoryBoundary, within metadata: StageMetadataReadScope) -> DesktopSnapshot? {
        let current = hasClosingDirectory(token, within: metadata), closing = directoryBoundary
        directoryBoundary = nil
        return current ? closing?.snapshot : nil
    }

    func discardClosingDirectory() { directoryBoundary = nil }

    private func directorySelectionIsCurrent(_ closing: ClosingDirectory) -> Bool {
        guard let stamp = closing.selection else { return false }
        let sameRead: Bool
        if let bound = closing.boundRead {
            sameRead = bound.identity == closing.identity && bound.selection == stamp
        } else { sameRead = latestSelectionRead?.identity == closing.identity && latestSelectionRead?.stamp == stamp }
        return sameRead && navigation.isActiveR4DisplayStamp(stamp) && navigation.isCurrent(stamp.job)
    }

    private func directoryBoundaryIsCurrent(_ closing: ClosingDirectory, within metadata: StageMetadataReadScope) -> Bool {
        ((metadata.purpose == .witness && directorySelectionIsCurrent(closing)) ||
            metadata.purpose == .hide || metadata.purpose == .show || metadata.purpose == .focusPreparation || metadata.purpose == .focusConfirmation ||
            metadata.purpose == .placementConfirmation) &&
            hasMetadataReadScope(metadata) && directorySnapshotIsCurrent(closing)
    }

    private func directorySnapshotIsCurrent(_ closing: ClosingDirectory) -> Bool {
        let value = closing.snapshot, identity = closing.identity
        let now = directoryBoundaryClock?() ?? ProcessInfo.processInfo.systemUptime
        guard !Task.isCancelled, events != nil, observationRequested, sessionAvailable(),
              pending == nil, admittedObserver == nil, managementPendingReadID == nil,
              identity.epoch == epoch, identity.revision == revision, identity == latestReadIdentity,
              value.sessionID == session, value.revision == nativeRequestRevision,
              value.isStructurallyValid, value.topologyConsistent, let native = value.native,
              !native.windowLimitReached, native.endedUptime.isFinite, now.isFinite, closing.confirmedAt.isFinite,
              value.nativeIsFresh(now: .now, uptime: now),
              now >= closing.confirmedAt, now - closing.confirmedAt <= 0.1 else { return false }
        if let bound = closing.boundRead {
            return bound.snapshot == value && bound.identity == identity && managementSnapshot == bound.publication &&
                value.revision > identity.revision && native.boundWindows.map(Set.init) == bound.windows &&
                native.confirmsBoundWindows(bound.windows) && directorySelectionIsCurrent(closing)
        }
        return managementSnapshot == value && value.revision == revision && native.catalogComplete == true &&
            native.boundWindows == nil
    }

    /// Publishing a real sample is not successful selection or window authority.
    /// In particular, a late good result cannot overwrite a newer nil failure at
    /// the same request boundary when no producer could be started for that failure.
    private func publishDisplaySnapshot(_ value: DesktopSnapshot?, from identity: ReadIdentity) -> Bool {
        guard identity.epoch == epoch, identity.revision == revision,
              identity.producer == nil || latestReadIdentity == identity else { return false }
        if let displayed = displayedReadIdentity, displayed.epoch == identity.epoch {
            guard displayed.revision <= identity.revision,
                  displayed.revision != identity.revision || displayed.producer != nil || identity.producer == nil else { return false }
        }
        displayedReadIdentity = identity
        snapshot = value
        if let value, value.native?.windowLimitReached == false,
           value.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) {
            stageGallery?.finishReadGap()
        }
        return true
    }

    private func discardForegroundDisplay() {
        foregroundDisplay = nil
        navigation.cancelR4DisplayCompletion(for: foregroundPublisher)
    }

    private func isGoodForegroundDisplay(_ value: DesktopSnapshot?) -> Bool {
        guard let value, value.isStructurallyValid, value.topologyConsistent,
              let native = value.native, native.catalogComplete == true,
              native.accessibility == .available, native.spaces == .observed,
              native.stageManagerEnabled == false, !native.windowLimitReached,
              native.catalogIssues?.isEmpty != false else { return false }
        return true
    }

    @discardableResult
    private func publishForegroundDisplay(_ value: DesktopSnapshot?, from identity: ReadIdentity,
                                          stamp: NativeSidebarNavigation.R4DisplayStamp, coalesced: Bool) -> Bool {
        guard publishDisplaySnapshot(value, from: identity) else { return false }
        if value?.native?.windowLimitReached == false { departingPictures = nil }
        didPublishForegroundRead?(value?.revision)
        IndependentStageTrace.record("desktop-foreground-published", [
            "job": stamp.job.uuidString, "navigationEpoch": stamp.epoch.uuidString,
            "readRevision": identity.revision, "producer": identity.producer.map { $0.uuidString as Any } ?? NSNull(),
            "snapshotPresent": value != nil, "coalesced": coalesced,
            "catalogComplete": value?.native?.catalogComplete.map { $0 as Any } ?? NSNull()])
        return true
    }

    private func deferForegroundDisplay(_ value: DesktopSnapshot, from identity: ReadIdentity,
                                        stamp: NativeSidebarNavigation.R4DisplayStamp, metadata: StageMetadataReadScope?) -> Bool {
        guard managementPendingReadID == nil, managementSnapshot == value,
              metadata.map(hasMetadataReadScope) != false else { return false }
        foregroundDisplay = .init(snapshot: value, identity: identity, stamp: stamp,
                                  metadata: metadata, metadataEnded: metadata == nil)
        guard navigation.onR4DisplayCompletion(for: foregroundPublisher, stamp: stamp, finish: { [weak self] succeeded in
            self?.finishForegroundDisplay(stamp, succeeded: succeeded)
        }) else { foregroundDisplay = nil; return false }
        return true
    }

    private func finishForegroundDisplay(_ stamp: NativeSidebarNavigation.R4DisplayStamp, succeeded: Bool) {
        guard let candidate = foregroundDisplay, candidate.stamp == stamp else { return }
        foregroundDisplay = nil
        // A completed management receipt can outlive the scope that produced
        // it for presentation only. A new scope/producer, failure or epoch wins;
        // this callback neither keeps a scope open nor authorizes a window write.
        let now = foregroundPublicationClock?() ?? (Date(), ProcessInfo.processInfo.systemUptime)
        guard succeeded, !Task.isCancelled, observationRequested, events != nil,
              candidate.identity.epoch == epoch, candidate.identity.revision == revision,
              latestReadIdentity == candidate.identity, pending == nil, managementPendingReadID == nil,
              candidate.metadataEnded, metadataReservation == nil,
              managementSnapshot == candidate.snapshot, navigation.isActiveR4DisplayStamp(stamp),
              candidate.snapshot.nativeIsFresh(now: now.0, uptime: now.1) else { return }
        publishForegroundDisplay(candidate.snapshot, from: candidate.identity, stamp: stamp, coalesced: true)
    }
    struct IdleObserverReadContext {
        let current: @MainActor () -> Bool
        let sameOwner: @MainActor () -> Bool
        /// Positive same-owner work consumed this read's opportunity. This is
        /// separate from failing an environment or original-window check.
        let superseded: @MainActor () -> Bool
        let eligible: @MainActor (DesktopSnapshot) -> Bool
        let accepts: @MainActor (DesktopSnapshot, DesktopSnapshot) -> Bool
        /// Returns false if the original owner has already been replaced.
        let revoke: @MainActor () -> Bool
    }
    @MainActor private final class IdleObserverReadAttempt {
        let id = UUID(), observer: UUID, epoch: UUID, navigationEpoch: UUID, idleGeneration: UUID
        let date = Date(), uptime = ProcessInfo.processInfo.systemUptime
        let context: IdleObserverReadContext
        var first, second: (id: UUID, revision: UInt64)?
        var continuing = false
        init(observer: UUID, epoch: UUID, navigationEpoch: UUID, idleGeneration: UUID, context: IdleObserverReadContext) {
            self.observer = observer; self.epoch = epoch; self.navigationEpoch = navigationEpoch
            self.idleGeneration = idleGeneration; self.context = context
        }
    }
    private enum IdleObserverResolution { case publish(ReadOutcome?), environment(DesktopSnapshot), discard }
    @MainActor final class InitialDirectoryStaging {
        fileprivate enum Purpose: Equatable { case initial, heldPreparation, coordinatedOpening, coldOpening }
        fileprivate let id = UUID()
        fileprivate var registered = false
        fileprivate let purpose: Purpose
        fileprivate(set) var stagedRevision: UInt64?
        let cancellation = InitialDirectoryReadCancellation()
        fileprivate let eligible: @MainActor (DesktopSnapshot) -> Bool
        init(eligible: @escaping @MainActor (DesktopSnapshot) -> Bool) {
            self.eligible = eligible; purpose = .initial
        }
        private init(heldPreparation eligible: @escaping @MainActor (DesktopSnapshot) -> Bool) {
            self.eligible = eligible; purpose = .heldPreparation
        }
        static func heldPreparation(eligible: @escaping @MainActor (DesktopSnapshot) -> Bool) -> InitialDirectoryStaging {
            .init(heldPreparation: eligible)
        }
        private init(coordinatedOpening eligible: @escaping @MainActor (DesktopSnapshot) -> Bool) {
            self.eligible = eligible; purpose = .coordinatedOpening
        }
        static func coordinatedOpening(eligible: @escaping @MainActor (DesktopSnapshot) -> Bool) -> InitialDirectoryStaging {
            .init(coordinatedOpening: eligible)
        }
        private init(coldOpening eligible: @escaping @MainActor (DesktopSnapshot) -> Bool) {
            self.eligible = eligible; purpose = .coldOpening
        }
        static func coldOpening(eligible: @escaping @MainActor (DesktopSnapshot) -> Bool) -> InitialDirectoryStaging {
            .init(coldOpening: eligible)
        }
    }
    private struct InitialStage {
        let token: InitialDirectoryStaging, epoch: UUID
        let boundaryRevision: UInt64, date: Date, uptime: Double
        var request: (id: UUID, revision: UInt64)?
    }
    private struct PendingRead {
        let id: UUID, revision: UInt64
        let metadata: StageMetadataReadScope?
        let publication: ObserverReadReceipt?
        let task: Task<ReadOutcome?, Never>
    }
    @ObservationIgnored private var initialStage: InitialStage?
    @ObservationIgnored private var pending: PendingRead?
    @ObservationIgnored private var stageableRead: UUID?
    private struct MetadataReservation {
        let scope: StageMetadataReadScope, epoch: UUID
        let started: TimeInterval
        var ready = false
    }
    @ObservationIgnored private var metadataReservation: MetadataReservation?
    @ObservationIgnored private var metadataWaiters = [UUID: CheckedContinuation<Void, Never>]()
    @ObservationIgnored private var admittedObserver: UUID?
    @ObservationIgnored private var observerNavigationWait: UUID?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var events: AsyncStream<Void>.Continuation?
    @ObservationIgnored private var reportedCounts: [Int]?
    @ObservationIgnored weak var automaticTiling: DesktopAutomaticTiling?
    @ObservationIgnored var didSample: (() -> Void)?
    @ObservationIgnored var didBeginAfterActionRead: ((Date, TimeInterval) -> Void)?
    /// Deterministic test barrier for a late event-loop consumer of a shared read.
    @ObservationIgnored var beforePublishingRead: (@MainActor (UInt64?) async -> Void)?
    /// Test barrier after the original producer has committed management evidence,
    /// before only its creator can attempt foreground presentation.
    @ObservationIgnored var beforeForegroundReadPublication: (@MainActor (UInt64) async -> Void)?
    @ObservationIgnored var didPublishForegroundRead: ((UInt64?) -> Void)?
    /// Tests advance only the deferred display freshness boundary, not a native read.
    @ObservationIgnored var foregroundPublicationClock: (@MainActor () -> (Date, TimeInterval))?
    @ObservationIgnored var didFinishPublishingRead: ((UInt64?) -> Void)?
    @ObservationIgnored var didObserveEnvironmentOnly: ((DesktopSnapshot) -> Void)?
    @ObservationIgnored var didJoinPendingRead: ((UInt64) -> Void)?
    @ObservationIgnored var beforeFreshAfterActionRead: (@MainActor () async -> Void)?
    @ObservationIgnored var didWaitForMetadataRead: ((String) -> Void)?
    private var panelRequested = false
    private var managementRequested = false
    private var stageOwnershipObserved = false

    convenience init(read: @escaping Read, sessionAvailable: @escaping @MainActor () -> Bool = WindowContentPreview.sessionAvailable,
         fingerprint: @escaping @Sendable () -> Int? = CurrentDesktopWindows.windowNumbersFingerprint,
         readSidebarWindows: NativeSidebarWindowHistory.Read? = nil, stageGroupProfile: URL? = nil,
         navigation: NativeSidebarNavigation = .shared) {
        self.init(read: read, sessionAvailable: sessionAvailable, asynchronousFingerprint: { fingerprint() },
                  readSidebarWindows: readSidebarWindows, stageGroupProfile: stageGroupProfile, navigation: navigation)
    }

    init(read: @escaping Read, sessionAvailable: @escaping @MainActor () -> Bool = WindowContentPreview.sessionAvailable,
         asynchronousFingerprint: @escaping @Sendable () async -> Int?,
         readSidebarWindows: NativeSidebarWindowHistory.Read? = nil, stageGroupProfile: URL? = nil,
         navigation: NativeSidebarNavigation = .shared) {
        let store = StageGroupStore(profile: stageGroupProfile)
        groups = store
        stageEngine = StageWindowEngineHost(profile:stageGroupProfile,store:store)
        self.readSidebarWindows = readSidebarWindows
        self.read = read; self.sessionAvailable = sessionAvailable; self.fingerprint = asynchronousFingerprint
        self.navigation = navigation
        stageEngine.attach(to:self)
    }

    private func metadataChanged() {
        let waiters = metadataWaiters.values
        metadataWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private func waitForMetadataChange(_ reason: String) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(); return }
                metadataWaiters[id] = continuation
                didWaitForMetadataRead?(reason)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.metadataWaiters.removeValue(forKey: id)?.resume() }
        }
    }

    /// Identity of the original reservation, including its producer/observer
    /// drain. This is not readiness or permission to read/write window state.
    func hasMetadataReadReservation(_ scope: StageMetadataReadScope) -> Bool {
        metadataReservation?.scope == scope && metadataReservation?.epoch == epoch
    }

    func hasMetadataReadScope(_ scope: StageMetadataReadScope) -> Bool {
        hasMetadataReadReservation(scope) && metadataReservation?.ready == true
    }

    func isMetadataReadScopeWaitingForObserver(_ scope: StageMetadataReadScope) -> Bool {
        hasMetadataReadReservation(scope) &&
            metadataReservation?.ready == false && admittedObserver != nil
    }

    /// An older navigation epoch's observer drained without publishing. The
    /// new read has no directory or window proof yet; an unchanged idle owner
    /// can wait for the next ordinary publication instead of returning windows.
    struct ObserverDirectoryUnavailable: Error {}

    /// Close ordinary admission first. Every already-admitted producer and the
    /// exact observer publication turn finish normally before foreground reads.
    func acquireMetadataReadScope(_ scope: StageMetadataReadScope, current: @MainActor () -> Bool) async throws {
        // Only the immediate next ordinary primitive can receive the offer.
        // It is never held across a wait for another reservation or producer.
        if var closing = directoryBoundary, closing.awaitingNextScope, metadataReservation == nil,
           scope != closing.metadata, scope.purpose == .hide || scope.purpose == .show || scope.purpose == .focusPreparation,
           closing.metadata.purpose != .witness || scope.purpose == .hide || scope.purpose == .show,
           directorySelectionIsCurrent(closing), directorySnapshotIsCurrent(closing) {
            closing.metadata = scope; closing.awaitingNextScope = false; closing.inherited = true
            directoryBoundary = closing
        } else { directoryBoundary = nil }
        discardForegroundDisplay()
        let expected = epoch, navigationEpoch = navigation.ownershipEpoch
        let started = ProcessInfo.processInfo.systemUptime
        var drainingObserver: ObserverReadReceipt?
        func valid() -> Bool {
            !Task.isCancelled && expected == epoch && events != nil && observationRequested && current()
        }
        do {
            while metadataReservation != nil {
                guard valid() else { throw StageSwitchError.interrupted }
                await waitForMetadataChange("acquire")
            }
            guard valid() else { throw StageSwitchError.interrupted }
            drainingObserver = pending?.publication
            metadataReservation = .init(scope: scope, epoch: expected, started: started)
            IndependentStageTrace.record("metadata-scope-reserved", ["scope": scope.id.uuidString,
                "purpose": scope.purpose.rawValue, "epoch": expected.uuidString,
                "pendingProducer": pending != nil, "pendingPublisher": admittedObserver != nil,
                "queuedMS": (ProcessInfo.processInfo.systemUptime - started) * 1000])
            while pending != nil || admittedObserver != nil {
                guard valid(), metadataReservation?.scope == scope else { throw StageSwitchError.interrupted }
                await waitForMetadataChange("drain")
            }
            guard valid(), metadataReservation?.scope == scope else { throw StageSwitchError.interrupted }
            metadataReservation?.ready = true
            IndependentStageTrace.record("metadata-scope-drained", ["scope": scope.id.uuidString,
                "purpose": scope.purpose.rawValue, "epoch": expected.uuidString,
                "pendingProducer": pending != nil, "pendingPublisher": admittedObserver != nil,
                "durationMS": (ProcessInfo.processInfo.systemUptime - started) * 1000])
        } catch {
            let supersededDirectory: Bool
            if (error as? StageSwitchError) == .interrupted, !Task.isCancelled,
               scope.purpose == .witness, expected == epoch, navigationEpoch == navigation.ownershipEpoch,
               events != nil, observationRequested, sessionAvailable(), managementSnapshot == nil,
               metadataReservation?.scope == scope, metadataReservation?.ready == false,
               let drainingObserver, drainingObserver.navigationEpoch != navigationEpoch,
               case .superseded = drainingObserver.disposition {
                supersededDirectory = true
            } else { supersededDirectory = false }
            endMetadataReadScope(scope)
            if supersededDirectory { throw ObserverDirectoryUnavailable() }
            throw error
        }
    }

    @discardableResult
    func endMetadataReadScope(_ scope: StageMetadataReadScope, handingOff token: DirectoryBoundary? = nil) -> Bool {
        var handedOff = false
        if var closing = directoryBoundary, closing.metadata == scope {
            if closing.token == token, !closing.awaitingNextScope, !closing.inherited,
               directorySelectionIsCurrent(closing),
               directoryBoundaryIsCurrent(closing, within: scope) {
                closing.awaitingNextScope = true; directoryBoundary = closing; handedOff = true
            } else { directoryBoundary = nil }
        }
        if let reservation = metadataReservation, reservation.scope == scope {
            if var candidate = foregroundDisplay, candidate.metadata == scope {
                if !Task.isCancelled, reservation.epoch == epoch, reservation.ready, pending == nil,
                   managementPendingReadID == nil, latestReadIdentity == candidate.identity,
                   managementSnapshot == candidate.snapshot, navigation.isActiveR4DisplayStamp(candidate.stamp) {
                    candidate.metadataEnded = true
                    foregroundDisplay = candidate
                } else { discardForegroundDisplay() }
            }
            metadataReservation = nil
            // An owner cancelled/frozen while its read awaited the helper. Its
            // late result cannot mutate the feed after this scope was revoked.
            if let pending, pending.metadata == scope {
                pending.task.cancel()
                // A finished producer may still have a waiter draining pending.
                // Ending that completed scope must preserve its verified result.
                if managementPendingReadID == pending.id { revokeManagementObservation() }
            }
            IndependentStageTrace.record("metadata-scope-ended", ["scope": scope.id.uuidString,
                "purpose": scope.purpose.rawValue, "epoch": reservation.epoch.uuidString, "drained": reservation.ready,
                "durationMS": (ProcessInfo.processInfo.systemUptime - reservation.started) * 1000])
        }
        metadataChanged()
        return handedOff
    }

    private func admitObserver() async -> UUID? {
        let expected = epoch
        while true {
            guard !Task.isCancelled, expected == epoch, events != nil else { return nil }
            if navigation.blocksObserverAdmission {
                // Wait before acquiring either a publication token or a pending
                // producer. Foreground reads must never drain an observer that
                // is itself waiting for that foreground navigation to finish.
                let id = UUID(), started = ProcessInfo.processInfo.systemUptime
                observerNavigationWait = id
                IndependentStageTrace.record("observer-navigation-wait-enter", ["waiter": id.uuidString,
                    "epoch": expected.uuidString, "revision": revision])
                didWaitForMetadataRead?("observer-navigation")
                let ready = await navigation.waitForObserverAdmission(id) { [weak self] in
                    self?.epoch == expected && self?.events != nil
                }
                if observerNavigationWait == id { observerNavigationWait = nil }
                IndependentStageTrace.record("observer-navigation-wait-exit", ["waiter": id.uuidString,
                    "durationMS": (ProcessInfo.processInfo.systemUptime - started) * 1000,
                    "ready": ready, "blocked": navigation.blocksObserverAdmission, "dispatching": navigation.isDispatching,
                    "epochMatches": expected == epoch, "cancelled": Task.isCancelled])
                // A navigation epoch change revokes that wait, not this observation
                // request. Recheck feed lifetime and the current queue before admission.
                continue
            }
            if metadataReservation != nil {
                await waitForMetadataChange("observer")
                continue
            }
            let id = UUID()
            directoryBoundary = nil
            admittedObserver = id
            return id
        }
    }

    private func idleObserverAttempt(_ observer: UUID) -> IdleObserverReadAttempt? {
        // After observer admission, capture positive idle before the first native read await.
        guard admittedObserver == observer, let idle = navigation.idleGeneration else { return nil }
        let context = makeIdleObserverReadContext.map { $0() } ?? stageEngine.idleObserverReadContext(navigation: navigation)
        guard let context, context.current(), navigation.idleGeneration == idle else { return nil }
        return .init(observer: observer, epoch: epoch, navigationEpoch: navigation.ownershipEpoch,
                     idleGeneration: idle, context: context)
    }

    private func idleObserverIsCurrent(_ attempt: IdleObserverReadAttempt) -> Bool {
        !Task.isCancelled && epoch == attempt.epoch && admittedObserver == attempt.observer &&
            events != nil && observationRequested && navigation.ownershipEpoch == attempt.navigationEpoch &&
            navigation.idleGeneration == attempt.idleGeneration && attempt.context.current()
    }

    private func idleObserverOwnsLatest(_ attempt: IdleObserverReadAttempt, request: (id: UUID, revision: UInt64)) -> Bool {
        // A newer producer may have already finished and removed pending. Its
        // completed management observation must not be cleared by this old turn.
        epoch == attempt.epoch && admittedObserver == attempt.observer && revision == request.revision &&
            pending == nil && managementPendingReadID == nil &&
            (attempt.first?.id == request.id || attempt.second?.id == request.id)
    }

    private func abandonIdleObserver(_ attempt: IdleObserverReadAttempt, request: (id: UUID, revision: UInt64),
                                     rejectedProof: Bool = false) {
        // A foreground selection can begin while this admitted observer is
        // finishing its native read. Losing that captured idle turn invalidates
        // its publication, not the newer selection's unchanged engine owner.
        // Bad/nil native reads still take the original environment failure path
        // below; a current idle context losing authority still revokes here.
        if !rejectedProof && attempt.context.superseded() { changed(); return }
        if navigation.ownershipEpoch == attempt.navigationEpoch,
           navigation.idleGeneration == attempt.idleGeneration,
           idleObserverOwnsLatest(attempt, request: request), attempt.context.revoke(),
           idleObserverOwnsLatest(attempt, request: request) {
            revokeManagementObservation()
        }
        changed()
    }

    private func resolveIdleObserver(_ outcome: ReadOutcome?, attempt: IdleObserverReadAttempt?,
                                     publication: ObserverReadReceipt) async -> IdleObserverResolution {
        guard let attempt, let outcome, outcome.stagedFor == attempt.id,
              let first = attempt.first, outcome.producerID == first.id, outcome.snapshot.revision == first.revision
        else { return .publish(outcome) }
        guard idleObserverOwnsLatest(attempt, request: first) else {
            changed(); return .discard // Another producer owns its own result, even if already drained.
        }
        guard !attempt.continuing, idleObserverIsCurrent(attempt) else {
            abandonIdleObserver(attempt, request: first); return .discard
        }
        attempt.continuing = true
        let boundaryDate = Date(), boundaryUptime = ProcessInfo.processInfo.systemUptime
        // Preserve the existing observer's admission across the extra read. A
        // foreground metadata reservation may be waiting for this exact turn.
        let next = await readOutcome(observer: attempt.observer, idleAttempt: attempt, publication: publication)
        guard let second = attempt.second else {
            abandonIdleObserver(attempt, request: first); return .discard
        }
        guard second.revision > first.revision,
              idleObserverOwnsLatest(attempt, request: second), next == nil || next?.producerID == second.id else {
            changed(); return .discard
        }
        // A foreground helper owns its own staging decision. Never publish or
        // revoke that helper's failed read through the older observer context.
        if next?.stagedFor != nil { changed(); return .discard }
        if Task.isCancelled { abandonIdleObserver(attempt, request: second); return .discard }
        // Normal bad/nil outcomes already replaced management evidence. Publish
        // them through the original fail-closed environment path without retry.
        guard let next, next.snapshot.native?.catalogComplete == true else {
            guard attempt.context.sameOwner() else { changed(); return .discard }
            return .publish(next)
        }
        guard next.snapshot.revision == second.revision,
              next.snapshot.sampledFrom > boundaryDate,
              next.snapshot.native.map({ $0.beganUptime > boundaryUptime }) == true,
              next.snapshot.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) else {
            abandonIdleObserver(attempt, request: second, rejectedProof: true); return .discard
        }
        if attempt.context.sameOwner(), next.environmentOnly || attempt.context.superseded() {
            // The successor owns window proof and display publication. A fresh
            // native result still reaches the existing environment handler so
            // a real Space, Stage Manager or permission loss is not discarded.
            return .environment(next.snapshot)
        }
        guard idleObserverIsCurrent(attempt),
              attempt.context.accepts(outcome.snapshot, next.snapshot), idleObserverIsCurrent(attempt) else {
            abandonIdleObserver(attempt, request: second, rejectedProof: true); return .discard
        }
        IndependentStageTrace.record("idle-observer-directory-confirmed", ["firstRevision": first.revision,
            "revision": second.revision, "observer": attempt.observer.uuidString])
        return .publish(next)
    }

    #if DEBUG
    var verificationObserverState: [String: Any] {
        let gate = StagePreviewCaptureGate.shared
        return ["panelRequested": panelRequested, "observationRequested": observationRequested,
                "eventStream": events != nil, "loop": loop != nil, "sessionAvailable": sessionAvailable(),
                "pendingRead": pending != nil, "admittedObserver": admittedObserver != nil,
                "reservedMetadata": metadataReservation != nil, "revision": revision,
                "capturesPending": gate.pendingCount, "capturesSuspended": gate.suspended,
                "permitsCapture": gate.permitsCapture, "lastUnconfirmedStop": WindowFrameStream.lastUnconfirmedStop as Any? ?? NSNull(),
                "lastRejectedStartReadback": WindowFrameStream.lastRejectedStartReadback as Any? ?? NSNull()]
    }
    #endif
    func changed() { events?.yield(()) }

    func cardAppeared(_ member: NativeSidebarMember) {
        guard let key = member.location?.window else { return }
        pendingAudit?.event("background-card-appeared", window: key)
    }

    func invalidate(preservingOriginalWindows: Bool = false, reason: String = "invalidate") {
        discardForegroundDisplay()
        if let id = observerNavigationWait { navigation.cancelObserverWait(id); observerNavigationWait = nil }
        if preservingOriginalWindows { holdDisplayedRoster() }
        else { departingPictures = nil }
        stageEngine.freeze()
        boundSidebarPair?.revoke(.feedInvalidated)
        windowAudit?.sample(feed: session, epoch: epoch, revision: revision)?.event("invalidate",
            ["reason": reason, "keepsOriginals": preservingOriginalWindows, "panelRequested": panelRequested])
        if !preservingOriginalWindows { sidebarWindows = .init() }
        epoch = UUID()
        metadataReservation = nil
        metadataChanged()
        initialStage = nil
        stageableRead = nil
        latestReadIdentity = nil
        latestSelectionRead = nil
        displayedReadIdentity = nil
        pending?.task.cancel()
        pending = nil
        snapshot = nil
        revokeManagementObservation()
        nativeFullscreenSeen = false
        if !preservingOriginalWindows { pickerCatalogs.removeAll() }
        publishSplitPresentation([], pickers: preservingOriginalWindows ? splitPickerDisplays : [])
        if preservingOriginalWindows && splitObservationAllowed {
            sampleNextSpace = true
            updateObservation()
        }
        lifetimes.removeAll()
        stageGallery?.finishReadGap()
        retry?.cancel(); retry = nil; failures = 0
        didSample?()
        changed()
    }

    func observe(_ enable: Bool) {
        windowAudit?.sample(feed: session, epoch: epoch, revision: revision)?.event("panel-observation", ["enabled": enable])
        panelRequested = enable
        if !enable { sidebarWindows = .init(); departingPictures = nil }
        updateObservation()
    }

    func observeManagement(_ enable: Bool) {
        managementRequested = enable
        updateObservation()
    }

    func observeStageOwnership(_ enabled: Bool) {
        guard enabled != stageOwnershipObserved else { return }
        stageOwnershipObserved = enabled
        updateObservation()
    }

    private var observationRequested: Bool {
        panelRequested || managementRequested || stageOwnershipObserved || (splitObservationAllowed && (fullscreenHint || sampleNextSpace || nativeFullscreenSeen || !splitPickerDisplays.isEmpty))
    }

    private func updateObservation() {
        if !observationRequested {
            guard loop != nil || events != nil || snapshot != nil else { return }
            events?.finish(); events = nil
            loop?.cancel(); loop = nil
            invalidate()
            return
        }
        guard loop == nil else { return }
        let (stream, events) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.events = events
        // The full roster establishes the first display state. A slow or queued
        // window-number hint must not delay it; hints only request later reads.
        events.yield(())
        let fingerprint = self.fingerprint
        loop = Task { [weak self] in
            let workspace = NSWorkspace.shared.notificationCenter
            let termination = workspace.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    do { try await stageEngine.processEnded(pid, in: self) }
                    catch { groupIssue = error.localizedDescription }
                }
            }
            defer { workspace.removeObserver(termination) }
            let detector = Task {
                var previous: Int?, last = ContinuousClock.now
                var settleUntil = last
                var settledDragCount = CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDragged)
                while !Task.isCancelled {
                    // WindowServer enumeration can block even when only IDs are requested.
                    // This wake-up hint must never hold the actor needed to consume a click's
                    // fresh native observation. Only the full reader can authorize a dispatch.
                    let numbers = await Task.detached(priority: .utility, operation: fingerprint).value
                    guard !Task.isCancelled else { return }
                    let now = ContinuousClock.now
                    if let numbers, numbers != previous {
                        previous = numbers
                        // WindowServer's numbers can precede the settled Space membership.
                        settleUntil = now.advanced(by: .milliseconds(760))
                    }
                    // A resize or move need not change the window list. Refresh on mouse
                    // release without monitoring events or reading their coordinates.
                    var dragEnded = false
                    if !CGEventSource.buttonState(.combinedSessionState, button: .left) {
                        let count = CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDragged)
                        dragEnded = count != settledDragCount
                        settledDragCount = count
                    }
                    if dragEnded || now < settleUntil || now - last >= .seconds(3) {
                        last = now; events.yield(())
                    }
                    do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                }
            }
            defer { detector.cancel() }
            for await _ in stream {
                guard !Task.isCancelled, let self else { return }
                let expected = epoch
                // A directory observation does not write windows. Revoking the
                // preview here repeatedly stopped cold streams before their first
                // frame. Gallery admission yields to navigation; minimization
                // and return own their actual capture teardown.
                guard let observer = await admitObserver() else { continue }
                defer {
                    if admittedObserver == observer { admittedObserver = nil }
                    metadataChanged()
                }
                let idleAttempt = idleObserverAttempt(observer)
                let publication = ObserverReadReceipt(epoch: expected, revision: revision, navigation: navigation)
                var outcome = await readOutcome(observer: observer, idleAttempt: idleAttempt, publication: publication)
                defer { didFinishPublishingRead?(outcome?.snapshot.revision) }
                if let beforePublishingRead { await beforePublishingRead(outcome?.snapshot.revision) }
                guard publication.mayPublish(navigation) else { changed(); continue }
                switch await resolveIdleObserver(outcome, attempt: publication.minimizationAttempt ?? idleAttempt, publication: publication) {
                case .discard: continue
                case .environment(let native):
                    guard !Task.isCancelled, expected == epoch, publication.mayPublish(navigation) else { continue }
                    stageEngine.observeEnvironment(native)
                    didObserveEnvironmentOnly?(native)
                    changed(); continue
                case .publish(let resolved): outcome = resolved
                }
                guard !Task.isCancelled, expected == epoch else { continue }
                guard publication.mayPublish(navigation) else { changed(); continue }
                if let outcome, let token = outcome.stagedFor {
                    IndependentStageTrace.record("desktop-read-publication-staged", ["revision": outcome.snapshot.revision,
                                                                                     "token": token.uuidString])
                    continue
                }
                let next = outcome?.snapshot
                guard publishDisplaySnapshot(next, from: publication.identity) else {
                    changed(); continue
                }
                if ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil {
                    let publishedAt = Date(), publicationUptime = ProcessInfo.processInfo.systemUptime
                    func finite(_ value: Double?) -> Any {
                        guard let value, value.isFinite else { return NSNull() }
                        return value
                    }
                    IndependentStageTrace.record("desktop-observer-published", [
                        "observer": observer.uuidString, "epoch": expected.uuidString,
                        "readRevision": publication.identity.revision,
                        "snapshotPresent": next != nil,
                        "snapshotSession": next.map { $0.sessionID.uuidString as Any } ?? NSNull(),
                        "snapshotRevision": next.map { $0.revision as Any } ?? NSNull(),
                        "catalogComplete": (next?.native?.catalogComplete).map { $0 as Any } ?? NSNull(),
                        "navigationEpoch": navigation.ownershipEpoch.uuidString,
                        "dispatching": navigation.isDispatching, "publicationUptime": finite(publicationUptime),
                        "nativeBeganUptime": finite(next?.native?.beganUptime),
                        "nativeEndedUptime": finite(next?.native?.endedUptime),
                        "wallSampledToAgeMS": finite(next.map { publishedAt.timeIntervalSince($0.sampledTo) * 1000 }),
                        "nativeFreshAtPublication": next.map {
                            $0.nativeIsFresh(now: publishedAt, uptime: publicationUptime) as Any
                        } ?? NSNull()])
                }
                if next?.native?.windowLimitReached == false || !sessionAvailable() { departingPictures = nil }
                stageEngine.observeEnvironment(next)
                if next?.native?.stageManagerEnabled == false {
                    stageEngine.ordinaryContextObserved()
                    stageEngine.refreshHeld(feed:self)
                }
                sampleSplitPresentation(next)
                guard !Task.isCancelled, expected == epoch else { continue }
                if let next, pendingAudit?.revision == next.revision { pendingAudit?.snapshot(next, stage: "publish") }
                retry?.cancel()
                retry = nil
                if next != nil {
                    failures = 0
                } else {
                    failures = min(4, failures + 1)
                    let delay = [180, 360, 720, 1500][failures - 1]
                    retry = Task {
                        do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                        guard expected == epoch else { return }
                        events.yield(())
                    }
                }
                didSample?()
                if let next {
                    let presented = next.windows.filter(next.isCurrentDesktopWindow)
                    let counts = [presented.count, presented.filter { $0.metadata?.onActiveDesktop == false }.count, next.windows.count]
                    if counts != reportedCounts {
                        reportedCounts = counts
                        Logger(subsystem: "com.holdsnow.nearpane.alpha", category: "WindowOverview")
                            .info("Current desktop windows: total=\(counts[0], privacy: .public) background=\(counts[1], privacy: .public) inventory=\(counts[2], privacy: .public)")
                    }
                }
            }
        }
    }

    /// Used on both sides of a background picture batch and before an explicit click.
    /// Concurrent consumers join the same in-flight read.
    private var firstObserved = [DesktopWindowKey: UInt64]()
    private var nextOrdinal: UInt64 = 0

    func ordered(_ windows: [WindowObservation], on display: String? = nil) -> [WindowObservation] {
        let ranks = display.flatMap(UUID.init(uuidString:)).map { id in
            Dictionary(uniqueKeysWithValues: groups.groups(on: id).enumerated().flatMap { index, group in
                group.members.map { ($0.windowHint, index) }
            })
        } ?? [:]
        func groupRank(_ w: WindowObservation) -> Int {
            guard let k = DesktopWindowKey(w) else { return .max }
            return ranks[.init(pid: k.pid, birth: k.birth, number: k.number)] ?? .max
        }
        func ordinal(_ window: WindowObservation) -> UInt64 {
            guard let m = window.metadata, let birth = m.launchMicroseconds else { return .max }
            return firstObserved[.init(pid: m.pid, birth: birth, number: m.number)] ?? .max
        }
        return windows.sorted { (groupRank($0), ordinal($0), $0.id) < (groupRank($1), ordinal($1), $1.id) }
    }

    var hasCurrentR4Selection: Bool {
        guard let stamp = navigation.activeR4DisplayStamp else { return false }
        return navigation.isCurrent(stamp.job)
    }

    /// Private evidence for an already-bound ordinary owner. It shares the existing
    /// Reader service, but never enters readOutcome, management/UI publication or
    /// the lifetime directory. A failed/changed scope asks the caller for a full read.
    func readBoundWindows(_ windows: [NativeSpaceWindow], within metadata: StageMetadataReadScope,
                          incomplete: @MainActor () -> Void = {},
                          current: @MainActor () -> Bool) async -> BoundDirectoryRead? {
        guard DesktopReadRequest.validBoundWindows(windows), !Task.isCancelled,
              let stamp = navigation.activeR4DisplayStamp, navigation.isCurrent(stamp.job),
              hasMetadataReadScope(metadata), metadata.purpose != .restoreShow,
              pending == nil, managementPendingReadID == nil, admittedObserver == nil,
              initialStage == nil, events != nil, observationRequested, sessionAvailable(), current(),
              let originalProducer = latestReadIdentity, originalProducer.producer != nil,
              originalProducer.epoch == epoch, originalProducer.revision == revision,
              let publication = managementSnapshot, publication.sessionID == session, publication.revision == revision,
              publication.isStructurallyValid, publication.native?.boundWindows == nil else { return nil }
        let originalEpoch = epoch, originalRevision = revision
        directoryBoundary = nil
        nativeRequestRevision &+= 1
        let request = DesktopReadRequest(session: session, revision: nativeRequestRevision, parentPID: getpid(),
            fixtureWindows: nil, anchors: [], experimentalSpaces: false, boundWindows: windows)
        let began = ProcessInfo.processInfo.systemUptime
        let result = try? await read(request)
        guard !Task.isCancelled, epoch == originalEpoch, revision == originalRevision,
              latestReadIdentity == originalProducer, managementSnapshot == publication,
              nativeRequestRevision == request.revision,
              navigation.isActiveR4DisplayStamp(stamp), navigation.isCurrent(stamp.job),
              hasMetadataReadScope(metadata), pending == nil, managementPendingReadID == nil,
              admittedObserver == nil, initialStage == nil, events != nil, observationRequested,
              sessionAvailable(), current(), let result,
              result.sessionID == request.session, result.revision == request.revision, result.isStructurallyValid,
              let native = result.native, native.beganUptime >= began,
              native.boundWindows.map(Set.init) == Set(windows) else { return nil }
        let confirmed = native.confirmsBoundWindows(Set(windows))
        guard result.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) else { return nil }
        guard confirmed else {
            // Only a current, structurally valid reply can report missing coverage.
            if native.boundWindowReadComplete == false {
                incomplete()
                IndependentStageTrace.record("bound-directory-incomplete", [
                    "requestRevision": request.revision, "hasCatalogIssues": native.catalogIssues?.isEmpty == false])
            }
            return nil
        }
        return .init(snapshot: result, identity: originalProducer, publication: publication,
                     metadata: metadata, selection: stamp, windows: Set(windows))
    }

    /// A gesture cannot use a coalesced inventory that started before its input or before its AX write.
    func readAfterAction(staging: InitialDirectoryStaging? = nil,
                         within metadata: StageMetadataReadScope? = nil,
                         afterSelection selectionBoundary: NativeSidebarNavigation.R4InitialReadBoundary? = nil) async -> DesktopSnapshot? {
        directoryBoundary = nil
        let enteringEpoch = epoch
        func selectionIsCurrent() -> Bool {
            selectionBoundary.map { navigation.isCurrentInitialR4ReadBoundary($0) } ?? true
        }
        guard selectionBoundary == nil || (staging == nil && metadata == nil), selectionIsCurrent() else { return nil }
        while metadata == nil && metadataReservation != nil {
            guard !Task.isCancelled, enteringEpoch == epoch, selectionIsCurrent() else { return nil }
            await waitForMetadataChange("after-action")
        }
        guard enteringEpoch == epoch, metadata.map(hasMetadataReadScope) != false, selectionIsCurrent() else { return nil }
        let boundary = revision, expected = epoch, started = ProcessInfo.processInfo.systemUptime
        let afterDate = selectionBoundary?.afterDate ?? Date(), afterUptime = selectionBoundary?.afterUptime ?? started
        var registeredStaging: InitialDirectoryStaging?
        if let staging, !staging.registered, initialStage == nil {
            staging.registered = true
            registeredStaging = staging
            initialStage = .init(token: staging, epoch: expected, boundaryRevision: boundary,
                                 date: afterDate, uptime: afterUptime)
        }
        var priorMS: Double = 0, freshMS: Double = 0, receivedRevision: UInt64 = 0
        var freshRequestedUptime: TimeInterval?
        var step = "waiting-prior", completed = false, hadPrior = false, reusedPrior = false
        var priorResult: DesktopSnapshot?
        var priorIdentity: ReadIdentity?
        defer {
            if let registeredStaging, initialStage?.token.id == registeredStaging.id { initialStage = nil }
            var facts: [String: Any] = ["step": step, "completed": completed,
                "durationMS": (ProcessInfo.processInfo.systemUptime - started) * 1000,
                "priorWaitMS": priorMS, "freshReadMS": freshMS, "hadPrior": hadPrior,
                "reusedPrior": reusedPrior, "boundaryDate": afterDate.timeIntervalSince1970, "boundaryUptime": afterUptime,
                "boundaryRevision": boundary, "receivedRevision": receivedRevision, "revision": revision,
                "epochMatches": epoch == expected, "cancelled": Task.isCancelled, "pendingRead": pending != nil]
            if let freshRequestedUptime { facts["freshRequestedUptime"] = freshRequestedUptime }
            if let selectionBoundary {
                facts["selectionBoundaryJob"] = selectionBoundary.stamp.job.uuidString
                facts["selectionAcceptedUptime"] = selectionBoundary.uptime
            }
            if let priorResult {
                facts["priorRevision"] = priorResult.revision
                facts["priorSampledFrom"] = priorResult.sampledFrom.timeIntervalSince1970
                if let native = priorResult.native { facts["priorNativeBeganUptime"] = native.beganUptime }
            }
            IndependentStageTrace.record("after-action-directory-read", facts)
        }
        didBeginAfterActionRead?(afterDate, afterUptime)
        if let prior = pending {
            hadPrior = true
            priorIdentity = .init(epoch: expected, revision: prior.revision, producer: prior.id)
            let began = ProcessInfo.processInfo.systemUptime
            let result = await prior.task.value
            if result?.environmentOnly != true, acceptsObserverResult(prior.publication, result?.snapshot) {
                priorResult = result?.snapshot
            }
            priorMS = (ProcessInfo.processInfo.systemUptime - began) * 1000
            if pending?.id == prior.id { pending = nil; metadataChanged() }
        }
        step = "epoch-after-prior"
        guard epoch == expected, selectionIsCurrent() else { return nil }
        step = "observation-after-prior"
        guard !Task.isCancelled, observationRequested, events != nil else { return nil }
        guard metadata.map(hasMetadataReadScope) != false else { return nil }
        // A queued request may not have begun its actual native sample until
        // after this call. Reuse only that complete, still-fresh sample; retain
        // its real revision so the next serial read must establish a later one.
        if let priorResult, priorResult.sessionID == session, priorResult.revision == boundary,
           priorResult.isStructurallyValid, let native = priorResult.native,
           native.catalogComplete == true, !native.windowLimitReached,
           priorResult.sampledFrom > afterDate, native.beganUptime > afterUptime,
           selectionBoundary.map({ initialSelectionDirectoryIsCurrent(priorResult, after: $0) &&
               revision == boundary && latestReadIdentity == priorIdentity &&
               managementPendingReadID == nil && managementSnapshot == priorResult }) != false {
            step = "session-after-prior"
            guard sessionAvailable() else {
                revokeManagementObservation()
                if epoch == expected, revision == boundary {
                    latestReadIdentity = .init(epoch: expected, revision: boundary, producer: nil)
                    if navigation.activeR4DisplayStamp != nil, observerNavigationWait == nil { changed() }
                }
                departingPictures = nil
                boundSidebarPair?.revoke(.feedInvalidated)
                lifetimes.removeAll()
                stageGallery?.finishReadGap()
                sidebarWindows = .init()
                return nil
            }
            guard !Task.isCancelled, selectionIsCurrent() else { return nil }
            if priorResult.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) {
                receivedRevision = priorResult.revision
                reusedPrior = true; step = "complete"; completed = true
                return priorResult
            }
        }
        step = "fresh-read"
        if let beforeFreshAfterActionRead { await beforeFreshAfterActionRead() }
        guard selectionIsCurrent() else { return nil }
        let began = ProcessInfo.processInfo.systemUptime
        freshRequestedUptime = began
        let result = (await readOutcome(staging: registeredStaging, within: metadata))?.snapshot
        freshMS = (ProcessInfo.processInfo.systemUptime - began) * 1000
        step = "fresh-read-unavailable"
        guard let fresh = result else { return nil }
        receivedRevision = fresh.revision
        step = "fresh-read-revision"
        guard fresh.revision > boundary else { return nil }
        step = "epoch-after-fresh"
        guard epoch == expected, metadata.map(hasMetadataReadScope) != false, selectionIsCurrent() else { return nil }
        step = "complete"; completed = true
        return fresh
    }

    func readNow() async -> DesktopSnapshot? {
        (await readOutcome())?.snapshot
    }

    /// A preview consumer may own a live stream while checking membership. Its
    /// read cannot drain that same stream, join a management producer, or publish
    /// management evidence while capture-created helper surfaces still exist.
    func readForPreview() async -> DesktopSnapshot? {
        // A management request has reserved its revision before its task
        // enters the reader queue. A frame must not overtake that reservation.
        // Do not await a producer which may itself be draining this stream.
        let expected = epoch
        guard pending == nil, !Task.isCancelled, events != nil, observationRequested, sessionAvailable(),
              metadataReservation == nil, !navigation.isDispatching else { return nil }
        nativeRequestRevision &+= 1
        let request = DesktopReadRequest(session: session, revision: nativeRequestRevision, parentPID: getpid(),
            fixtureWindows: nil, anchors: [], experimentalSpaces: false)
        let began = ProcessInfo.processInfo.systemUptime
        let date = Date()
        let result = try? await read(request)
        guard !Task.isCancelled, expected == epoch, events != nil, observationRequested, sessionAvailable(),
              metadataReservation == nil, !navigation.isDispatching,
              let result, result.sessionID == request.session, result.revision == request.revision,
              result.isStructurallyValid, result.sampledFrom >= date,
              (result.native?.beganUptime ?? 0) >= began,
              result.native?.catalogComplete == true, result.native?.windowLimitReached == false,
              result.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) else { return nil }
        return result
    }

    private func readOutcome(staging: InitialDirectoryStaging? = nil, within metadata: StageMetadataReadScope? = nil,
                             observer: UUID? = nil, idleAttempt: IdleObserverReadAttempt? = nil,
                             publication: ObserverReadReceipt? = nil) async -> ReadOutcome? {
        directoryBoundary = nil
        let readCallStarted = ProcessInfo.processInfo.systemUptime
        let enteringEpoch = epoch, enteringRevision = revision
        publication?.identity = .init(epoch: enteringEpoch, revision: enteringRevision, producer: nil)
        // Never put a gated request in pending: its own foreground owner must
        // not later join a producer that is waiting for that owner to release.
        while metadata == nil && metadataReservation != nil && (observer == nil || observer != admittedObserver) {
            guard !Task.isCancelled, enteringEpoch == epoch else { return nil }
            await waitForMetadataChange("reader")
        }
        guard enteringEpoch == epoch, metadata.map(hasMetadataReadScope) != false else { return nil }
        let metadataAdmitted = ProcessInfo.processInfo.systemUptime
        // Time the original short-circuit check without introducing a second
        // permission/session query or changing when a pending read is joined.
        let available = events != nil && sessionAvailable()
        let availabilityChecked = ProcessInfo.processInfo.systemUptime
        guard available else {
            if !acceptsObserverResult(publication, nil) {
                if !sessionAvailable() { revokeManagementObservation() }
                return nil
            }
            revokeManagementObservation()
            if epoch == enteringEpoch, revision == enteringRevision {
                // This existing failure has no native producer or new revision.
                // Fence a same-revision old publisher without publishing UI here.
                latestReadIdentity = .init(epoch: enteringEpoch, revision: enteringRevision, producer: nil)
                if observer == nil, navigation.activeR4DisplayStamp != nil, observerNavigationWait == nil { changed() }
            }
            departingPictures = nil
            boundSidebarPair?.revoke(.feedInvalidated)
            lifetimes.removeAll()
            stageGallery?.finishReadGap()
            sidebarWindows = .init()
            return nil
        }
        let expected = epoch
        func bindInitialStage(to id: UUID, revision: UInt64) {
            guard let staging, var stage = initialStage, stage.token.id == staging.id, stage.epoch == expected,
                  stage.request == nil, stageableRead == id, revision > stage.boundaryRevision else { return }
            stage.request = (id, revision)
            initialStage = stage
        }
        if let pending {
            publication?.identity = .init(epoch: expected, revision: pending.revision, producer: pending.id)
            bindInitialStage(to: pending.id, revision: pending.revision)
            didJoinPendingRead?(pending.revision)
            let result = await pending.task.value
            return expected == epoch && metadata.map(hasMetadataReadScope) != false &&
                result?.environmentOnly != true && acceptsObserverResult(pending.publication, result?.snapshot) ? result : nil
        }
        nativeRequestRevision &+= 1
        discardForegroundDisplay()
        revision = nativeRequestRevision
        let token = UUID()
        // Capture on the actual creator turn. A joining R4 caller cannot turn an
        // older producer into a foreground display publication after the fact.
        let displayStamp = observer == nil ? navigation.activeR4DisplayStamp : nil
        let identity = ReadIdentity(epoch: expected, revision: revision, producer: token)
        latestReadIdentity = identity
        latestSelectionRead = displayStamp.map { (identity, $0) }
        publication?.identity = identity
        // Only this creator branch can bind an attempt. Shared waiters cannot
        // retroactively stage another producer or reuse its completed result.
        if let idleAttempt, observer == admittedObserver, observer == idleAttempt.observer,
           expected == idleAttempt.epoch {
            if !idleAttempt.continuing, idleAttempt.first == nil { idleAttempt.first = (token, revision) }
            else if idleAttempt.continuing, idleAttempt.second == nil { idleAttempt.second = (token, revision) }
        }
        managementPendingReadID = token
        stageableRead = token
        // Only the action's actual fresh-read call can bind its shared request.
        // A background read completed while it waits for a prior read cannot.
        bindInitialStage(to: token, revision: revision)
        let auditStarted = ProcessInfo.processInfo.systemUptime
        let audit = windowAudit?.sample(feed: session, epoch: epoch, revision: revision)
        let auditCreated = ProcessInfo.processInfo.systemUptime
        let request = DesktopReadRequest(session: session, revision: revision, parentPID: getpid(),
            fixtureWindows: nil, anchors: [], experimentalSpaces: false, sidebarAuditWindows: audit?.targets)
        let taskCreated = ProcessInfo.processInfo.systemUptime
        let completion = CreatorReadCompletion()
        let task = Task { [read, weak self] () -> ReadOutcome? in
            let taskStarted = ProcessInfo.processInfo.systemUptime
            IndependentStageTrace.record("desktop-read-task-started", ["readSession": request.session.uuidString,
                "requestRevision": request.revision, "taskCreatedUptime": taskCreated,
                "taskStartedUptime": taskStarted, "taskPriority": Task.currentPriority.rawValue])
            var step = "entry", completed = false, receivedReply = false
            var readerMS: Double = 0, historyMS: Double = 0, projectionMS: Double = 0, directoryMS: Double = 0
            var nativeTiming = [String: Double]()
            var incompleteCatalogFacts: [String: Any]?
            var managementResult: DesktopSnapshot?
            var managementStaged = false
            @MainActor func supersededIdleRead() -> Bool {
                idleAttempt?.continuing == true && idleAttempt?.second?.id == token &&
                    idleAttempt?.context.sameOwner() == true && idleAttempt?.context.superseded() == true
            }
            @MainActor func environmentOnly(_ snapshot: DesktopSnapshot) -> ReadOutcome? {
                guard snapshot.native?.catalogComplete == true, supersededIdleRead(),
                      let self, !Task.isCancelled, self.epoch == expected, self.revision == request.revision,
                      self.managementPendingReadID == token, self.sessionAvailable(),
                      self.acceptsObserverResult(publication, snapshot),
                      snapshot.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) else { return nil }
                managementStaged = true
                step = "idle-observer-environment-only"; completed = true
                return .init(snapshot: snapshot, producerID: token, stagedFor: nil, environmentOnly: true)
            }
            defer {
                // Only the current producer can update management evidence.
                // Waiters and delayed UI publishers cannot replay an older result.
                if let self, self.epoch == expected, self.revision == request.revision,
                   self.pending?.id == token, self.managementPendingReadID == token {
                    self.managementPendingReadID = nil
                    let observerCurrent = self.acceptsObserverResult(publication, managementResult)
                    if Task.isCancelled || !self.observationRequested || self.events == nil ||
                        metadata.map(self.hasMetadataReadScope) == false {
                        self.managementSnapshot = nil
                    } else if !observerCurrent {
                        // The earlier snapshot already has an older revision,
                        // so it cannot authorize this read or a window write.
                        // Real session/ownership loss also revokes that evidence;
                        // only a superseded input leaves its presentation intact.
                        if publication?.navigationEpoch != self.navigation.ownershipEpoch || !self.sessionAvailable() {
                            self.managementSnapshot = nil
                        }
                    } else if !managementStaged {
                        self.managementSnapshot = managementResult
                        completion.mayPublish = true
                        // Only good presentation is coalesced. A real missing,
                        // incomplete or denied result remains visible at its
                        // original producer boundary, alongside management's
                        // existing lifetime and environment invalidation.
                        if !self.isGoodForegroundDisplay(managementResult), let displayStamp,
                           self.navigation.isActiveR4DisplayStamp(displayStamp) {
                            self.discardForegroundDisplay()
                            completion.publishedFailure = self.publishForegroundDisplay(managementResult,
                                from: identity, stamp: displayStamp, coalesced: false)
                        }
                    }
                }
                // Notification does not require the old job's display right. A
                // revoked metadata owner may already have cleared management's
                // pending ID; its still-current drained read must also wake the
                // ordinary observer after the action. The admission gate remains.
                if let self, displayStamp != nil, self.epoch == expected, self.revision == request.revision,
                   self.pending?.id == token, self.latestReadIdentity == identity,
                   self.observationRequested, self.events != nil, self.observerNavigationWait == nil {
                    completion.mayNotifyObserver = true
                }
                if self?.stageableRead == token { self?.stageableRead = nil }
                let totalMS = (ProcessInfo.processInfo.systemUptime - taskStarted) * 1000
                var fields: [String: Any] = ["readSession": request.session.uuidString, "requestRevision": request.revision,
                    "step": step, "completed": completed, "receivedReply": receivedReply,
                    "taskPriority": Task.currentPriority.rawValue,
                    "taskCreatedUptime": taskCreated, "taskStartedUptime": taskStarted,
                    "taskQueueMS": (taskStarted - taskCreated) * 1000, "durationMS": totalMS,
                    "readerAwaitMS": readerMS, "sidebarHistoryMS": historyMS,
                    "groupProjectionMS": projectionMS, "observeDirectoryMS": directoryMS,
                    "remainingProcessingMS": max(0, totalMS - readerMS - historyMS - projectionMS - directoryMS)]
                for (key, value) in nativeTiming { fields[key] = value }
                if let incompleteCatalogFacts { fields["incompleteCatalog"] = incompleteCatalogFacts }
                IndependentStageTrace.record("desktop-read-task-exit", fields)
                completion.producerFinishedUptime = ProcessInfo.processInfo.systemUptime
            }
            guard let self, !Task.isCancelled, self.epoch == expected, self.observationRequested, self.sessionAvailable() else { return nil }
            step = "reader-await"
            let readerStarted = ProcessInfo.processInfo.systemUptime
            let readback = try? await read(request)
            let readerReturned = ProcessInfo.processInfo.systemUptime
            readerMS = (readerReturned - readerStarted) * 1000
            receivedReply = readback != nil
            if let native = readback?.native, native.catalogComplete != true {
                let issues = native.catalogIssues ?? []
                var facts: [String: Any] = ["catalogComplete": native.catalogComplete.map { $0 as Any } ?? NSNull(),
                    "catalogIssueCount": issues.count, "catalogIssues": issues.prefix(12).map { String($0.prefix(200)) },
                    "catalogIssuesTruncated": issues.count > 12 || issues.contains { $0.count > 200 }]
                if let census = native.catalogCensus,
                   let data = try? JSONEncoder().encode(census),
                   let counts = try? JSONSerialization.jsonObject(with: data) {
                    facts["catalogCensus"] = counts
                }
                if let samples = native.catalogIssueWindows,
                   let data = try? JSONEncoder().encode(Array(samples.prefix(CatalogIssueWindowFacts.limit))),
                   let rows = try? JSONSerialization.jsonObject(with: data) {
                    facts["catalogIssueWindows"] = rows
                }
                incompleteCatalogFacts = facts
            }
            // These are the helper's existing timestamps, observed before any
            // result validation. Diagnostics perform no additional native read.
            if let native = readback?.native, native.beganUptime.isFinite, native.endedUptime.isFinite {
                nativeTiming = ["readerAwaitStartedUptime": readerStarted, "readerReturnedUptime": readerReturned,
                    "nativeBeganUptime": native.beganUptime, "nativeEndedUptime": native.endedUptime,
                    "nativeDurationMS": (native.endedUptime - native.beganUptime) * 1000,
                    "nativeBeginAfterRequestMS": (native.beganUptime - readerStarted) * 1000,
                    "nativeAgeOnReturnMS": (readerReturned - native.beganUptime) * 1000,
                    "nativeEndToReturnMS": (readerReturned - native.endedUptime) * 1000]
            }
            step = "reader-epoch-check"
            guard !Task.isCancelled, expected == self.epoch else { audit?.event("reader-cancelled"); return nil }
            guard self.acceptsObserverResult(publication, readback) else {
                step = "observer-read-superseded"; return nil
            }
            step = "reader-validation"
            let matchesRequest = readback.map {
                $0.sessionID == request.session && $0.revision == request.revision && $0.isStructurallyValid &&
                    $0.native?.boundWindows == nil && $0.native?.boundWindowReadComplete == nil
            } == true
            guard var result = readback, self.sessionAvailable(), matchesRequest,
                  result.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) else {
                audit?.event("reader-rejected", ["reply": readback != nil, "sessionAvailable": self.sessionAvailable(),
                    "structurallyValid": readback?.isStructurallyValid == true])
                if self.sessionAvailable() { self.holdDisplayedRoster() }
                else { self.departingPictures = nil }
                // A missing reply or a slow otherwise valid read did not observe
                // these windows disappearing. Keep identity bookkeeping only:
                // this read still returns nil, revokes management evidence and
                // cannot admit a live frame. The next valid roster removes absent
                // keys; session loss, malformed replies and invalidate retire them.
                let readGap = readback == nil || (matchesRequest &&
                    readback?.native?.windowLimitReached == false &&
                    readback?.native?.spaces == .observed && readback?.native?.accessibility != .denied)
                if self.sessionAvailable(), readGap {
                    self.boundSidebarPair?.readerUnavailable()
                    self.stageGallery?.beginReadGap()
                } else {
                    self.boundSidebarPair?.revoke(.feedInvalidated)
                    self.lifetimes.removeAll()
                    self.stageGallery?.finishReadGap()
                }
                if !self.sessionAvailable() {
                    self.boundSidebarPair?.revoke(.feedInvalidated)
                    self.sidebarWindows = .init()
                }
                return nil
            }
            if let native = environmentOnly(result) { return native }
            // Only an already validated, genuinely later sample may be staged.
            // Return the unmodified failure to the original helper before any
            // lifetime, group, history or environment publication can consume it.
            let stageIsOpen = self.stageableRead == token
            if stageIsOpen { self.stageableRead = nil }
            if stageIsOpen, let stage = self.initialStage, stage.epoch == expected,
               stage.request?.id == token, stage.request?.revision == request.revision,
               result.revision > stage.boundaryRevision, result.native?.catalogComplete == false,
               result.sampledFrom > stage.date, let native = result.native, native.beganUptime > stage.uptime,
               !stage.token.cancellation.isCancelled, stage.token.eligible(result), !stage.token.cancellation.isCancelled {
                stage.token.stagedRevision = result.revision
                managementStaged = true
                switch stage.token.purpose {
                case .initial: step = "initial-directory-staged"
                case .heldPreparation: step = "held-opening-directory-staged"
                case .coordinatedOpening: step = "coordinated-opening-directory-staged"
                case .coldOpening: step = "cold-opening-directory-staged"
                }
                completed = true
                IndependentStageTrace.record(step, ["revision": result.revision,
                    "boundaryRevision": stage.boundaryRevision, "token": stage.token.id.uuidString])
                return .init(snapshot: result, producerID: token, stagedFor: stage.token.id)
            }
            if stageIsOpen, self.initialStage == nil, idleAttempt?.continuing != true,
               result.native?.catalogComplete == false,
               let observer, self.admittedObserver == observer, let publication,
               publication.minimizationAttempt == nil, let idle = self.navigation.idleGeneration,
               let context = self.makeMinimizationObserverReadContext.map({ $0(result) }) ??
                    self.stageEngine.minimizationObserverReadContext(for: result, navigation: self.navigation),
               context.current(), context.eligible(result) {
                // The original AX notice may arrive during this already-admitted
                // native read. Keep its metadata reservation waiting for this
                // observer's one fresh complete replacement, before any lifetime
                // or management consumer sees the unrelated incomplete roster.
                let attempt = IdleObserverReadAttempt(observer: observer, epoch: expected,
                    navigationEpoch: self.navigation.ownershipEpoch, idleGeneration: idle, context: context)
                attempt.first = (token, request.revision)
                publication.minimizationAttempt = attempt
                managementStaged = true
                step = "minimization-observer-directory-staged"; completed = true
                return .init(snapshot: result, producerID: token, stagedFor: attempt.id)
            }
            if stageIsOpen, self.initialStage == nil, let idleAttempt, !idleAttempt.continuing,
               idleAttempt.first?.id == token, idleAttempt.first?.revision == request.revision,
               result.native?.catalogComplete == false, result.sampledFrom > idleAttempt.date,
               result.native.map({ $0.beganUptime > idleAttempt.uptime }) == true,
               self.idleObserverIsCurrent(idleAttempt), idleAttempt.context.eligible(result),
               self.idleObserverIsCurrent(idleAttempt) {
                managementStaged = true
                step = "idle-observer-directory-staged"; completed = true
                IndependentStageTrace.record(step, ["revision": result.revision, "producer": token.uuidString,
                    "observer": idleAttempt.observer.uuidString])
                return .init(snapshot: result, producerID: token, stagedFor: idleAttempt.id)
            }
            let idleVerification = (metadata == nil || metadata?.purpose == .witness) &&
                self.stageEngine.isVerifyingIdleGroup
            if observer != nil || idleVerification, self.navigation.idleGeneration != nil,
               self.stageEngine.retainsIdleOwnerDuringIncompleteCatalog(result) {
                // Keep the already bound appearances and group projection. A
                // global roster miss cannot retire an original held window or
                // enroll an unconfirmed newcomer. Management still receives
                // this exact incomplete result; no old proof is substituted.
                // The same applies inside the original healthy idle witness
                // and its one directory retry, before either can retire rows.
                managementResult = result
                step = "idle-owned-catalog-incomplete"; completed = true
                return .init(snapshot: result, producerID: token, stagedFor: nil)
            }
            self.boundSidebarPair?.observe(result)
            audit?.snapshot(result, stage: "reader")
            self.pendingAudit = audit
            if result.native?.windowLimitReached == true {
                // This inventory cannot replace the visible roster or establish a window lifetime.
                // Rotate the presentation generation so replay requires the retained original AX object.
                self.holdDisplayedRoster()
                if self.departingPictures?.retainAcrossCappedInventory(result) != true { self.departingPictures = nil }
                self.lifetimes.removeAll()
                self.stageGallery?.finishReadGap()
                managementResult = result
                step = "capped-inventory"; completed = true
                return .init(snapshot: result, producerID: token, stagedFor: nil)
            }
            let ordinaryObservation = NativeSidebarNavigation.shared.canSwitch || self.readSidebarWindows != nil
            var diagnosticTargets: Set<NativeSidebarWindowLocation>?
            #if NEARPANE_P0_DIAGNOSTIC
            if self.panelRequested, !ordinaryObservation {
                diagnosticTargets = self.diagnosticLease?.observationTargets(host:getpid())
            }
            #endif
            if self.panelRequested && (ordinaryObservation || diagnosticTargets?.isEmpty == false) {
                var history = self.sidebarWindows
                let sampleWindows = self.readSidebarWindows ?? { await NativeSpaceActionClient.shared.observe($0, audit: audit) }
                step = "sidebar-history"
                let historyStarted = ProcessInfo.processInfo.systemUptime
                await history.update(&result, audit: audit, eligible: diagnosticTargets, read: sampleWindows)
                historyMS = (ProcessInfo.processInfo.systemUptime - historyStarted) * 1000
                step = "sidebar-history-validation"
                guard !Task.isCancelled, expected == self.epoch, self.sessionAvailable(), self.panelRequested,
                      self.acceptsObserverResult(publication, result),
                      result.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) else { return nil }
                if let native = environmentOnly(result) { return native }
                self.sidebarWindows = history
            } else { audit?.event("panel-observation-disabled") }
            step = "lifetimes"
            var next = [DesktopWindowKey: UUID]()
            for window in result.windows {
                guard let meta = window.metadata, let birth = meta.launchMicroseconds, birth > 0 else { continue }
                let key = DesktopWindowKey(pid: meta.pid, birth: birth, number: meta.number)
                next[key] = self.lifetimes[key] ?? UUID()
            }
            self.firstObserved = self.firstObserved.filter { next[$0.key] != nil }
            // IDs order the initial batch only. A later window cannot overtake an older one.
            for key in next.keys.sorted(by: { $0.number < $1.number }) where self.firstObserved[key] == nil {
                self.nextOrdinal += 1
                self.firstObserved[key] = self.nextOrdinal
            }
            self.lifetimes = next
            // Returning from a native overview may briefly leave every panel hidden.
            // The existing metadata lease must still reconnect retained AX lifetimes
            // before the independent engine can resume the actually focused group.
            if self.panelRequested || (self.stageOwnershipObserved && NativeSidebarNavigation.shared.dispatchAvailable),
               self.groups.loadIssue == nil {
                @MainActor func currentDirectory() -> Bool {
                    !Task.isCancelled && expected == self.epoch && self.sessionAvailable() &&
                        self.acceptsObserverResult(publication, result) && !supersededIdleRead() &&
                        (self.panelRequested || (self.stageOwnershipObserved && NativeSidebarNavigation.shared.dispatchAvailable))
                        && result.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime)
                }
                step = "group-projection"
                let projectionStarted = ProcessInfo.processInfo.systemUptime
                await self.stageEngine.updateGroupProjection(result, current: currentDirectory)
                projectionMS = (ProcessInfo.processInfo.systemUptime - projectionStarted) * 1000
                step = "group-projection-validation"
                if let native = environmentOnly(result) { return native }
                guard currentDirectory() else { return nil }
                let stage = self.stageEngine.snapshotForGroups(result)
                let candidates = stage.displays.flatMap { self.stageWindows(in: stage, on: $0) }
                step = "directory-observation"
                let directoryStarted = ProcessInfo.processInfo.systemUptime
                do {
                    try self.stageEngine.observeDirectory(candidates, in: self.groups, completeCatalog: result.native?.catalogComplete == true)
                    self.groupIssue = nil
                } catch { self.groupIssue = error.localizedDescription }
                directoryMS = (ProcessInfo.processInfo.systemUptime - directoryStarted) * 1000
            }
            step = "focus-audit-scheduling"
            if let audit, audit.focusRequest != nil {
                let snapshot = result
                Task { @MainActor [weak self] in
                    await audit.inspectEnrolledFocus(snapshot) {
                        self?.epoch == expected && self?.panelRequested == true && self?.sessionAvailable() == true
                    }
                }
            }
            managementResult = result
            step = "complete"; completed = true
            return .init(snapshot: result, producerID: token, stagedFor: nil)
        }
        pending = .init(id: token, revision: request.revision, metadata: metadata, publication: publication, task: task)
        IndependentStageTrace.record("desktop-read-task-created", ["readSession": request.session.uuidString,
            "requestRevision": request.revision, "taskCreatedUptime": taskCreated,
            "readCallStartedUptime": readCallStarted, "metadataAdmittedUptime": metadataAdmitted,
            "sessionAvailabilityMS": (availabilityChecked - metadataAdmitted) * 1000,
            "auditCreationMS": (auditCreated - auditStarted) * 1000,
            "requestConstructionMS": (taskCreated - auditCreated) * 1000,
            "preTaskCreationMS": (taskCreated - readCallStarted) * 1000,
            "creatorPriority": Task.currentPriority.rawValue,
            "creatorKind": metadata != nil ? "metadata-owner" : (observer != nil ? "observer" : "direct"),
            "dispatching": navigation.isDispatching])
        let result = await task.value
        let creatorResumed = ProcessInfo.processInfo.systemUptime
        if displayStamp != nil, let beforeForegroundReadPublication {
            await beforeForegroundReadPublication(request.revision)
        }
        if pending?.id == token { pending = nil; metadataChanged() }
        // Keep only this creator's latest good display receipt until its actual
        // R4 job succeeds. Management is already committed; a joining caller
        // never reaches this path or acquires the creator's display right.
        let publicationStarted = ProcessInfo.processInfo.systemUptime
        let sameProducer = expected == epoch && revision == request.revision && latestReadIdentity == identity
        let metadataCurrent = metadata.map(hasMetadataReadScope) != false
        var published = completion.publishedFailure, deferred = false
        if completion.mayPublish, !completion.publishedFailure, sameProducer, metadataCurrent, !Task.isCancelled,
           observationRequested, events != nil, let displayStamp, navigation.isActiveR4DisplayStamp(displayStamp),
           result?.snapshot.nativeIsFresh(now: .now, uptime: publicationStarted) != false {
            if let sample = result?.snapshot, isGoodForegroundDisplay(sample) {
                deferred = deferForegroundDisplay(sample, from: identity, stamp: displayStamp, metadata: metadata)
            } else {
                discardForegroundDisplay()
                published = publishForegroundDisplay(result?.snapshot, from: identity, stamp: displayStamp, coalesced: false)
            }
        }
        // A revoked/ended creator can still wake the ordinary observer. It may
        // not replay its sample, nor notify on behalf of a newer producer.
        if completion.mayNotifyObserver, sameProducer, observationRequested, events != nil,
           observerNavigationWait == nil { changed() }
        if displayStamp != nil {
            let publicationFinished = ProcessInfo.processInfo.systemUptime
            IndependentStageTrace.record("desktop-read-creator-return", ["requestRevision": request.revision,
                "producer": token.uuidString, "producerFinishedUptime": completion.producerFinishedUptime,
                "creatorResumedUptime": creatorResumed, "publicationStartedUptime": publicationStarted,
                "publicationFinishedUptime": publicationFinished,
                "producerToCreatorMS": (creatorResumed - completion.producerFinishedUptime) * 1000,
                "publicationMS": (publicationFinished - publicationStarted) * 1000,
                "sameProducer": sameProducer, "metadataCurrent": metadataCurrent, "published": published, "deferred": deferred])
        }
        return expected == epoch && metadata.map(hasMetadataReadScope) != false &&
            acceptsObserverResult(publication, result?.snapshot) ? result : nil
    }

    /// A read-only wake-up hint, independent of AppKit and safe on a background executor.
    /// A failed hint leaves the periodic full reader active; it never means an empty desktop.
    private nonisolated static func windowNumbersFingerprint() -> Int? {
        var value: UInt64 = 0
        guard NPReadWindowNumbersFingerprint(&value) == 1 else { return nil }
        return Int(truncatingIfNeeded: value)
    }
}
