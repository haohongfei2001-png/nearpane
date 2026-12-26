import AppKit
import CReadOnlySpaces
import Darwin
import NearpaneCore
import WindowGeometryCore

extension Reader {
    /// Only the independent onscreen enumeration witnesses depth. Other inventory
    /// members retain their relative order in a disjoint ordinal range; this does
    /// not establish hidden stacking or change visibility and membership evidence.
    /// Reuses the current main implementation instead of assigning optionAll
    /// inventory positions to the physical compositor stack.
    nonisolated static func overviewRanks(windows: [CGWindowMetadata], onscreen: [UInt32]?) -> [UInt32: Int] {
        let order = onscreen.flatMap { values -> [UInt32]? in
            guard values.count <= 16_384, !values.contains(0), Set(values).count == values.count else { return nil }
            return values
        }
        let visible = order.map { Dictionary(uniqueKeysWithValues: $0.enumerated().map { ($0.element, $0.offset) }) } ?? [:]
        let inventoryBase = order?.count ?? 0
        var ranks = [UInt32: Int]()
        for (index, window) in windows.enumerated() {
            if let rank = visible[window.windowID] { ranks[window.windowID] = rank }
            else if window.isOnscreen != true { ranks[window.windowID] = inventoryBase + index }
        }
        return ranks
    }

    /// An otherwise eligible same-owner surface is excluded only by the full
    /// reader's two-boundary proof of an allocated but unmapped, unplaced surface. Real
    /// work windows, attachments and other hidden-Space windows remain extras.
    static func confirmsBoundWindowRead(_ originals: [NativeSpaceWindow], first: List, second: List,
        firstBoundary: SpaceBoundary?, lastBoundary: SpaceBoundary?,
        firstActive: Set<UInt32>?, lastActive: Set<UInt32>?) -> Bool {
        guard DesktopReadRequest.validBoundWindows(originals),
              first.boundScopeComplete, second.boundScopeComplete else { return false }
        func identities(_ list: List) -> [UInt32: NativeSpaceWindow]? {
            var result = [UInt32: NativeSpaceWindow]()
            for window in list.windows {
                guard let birth = window.process.launchEpochMicroseconds, birth > 0,
                      window.process.pid > 1, window.windowID > 0,
                      result[window.windowID] == nil else { return nil }
                result[window.windowID] = .init(pid: window.process.pid, birth: birth, number: window.windowID)
            }
            return result
        }
        guard let before = identities(first), let after = identities(second), before == after else { return false }
        let required = Set(originals)
        let closing = Dictionary(uniqueKeysWithValues: second.windows.map { ($0.windowID, $0) })
        var excluded = Set<NativeSpaceWindow>()
        for window in first.windows {
            guard let identity = before[window.windowID], let last = closing[window.windowID] else { return false }
            if required.contains(identity) { continue }
            guard firstBoundary?.excludesUnplacedSurface(window.windowID, through: lastBoundary,
                firstReportedOnscreen: window.isOnscreen, lastReportedOnscreen: last.isOnscreen,
                firstOnscreen: first.observedOnscreen, lastOnscreen: second.observedOnscreen,
                firstActive: firstActive, lastActive: lastActive,
                firstOrdered: first.observedAcrossSpaces, lastOrdered: second.observedAcrossSpaces) == true else { return false }
            excluded.insert(identity)
        }
        return Set(before.values).subtracting(excluded) == required && Set(after.values).subtracting(excluded) == required
    }

    private static func logicalFrame(_ number: UInt32) -> Rect? {
        var result = CGRect.zero
        guard NPReadCatalogLogicalBounds(number, &result) == 1 else { return nil }
        let frame = Rect(result.minX, result.minY, result.width, result.height)
        return frame.isValid ? frame : nil
    }

    nonisolated static func catalogGeometry(firstLogical: Rect?, lastLogical: Rect?, firstCG: Rect, lastCG: Rect,
                                            stageDefinitelyOff: Bool) -> (logical: Rect?, usualPresentation: Bool) {
        let logical = firstLogical == lastLogical ? lastLogical : nil
        let confirmed = logical.map { $0 == lastCG } ??
            (firstLogical == nil && lastLogical == nil && stageDefinitelyOff)
        return (logical, firstCG == lastCG && confirmed)
    }

    /// A window crosses screens during a drag. Publish its screen only when the
    /// two samples agree. Space membership can disambiguate an equal split or
    /// locate an offscreen member without inventing a visible frame for it.
    nonisolated static func overviewDisplay(before: [DisplaySlice], after: [DisplaySlice], memberDisplays: [String]) -> String? {
        func display(_ slices: [DisplaySlice]) -> String? {
            guard let largest = slices.map(\.fractionOfWindow).max() else {
                return memberDisplays.count == 1 ? memberDisplays.first : nil
            }
            if memberDisplays.count == 1, let owner = memberDisplays.first {
                return slices.contains(where: { $0.displayID == owner }) ? owner : nil
            }
            let ties = slices.filter { $0.fractionOfWindow == largest }.map(\.displayID)
            if ties.count == 1 { return ties[0] }
            let matching = ties.filter(memberDisplays.contains)
            return matching.count == 1 ? matching[0] : nil
        }
        guard let first = display(before), first == display(after) else { return nil }
        return first
    }

    nonisolated static func presentedInOverview(publiclyVisible: Bool, orderedAcrossSpaces: Bool, currentMember: Bool,
                                                onDisplay: Bool, ownerUnhidden: Bool, readsAX: Bool,
                                                role: OverviewWindowRole?, drawnInStage: Bool = false) -> Bool {
        guard ownerUnhidden, onDisplay else { return false }
        guard let role else {
            // Public ordering across *all* Spaces also includes surfaces whose role
            // and minimized state we cannot attest. Keep only the doubly observed
            // current AppKit and onscreen CG surface as a read-only candidate.
            return !readsAX && publiclyVisible
        }
        guard role.ordinary == true, role.minimized == false, role.fullscreen != true else { return false }
        return publiclyVisible || (currentMember && (orderedAcrossSpaces || drawnInStage))
    }

    nonisolated static func roleTargets(_ list: List, active: Set<UInt32>, currentIDs: Set<String>?,
                                        memberships: [UInt32: WindowMembership], background: Bool = false) -> [OverviewWindowRole.Target] {
        var order: [Int32] = [], numbers: [Int32: Set<UInt32>] = [:]
        for w in list.windows {
            guard (background || list.unhiddenOwners.contains(w.process.pid)), w.process.hasLifecycleEvidence else { continue }
            if let currentIDs {
                guard case let .known(ids) = memberships[w.windowID], !currentIDs.isDisjoint(with: ids),
                      background || w.isOnscreen == true || active.contains(w.windowID) || list.orderedAcrossSpaces.contains(w.windowID) else { continue }
            } else {
                guard w.isOnscreen == true, active.contains(w.windowID) else { continue }
            }
            if numbers[w.process.pid] == nil { order.append(w.process.pid) }
            numbers[w.process.pid, default: []].insert(w.windowID)
        }
        return order.compactMap { pid in numbers[pid].map { .init(pid: pid, numbers: $0) } }
    }

    nonisolated static func overviewClosingRoleTargets(_ first: List, _ second: List) -> [OverviewWindowRole.Target] {
        let original = Set(first.windows.map(\.windowID))
        let added = second.windows.filter { !original.contains($0.windowID) && $0.process.hasLifecycleEvidence }
        return Dictionary(grouping: added, by: { $0.process.pid }).sorted { $0.key < $1.key }.compactMap { pid, rows in
            guard let birth = rows.first?.process.launchEpochMicroseconds,
                  rows.allSatisfy({ $0.process.launchEpochMicroseconds == birth }) else { return nil }
            return .init(pid: pid, numbers: Set(rows.map(\.windowID)), birth: birth)
        }
    }

    /// A regular application also owns transient panels and backing surfaces.
    /// Only this read's complete AX number inventory can distinguish those
    /// changes from a new work window; size, title and owner alone cannot.
    nonisolated static func overviewNonordinaryAdditions(_ first: List, _ second: List,
        activeAfter: Set<UInt32>?, closingRoles: [Int32: OverviewWindowRole.Owner]) -> Set<UInt32> {
        let opening = Dictionary(grouping: first.windows, by: { $0.process.pid })
        let closing = Dictionary(grouping: second.windows, by: { $0.process.pid })
        let before = Set(first.windows.map(\.windowID))
        return Set(second.windows.compactMap { row in
            guard !before.contains(row.windowID), let owner = closingRoles[row.process.pid] else { return nil }
            guard row.process.hasLifecycleEvidence, owner.everyNumberKnown,
                  owner.birth == row.process.launchEpochMicroseconds,
                  (opening[row.process.pid] ?? []).allSatisfy({ $0.process == row.process }),
                  (closing[row.process.pid] ?? []).allSatisfy({ $0.process == row.process }) else { return nil }
            let current = second.unhiddenOwners.contains(row.process.pid) && row.isOnscreen == true &&
                second.observedOnscreen?.contains(row.windowID) == true && activeAfter?.contains(row.windowID) == true
            return OverviewWindowRole.classification(of: row.windowID, owner: owner, current: current) == false ? row.windowID : nil
        })
    }

    nonisolated static func overviewRosterIssue(_ first: List, _ second: List, excluding: Set<UInt32> = []) -> String? {
        let before = Set(first.windows.map(\.windowID)), after = Set(second.windows.map(\.windowID))
        if !after.subtracting(before).subtracting(excluding).isEmpty { return "windowRosterChanged" }
        let removed = before.subtracting(after)
        // Publish only the remaining double-checked rows. A document or panel
        // which truly left the complete closing census gets no new authority.
        // A row lost to owner lookup/filtering, or still reported by either
        // independent number source, is unresolved rather than a closed window.
        if !removed.isEmpty && (second.enumeratedWindowNumbers?.isDisjoint(with: removed) != true ||
            second.observedOnscreen?.isDisjoint(with: removed) != true ||
            second.observedAcrossSpaces?.isDisjoint(with: removed) != true) {
            return "windowRosterChanged"
        }
        return first.unresolvedOwnerCollapse || second.unresolvedOwnerCollapse ? "applicationOwnerCensusUnavailable" : nil
    }

    /// The existing per-window issue facts require a closing row. Preserve
    /// both sides of a failed roster comparison for opt-in diagnostics.
    private func traceRosterChange(first: List, second: List, opening: SpaceBoundary?, closing: SpaceBoundary?,
        activeBefore: Set<UInt32>?, activeAfter: Set<UInt32>?,
        roles: [Int32: OverviewWindowRole.Owner], closingRoles: [Int32: OverviewWindowRole.Owner]) {
        struct Row: Encodable {
            let number: UInt32, pid: Int32, birth: UInt64?
            let frame: SurfaceRect, reportedOnscreen: Bool?, membership: WindowMembership?
            let observedOnscreen: Bool?, active: Bool?, ownerUnhidden: Bool
            let otherRawCensusContains: Bool?, otherOnscreenContains: Bool?, otherOrderedContains: Bool?
            let axOwnerRead: Bool, axNumberListed: Bool?, axNumbersComplete: Bool?, ordinary: Bool?
            let axOwnerBirth: UInt64?
        }
        struct Difference: Encodable {
            let count: Int, rows: [Row]
        }
        struct Trace: Encodable {
            let event = "desktopOverviewRosterChange"
            let readSession: UUID, requestRevision: UInt64
            let onlyAtOpening: Difference, onlyAtClosing: Difference
        }
        func difference(_ from: List, _ to: List, at boundary: SpaceBoundary?, active: Set<UInt32>?,
                        owners: [Int32: OverviewWindowRole.Owner]) -> Difference {
            let other = Set(to.windows.map(\.windowID))
            let changed = from.windows.filter { !other.contains($0.windowID) }
            return Difference(count: changed.count, rows: changed.prefix(8).map { row in
                let owner = owners[row.process.pid]
                return Row(number: row.windowID, pid: row.process.pid, birth: row.process.launchEpochMicroseconds,
                    frame: SurfaceRect(row.frame), reportedOnscreen: row.isOnscreen, membership: boundary?.membership[row.windowID],
                    observedOnscreen: from.observedOnscreen.map { $0.contains(row.windowID) }, active: active.map { $0.contains(row.windowID) },
                    ownerUnhidden: from.unhiddenOwners.contains(row.process.pid),
                    otherRawCensusContains: to.enumeratedWindowNumbers.map { $0.contains(row.windowID) },
                    otherOnscreenContains: to.observedOnscreen.map { $0.contains(row.windowID) },
                    otherOrderedContains: to.observedAcrossSpaces.map { $0.contains(row.windowID) }, axOwnerRead: owner != nil,
                    axNumberListed: owner?.windowNumbers.contains(row.windowID), axNumbersComplete: owner?.everyNumberKnown,
                    ordinary: owner?.windows[row.windowID]?.ordinary, axOwnerBirth: owner?.birth)
            })
        }
        let trace = Trace(readSession: request.session, requestRevision: request.revision,
                          onlyAtOpening: difference(first, second, at: opening, active: activeBefore, owners: roles),
                          onlyAtClosing: difference(second, first, at: closing, active: activeAfter, owners: closingRoles))
        if var bytes = try? JSONEncoder().encode(trace) {
            bytes.append(0x0a)
            try? FileHandle.standardError.write(contentsOf: bytes)
        }
    }

    struct OverviewIssues {
        var count = 0, rosterChanges = 0, missingFirstRows = 0
        var otherFailure = false

        mutating func record(_ reason: String, missingFirstRow: Bool = false) {
            count += 1
            if reason == "windowRosterChanged" { rosterChanges += 1 }
            else if reason == "windowIdentityOrBounds" && missingFirstRow { missingFirstRows += 1 }
            else { otherFailure = true }
        }
    }

    struct OverviewAttempt {
        enum UnavailableOwners: String { case opening, closing }
        let snapshot: DesktopSnapshot
        let unavailableOwners: UnavailableOwners?
        let issueCount: Int
        let ownerLookupsComplete: Bool
    }

    /// Loss of every ordinary owner's lookup permits another *whole* read,
    /// never an identity, row or role borrowed from the successful half. Classify
    /// every internal failure before the bounded public diagnostics are truncated.
    nonisolated static func unavailableOverviewOwners(first: List, second: List, issues: OverviewIssues,
        snapshot: DesktopSnapshot, activeBefore: Set<UInt32>?, activeAfter: Set<UInt32>?,
        rolesComplete: Bool) -> OverviewAttempt.UnavailableOwners? {
        guard snapshot.isStructurallyValid, snapshot.topologyConsistent, snapshot.freshness == .fresh,
              snapshot.windows.isEmpty, let native = snapshot.native,
              native.population == .workWindows, native.accessibility == .available,
              native.spaces == .observed, native.stageManagerEnabled == false,
              native.catalogComplete == false, !native.windowLimitReached,
              !snapshot.scopes.isEmpty, snapshot.scopes.allSatisfy({ scope in
                  scope.records.first(where: \.isCurrent)?.ordinaryUUID != nil
              }), !first.limited, !second.limited, first.backgroundCollectionComplete, second.backgroundCollectionComplete,
              first.observedOnscreen != nil, first.observedOnscreen == second.observedOnscreen,
              first.observedAcrossSpaces != nil, first.observedAcrossSpaces == second.observedAcrossSpaces,
              activeBefore != nil, activeBefore == activeAfter, rolesComplete,
              issues.count <= 32, issues.rosterChanges == 1, !issues.otherFailure,
              let left = first.census, let right = second.census,
              left.publicRows == right.publicRows, left.expandedRows == right.expandedRows,
              left.eligibleSurfaceRows == right.eligibleSurfaceRows, left.parentExcludedRows == right.parentExcludedRows,
              left.ownersChecked == right.ownersChecked else { return nil }

        func allOrdinaryUnavailable(_ list: List, _ facts: CatalogCensusFacts.Sample) -> Bool {
            list.windows.isEmpty && facts.acceptedWindows == 0 && facts.ownersChecked > 0 &&
                facts.ownersUnavailable > 0 && facts.ownersAccepted == 0 &&
                facts.ownersUnavailable + facts.ownersNotRegular == facts.ownersChecked &&
                facts.ownersMissingBundle == 0 && facts.ownersExcludedBundle == 0 &&
                facts.ownerRejectedRows + facts.parentExcludedRows == facts.eligibleSurfaceRows
        }
        func ordinaryOwners(_ list: List, _ facts: CatalogCensusFacts.Sample) -> Bool {
            !list.windows.isEmpty && facts.acceptedWindows == list.windows.count && facts.ownersAccepted > 0 &&
                facts.ownersUnavailable == 0 && facts.ownersMissingBundle == 0 && facts.ownersExcludedBundle == 0 &&
                facts.ownersAccepted + facts.ownersNotRegular == facts.ownersChecked &&
                facts.acceptedWindows + facts.ownerRejectedRows + facts.parentExcludedRows == facts.eligibleSurfaceRows &&
                Set(list.windows.map { $0.process.pid }).count == facts.ownersAccepted &&
                Set(list.windows.map(\.windowID)).count == list.windows.count && list.windows.allSatisfy {
                    $0.process.hasLifecycleEvidence && $0.frame.isValid && min($0.frame.width, $0.frame.height) > 1
                }
        }
        // A non-regular application's successful lookup cannot restore a missing
        // ordinary window. These counts choose one independent whole read only;
        // they never identify an owner or make the incomplete attempt authoritative.
        if allOrdinaryUnavailable(first, left), ordinaryOwners(second, right),
           issues.missingFirstRows == second.windows.count, issues.count == second.windows.count + 1 { return .opening }
        if ordinaryOwners(first, left), allOrdinaryUnavailable(second, right),
           issues.missingFirstRows == 0, issues.count == 1 { return .closing }
        return nil
    }

    /// One IPC request and its original absolute budgets enclose both attempts.
    /// This is also the test seam: no retry loop, row merge or cached AX receiver.
    static func completeOverview(_ request: DesktopReadRequest,
        read: (Double?) throws -> OverviewAttempt,
        observeRetry: ((Int, OverviewAttempt?) -> Void)? = nil) throws -> DesktopSnapshot {
        let first = try read(nil)
        guard first.unavailableOwners != nil else { return first.snapshot }
        observeRetry?(1, first)
        guard getppid() == request.parentPID, first.snapshot.sessionID == request.session,
              first.snapshot.revision == request.revision, let initial = first.snapshot.native else {
            throw DesktopActionError.unsupported
        }
        let second: OverviewAttempt
        do { second = try read(initial.beganUptime) }
        catch { observeRetry?(2, nil); throw error }
        observeRetry?(2, second)
        let old = first.snapshot, new = second.snapshot
        guard getppid() == request.parentPID, new.isStructurallyValid,
              new.sessionID == request.session, new.revision == request.revision,
              new.freshness == .fresh, new.source == old.source, new.sourceBuild == old.sourceBuild,
              new.topologyConsistent, new.topologyFingerprint == old.topologyFingerprint,
              new.displays == old.displays, new.scopes == old.scopes, new.separateSpaces == old.separateSpaces,
              new.sampledFrom > old.sampledTo, let latest = new.native, latest.beganUptime > initial.endedUptime,
              latest.population == initial.population, latest.stageManagerEnabled == initial.stageManagerEnabled,
              latest.catalogComplete != true || (second.ownerLookupsComplete && latest.accessibility == .available &&
                  latest.spaces == .observed && latest.stageManagerEnabled == false && !latest.windowLimitReached &&
                  second.issueCount == 0 && (latest.catalogIssues?.isEmpty ?? true)) else {
            throw DesktopActionError.unsupported
        }
        // An incomplete second attempt remains the latest real bad observation.
        // Its own full catalogue/AX checks, and the Host's retained AX checks,
        // still decide authority. Neither half of the first attempt is published.
        return new
    }

    /// A read-only catalogue for this screen's window roster, independent of AX responsiveness.
    func windowOverview(diagnostic: ((String) -> Void)? = nil,
                        observeRetry: ((Int, OverviewAttempt?) -> Void)? = nil) throws -> DesktopSnapshot {
        try Self.completeOverview(request, read: { budgetStart in
            try windowOverviewAttempt(roleBudgetStart: budgetStart, diagnostic: diagnostic)
        }, observeRetry: observeRetry)
    }

    private func windowOverviewAttempt(roleBudgetStart: Double?, diagnostic: ((String) -> Void)?) throws -> OverviewAttempt {
        diagnostic?("session-and-request")
        guard WindowServerSession.available, request.fixtureWindows == nil, request.anchors.isEmpty else {
            throw DesktopActionError.unsupported
        }
        diagnostic?("opening-topology")
        let start = clock.systemUptime, from = Date(), topology = try Topology()
        let roleBudgetStart = roleBudgetStart ?? start
        diagnostic?("catalog-availability")
        let catalog = NPCopyValidatedCatalog()
        let canRead = catalog != nil && (topology.displays.count == 1 || topology.separateSpaces)
        diagnostic?("opening-stage-preference")
        let stageBefore = StageManagerPreference.read()
        diagnostic?("accessibility-permission")
        let trusted = AXIsProcessTrusted()
        diagnostic?("background-inventory")
        let backgroundInventory = canRead && trusted ? catalog.flatMap { SpaceInventory($0 as [AnyObject], displays:topology.displays) } : nil
        diagnostic?("first-window-list")
        let first = try windowList(overview: true, backgroundInventory: backgroundInventory,
                                   ownerDeadline: roleBudgetStart + 1, traceOwnerBoundary: diagnostic == nil ? nil : "opening",
                                   diagnostic: diagnostic)
        diagnostic?("first-active-and-logical")
        let activeBeforeRead = observedActiveNumbers()
        let activeBefore = activeBeforeRead ?? []
        let ids = first.windows.map(\.windowID)
        let firstLogical = Dictionary(uniqueKeysWithValues: ids.compactMap { id in Self.logicalFrame(id).map { (id, $0) } })
        diagnostic?("first-boundary")
        let firstBoundary = canRead ? SpaceBoundary.read(displays: topology.displays, windowIDs: ids) : nil
        diagnostic?("background-inventory-agreement")
        if let backgroundInventory, backgroundInventory != firstBoundary?.inventory { throw DesktopActionError.unsupported }
        let currentIDs = firstBoundary?.inventory.map { inventory in
            Set(inventory.scopes.flatMap(\.records).filter { $0.isCurrent && $0.nativeKind != nil }.map(\.id))
        }
        let firstFullMembers = firstBoundary?.inventory?.fullscreenMembers() ?? [:]
        let fullscreenNumbers = Set(firstFullMembers.values.flatMap { $0 })
        let targets = Self.roleTargets(first, active: activeBefore, currentIDs: currentIDs,
                                       memberships: firstBoundary?.membership ?? [:])
        let otherIDs = Set(firstBoundary?.inventory?.scopes.flatMap(\.records).map(\.id) ?? []).subtracting(currentIDs ?? [])
        let others = Self.roleTargets(first, active: activeBefore, currentIDs: otherIDs,
                                      memberships: firstBoundary?.membership ?? [:], background: true)
        let currentNumbers = Set(targets.flatMap(\.numbers))
        let sharedSpaces = topology.displays.count > 1 && !topology.separateSpaces
        let otherNumbers = Set(others.flatMap(\.numbers)).subtracting(currentNumbers)
        diagnostic?("current-window-roles")
        let roles = trusted ? OverviewWindowRole.read(targets: targets, revision: request.revision, deadline: roleBudgetStart + 0.8,
                                                     frameNumbers: sharedSpaces ? currentNumbers : fullscreenNumbers) : [:]
        // Preserve the entire current-desktop budget. Spend a separate bounded slice
        // on known background members for the other Space cards.
        diagnostic?("background-window-roles")
        let otherRoles = trusted ? OverviewWindowRole.read(targets: others, revision: request.revision,
                                                           deadline: min(roleBudgetStart + 1, clock.systemUptime + 0.2)) : [:]
        diagnostic?("last-logical")
        let lastLogical = Dictionary(uniqueKeysWithValues: ids.compactMap { id in Self.logicalFrame(id).map { (id, $0) } })
        diagnostic?("second-window-list")
        let second = try windowList(overview: true, backgroundInventory: backgroundInventory,
                                    ownerDeadline: roleBudgetStart + 1, traceOwnerBoundary: diagnostic == nil ? nil : "closing", openingList: first,
                                    diagnostic: diagnostic)
        // New closing surfaces were not covered by the original requested role
        // details. Read only that difference within the existing absolute budget;
        // unchanged inventories add no AX query, and an expired read stays unknown.
        let closingTargets = trusted ? Self.overviewClosingRoleTargets(first, second) : []
        let closingRoles: [Int32: OverviewWindowRole.Owner]
        if closingTargets.isEmpty { closingRoles = [:] }
        else {
            diagnostic?("closing-changed-window-roles")
            closingRoles = OverviewWindowRole.read(targets: closingTargets, revision: request.revision, deadline: roleBudgetStart + 1)
        }
        diagnostic?("second-active")
        let activeAfterRead = observedActiveNumbers()
        let activeAfter = activeAfterRead ?? []
        let active = activeBefore.intersection(activeAfter)
        let observedActive = activeBefore.union(activeAfter)
        diagnostic?("last-boundary")
        let lastBoundary = firstBoundary?.inventory == nil ? nil : SpaceBoundary.read(displays: topology.displays, windowIDs: ids)
        diagnostic?("closing-topology-session-and-limits")
        guard topology == (try Topology()), WindowServerSession.available, !first.limited, !second.limited else {
            throw DesktopActionError.unsupported
        }
        let inventory = firstBoundary?.inventory == lastBoundary?.inventory ? lastBoundary?.inventory : nil
        diagnostic?("boundary-inventory-agreement")
        if firstBoundary?.inventory != lastBoundary?.inventory { throw DesktopActionError.unsupported }
        let lastFullMembers = inventory?.fullscreenMembers() ?? [:]
        let previous = Dictionary(uniqueKeysWithValues: first.windows.map { ($0.windowID, $0) })
        let currentByDisplay = Dictionary(uniqueKeysWithValues: (inventory?.scopes ?? []).map { scope in
            (scope.displayID, scope.records.first(where: \.isCurrent))
        }).compactMapValues { $0 }
        diagnostic?("closing-stage-preference")
        let stageAfter = StageManagerPreference.read()
        let stageManager = stageBefore == stageAfter ? stageAfter : nil
        let bound = request.boundWindows
        var windows = [WindowObservation]()
        // Absence only proves emptiness when every eligible CG surface was accounted for.
        let hasBackground = inventory?.scopes.flatMap(\.records).contains { !$0.isCurrent && $0.ordinaryUUID != nil } == true
        var complete = true
        var issues = OverviewIssues()
        var catalogIssues = [String]()
        var catalogIssueWindows = [CatalogIssueWindowFacts]()
        func incomplete(_ reason: String, window: CGWindowMetadata? = nil) {
            complete = false
            issues.record(reason, missingFirstRow: window.map {
                previous[$0.windowID] == nil && $0.process.hasLifecycleEvidence &&
                    $0.frame.isValid && min($0.frame.width, $0.frame.height) > 1
            } == true)
            guard catalogIssues.count < 32 else { return }
            catalogIssues.append(window.map { "\(reason):pid=\($0.process.pid),window=\($0.windowID)" } ?? reason)
            guard let window, catalogIssueWindows.count < CatalogIssueWindowFacts.limit else { return }
            let number = window.windowID, before = previous[number]
            func sample(_ row: CGWindowMetadata, list: List, active: Set<UInt32>?) -> CatalogIssueWindowFacts.Sample {
                .init(pid: row.process.pid, birth: row.process.launchEpochMicroseconds, frame: SurfaceRect(row.frame),
                      reportedOnscreen: row.isOnscreen, observedOnscreen: list.observedOnscreen.map { $0.contains(number) },
                      active: active.map { $0.contains(number) }, ordered: list.observedAcrossSpaces.map { $0.contains(number) },
                      ownerUnhidden: list.unhiddenOwners.contains(row.process.pid))
            }
            // The roles were read between CG inventories for the first PID.
            // Keep that identity explicit if this failed row changed owners.
            let source: CatalogIssueWindowFacts.Role.Source = currentNumbers.contains(number) ? .current :
                (otherNumbers.contains(number) ? .background : .notRequested)
            let owner = before.flatMap { row in
                source == .current ? roles[row.process.pid] : (source == .background ? otherRoles[row.process.pid] : nil)
            }
            let role = owner?.windows[number]
            catalogIssueWindows.append(.init(issueIndex: catalogIssues.count - 1, number: number,
                first: before.map { sample($0, list: first, active: activeBeforeRead) },
                second: sample(window, list: second, active: activeAfterRead),
                left: firstBoundary?.membership[number], right: lastBoundary?.membership[number],
                role: .init(firstPID: before?.process.pid, source: source, ownerRead: owner != nil, windowRead: role != nil,
                            everyNumberKnown: owner?.everyNumberKnown, allRolesRead: owner?.allRolesRead,
                            ordinary: role?.ordinary, minimized: role?.minimized, fullscreen: role?.fullscreen)))
        }
        if inventory == nil { incomplete("nativeInventoryUnavailable") }
        if hasBackground && (!first.backgroundCollectionComplete || !second.backgroundCollectionComplete ||
                             backgroundInventory != inventory) { incomplete("backgroundRosterIncomplete") }
        let nonordinaryAdditions = Self.overviewNonordinaryAdditions(first, second,
            activeAfter: activeAfterRead, closingRoles: closingRoles)
        if let reason = Self.overviewRosterIssue(first, second, excluding: nonordinaryAdditions) { incomplete(reason) }
        let admitted = inventory?.scopes.flatMap(\.records).filter { $0.ordinaryUUID != nil || $0.fullscreenUUID != nil } ?? []
        let supported = Set(admitted.map(\.id))
        diagnostic?("window-classification")
        let ranks = Self.overviewRanks(windows: second.windows, onscreen: second.observedOnscreenOrder)
        for entry in second.windows {
            if nonordinaryAdditions.contains(entry.windowID) { continue }
            guard let before = previous[entry.windowID], let birth = entry.process.launchEpochMicroseconds, birth > 0,
                  before.process == entry.process,
                  min(entry.frame.width, entry.frame.height) > 1 else { incomplete("windowIdentityOrBounds", window: entry); continue }
            let visible = active.contains(entry.windowID) && before.isOnscreen == true && entry.isOnscreen == true
            if firstBoundary?.excludesUnplacedSurface(entry.windowID, through: lastBoundary,
                firstReportedOnscreen: before.isOnscreen, lastReportedOnscreen: entry.isOnscreen,
                firstOnscreen: first.observedOnscreen, lastOnscreen: second.observedOnscreen,
                firstActive: activeBeforeRead, lastActive: activeAfterRead,
                firstOrdered: first.observedAcrossSpaces, lastOrdered: second.observedAcrossSpaces) == true { continue }
            // Our inactive group windows can remain in CG's all-window list.
            // Their independently confirmed hidden membership is not a failed
            // ordinary-desktop read. The retained engine witness still owns and
            // verifies those windows; no directory row or write lease is minted.
            if firstBoundary?.excludesNonManagedWindow(entry.windowID, through: lastBoundary,
                firstOnscreen: first.observedOnscreen.map { $0.contains(entry.windowID) || before.isOnscreen == true } ?? before.isOnscreen,
                lastOnscreen: second.observedOnscreen.map { $0.contains(entry.windowID) || entry.isOnscreen == true } ?? entry.isOnscreen,
                active: activeBeforeRead != nil && activeAfterRead != nil ? observedActive.contains(entry.windowID) : nil) == true { continue }
            let left = firstBoundary?.membership[entry.windowID], right = lastBoundary?.membership[entry.windowID]
            guard left == right else { incomplete("membershipChanged", window: entry); continue }
            if right == nil || right == .unknown {
                func presence(_ numbers: Set<UInt32>?) -> String {
                    numbers.map { $0.contains(entry.windowID) ? "yes" : "no" } ?? "unknown"
                }
                let reason = "membershipUnavailable(emptyInclusive=\(firstBoundary?.unplaced.contains(entry.windowID) == true),\(lastBoundary?.unplaced.contains(entry.windowID) == true)" +
                    ";CG=\(presence(first.observedOnscreen)),\(presence(second.observedOnscreen))" +
                    ";active=\(presence(activeBeforeRead)),\(presence(activeAfterRead))" +
                    ";allSpaces=\(presence(first.observedAcrossSpaces)),\(presence(second.observedAcrossSpaces)))"
                incomplete(reason, window: entry)
            }
            let memberDisplays: [String]
            if case .known(let ids) = right {
                memberDisplays = inventory?.scopes.filter { $0.records.contains { ids.contains($0.id) } }.map(\.displayID) ?? []
            } else { memberDisplays = [] }
            let firstRect = firstLogical[entry.windowID], lastRect = lastLogical[entry.windowID]
            let geometry = Self.catalogGeometry(firstLogical: firstRect, lastLogical: lastRect, firstCG: before.frame,
                                                lastCG: entry.frame, stageDefinitelyOff: stageManager == false)
            let afterSlices = try topology.geometry.slices(of: lastRect ?? entry.frame)
            let beforeSlices = try topology.geometry.slices(of: firstRect ?? before.frame)
            guard let displayID = Self.overviewDisplay(before: beforeSlices, after: afterSlices, memberDisplays: memberDisplays),
                  let display = topology.displays.first(where: { $0.id == displayID }) else { incomplete("displayUnresolved", window: entry); continue }
            let record = currentByDisplay[display.id]
            var proof: String?
            var membership = WindowMembership.unknown
            var nativeMember = false
            if case .known(let ids) = right {
                // Preserve the negative evidence from internal/other-Space records.
                // Otherwise a public surface could be relabelled as unknown or current.
                membership = .known(recordIDs: ids)
            }
            if case .known(let ids) = right, !supported.isDisjoint(with: ids) {
                guard memberDisplays.contains(display.id) else { incomplete("membershipDisplayMismatch", window: entry); continue }
                nativeMember = true
                if let record, record.ordinaryUUID != nil, ids.contains(record.id) { proof = record.id }
            }
            guard visible || nativeMember else { continue }
            guard let rank = ranks[entry.windowID] else {
                incomplete("onscreenOrderUnavailable", window: entry)
                continue
            }
            // A background member can be stored outside the display. Keep its identity
            // for selection without inventing a frame in the Space miniature.
            let global = SurfaceRect(entry.frame)
            let local = SurfaceRect(x: global.x - display.frame.x, y: global.y - display.frame.y, width: global.width, height: global.height)
            let ownerRoles = currentNumbers.contains(entry.windowID) ? roles[entry.process.pid] :
                (otherNumbers.contains(entry.windowID) ? otherRoles[entry.process.pid] : nil)
            let role = ownerRoles?.windows[entry.windowID]
            let fullID = record.flatMap { current -> String? in
                guard current.nativeKind == .fullscreen, membership == .known(recordIDs: [current.id]),
                      firstFullMembers[current.id]?.contains(entry.windowID) == true,
                      lastFullMembers[current.id]?.contains(entry.windowID) == true else { return nil }
                return current.id
            }
            let fullPresented = fullID != nil && role?.ordinary == true && role?.minimized == false &&
                first.unhiddenOwners.contains(entry.process.pid) && second.unhiddenOwners.contains(entry.process.pid) &&
                before.isOnscreen == true && entry.isOnscreen == true &&
                display.frame.geometry.intersection(entry.frame) == entry.frame &&
                display.frame.geometry.intersection(before.frame) == before.frame
            let tile = fullID.flatMap { inventory?.activeTiles[$0] }.map { tiles in
                tiles.count == 2 && tiles.contains { $0.pid == entry.process.pid && $0.number == entry.windowID &&
                    ($0.frame.componentError(from: local.geometry) <= 2 || $0.frame.componentError(from: entry.frame) <= 2) }
            }
            let axConfirmsFrame = role?.frame.map { $0.componentError(from: entry.frame) <= 2 } == true
            let fullGeometry = fullPresented && before.frame == entry.frame && (geometry.usualPresentation || tile == true || axConfirmsFrame)
            let publicGeometry = sharedSpaces && visible && before.frame == entry.frame && axConfirmsFrame
            let presented = fullPresented || Self.presentedInOverview(publiclyVisible: visible,
                orderedAcrossSpaces: first.orderedAcrossSpaces.contains(entry.windowID) && second.orderedAcrossSpaces.contains(entry.windowID),
                currentMember: proof != nil, onDisplay: afterSlices.contains { $0.displayID == display.id } &&
                    beforeSlices.contains { $0.displayID == display.id },
                ownerUnhidden: first.unhiddenOwners.contains(entry.process.pid) && second.unhiddenOwners.contains(entry.process.pid),
                readsAX: role != nil || ownerRoles?.everyNumberKnown == true, role: role,
                drawnInStage: stageManager == true && before.isOnscreen == true && entry.isOnscreen == true)
            let meta = ObservedWindowMetadata(number: entry.windowID, pid: entry.process.pid,
                launchMicroseconds: entry.process.launchEpochMicroseconds, element: nil, globalFrame: global,
                frontToBack: rank, minimized: role?.minimized, fullScreen: role?.fullscreen, isOnscreen: entry.isOnscreen,
                onActiveDesktop: visible, overviewSpaceID: proof,
                hasCatalogGeometry: fullID != nil ? fullGeometry :
                    (geometry.usualPresentation || publicGeometry) && afterSlices.contains(where: { $0.displayID == display.id }),
                catalogLogicalFrame: geometry.logical.map(SurfaceRect.init), overviewIsPresented: presented,
                overviewOrdinaryRole: OverviewWindowRole.classification(of: entry.windowID, owner: ownerRoles, current: proof != nil || fullID != nil),
                activeFullscreenSpaceID: fullID, matchesNativeTile: tile)
            windows.append(.init(id: "\(entry.process.pid)/\(birth)/\(entry.windowID)",
                displayID: display.id, bounds: local, membership: membership, confidence: .unknown, metadata: meta))
        }
        diagnostic?("snapshot-construction")
        if let bound {
            let declared = Set(bound)
            // Extra work rows still make the two-list proof below incomplete.
            // The private reply carries only its declared originals so the Host
            // can fall back normally instead of tearing down a valid read channel.
            windows.removeAll { row in
                guard let m = row.metadata, let birth = m.launchMicroseconds else { return true }
                return !declared.contains(.init(pid: m.pid, birth: birth, number: m.number))
            }
        }
        var result = DesktopSnapshot.observed(request, from: from, to: Date(), build: clock.operatingSystemVersionString,
            topology: topology.fingerprint, consistent: true, separateSpaces: topology.separateSpaces,
            displays: topology.displays, scopes: inventory?.scopes ?? [], windows: windows,
            evidence: .init(population: .workWindows, accessibility: trusted ? (targets.allSatisfy { roles[$0.pid]?.everyNumberKnown == true && roles[$0.pid]?.allRolesRead == true } ? .available : .partial) : .denied,
                spaces: inventory == nil ? .disabled : .observed, rows: [], windowLimitReached: false,
                beganUptime: start, endedUptime: clock.systemUptime, stageManagerEnabled: stageManager,
                catalogComplete: bound == nil && inventory != nil && complete))
        if let bound {
            result.native?.boundWindows = bound
            result.native?.boundWindowReadComplete = inventory != nil && complete && Self.confirmsBoundWindowRead(bound,
                first: first, second: second, firstBoundary: firstBoundary, lastBoundary: lastBoundary,
                firstActive: activeBeforeRead, lastActive: activeAfterRead)
            if diagnostic != nil, result.native?.boundWindowReadComplete == false {
                // Count only existing observations. No extra IPC, titles or content.
                let expected = Set(bound.map(\.number))
                func coverage(_ list: List) -> [String: Any] {
                    let classified = Set(list.windows.map(\.windowID))
                    return ["rawComplete": list.boundScopeComplete,
                        "rawMissing": list.enumeratedWindowNumbers.map { expected.subtracting($0).count } ?? -1,
                        "classifiedMissing": expected.subtracting(classified).count,
                        "additional": classified.subtracting(expected).count]
                }
                let facts: [String: Any] = ["event": "desktopBoundCoverageRejected",
                    "requestRevision": request.revision, "required": bound.count,
                    "inventory": inventory != nil, "complete": complete,
                    "opening": coverage(first), "closing": coverage(second)]
                if var data = try? JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys]) {
                    data.append(0x0a); try? FileHandle.standardError.write(contentsOf: data)
                }
            }
        }
        result.native?.catalogIssues = catalogIssues.isEmpty ? nil : catalogIssues
        result.native?.catalogIssueWindows = catalogIssueWindows.isEmpty ? nil : catalogIssueWindows
        // A traced complete catalogue can still lose the selected appearance.
        // Preserve the same existing enumeration counts for that diagnostic;
        // no owner or window query is repeated to explain a later refusal.
        if bound == nil, !complete || diagnostic != nil, let firstCensus = first.census, let secondCensus = second.census {
            result.native?.catalogCensus = .init(first: firstCensus, second: secondCensus)
        }
        if let targets = request.sidebarAuditWindows {
            result.native?.sidebarWindowAudit = targets.prefix(2).map { key in
                var flags = ["catalogueAvailable": canRead, "readerAXTrusted": trusted, "backgroundInventory": backgroundInventory != nil,
                             "firstAccepted": first.windows.contains { $0.windowID == key.number && $0.process.pid == key.pid &&
                                 $0.process.launchEpochMicroseconds == key.birth },
                             "secondAccepted": second.windows.contains { $0.windowID == key.number && $0.process.pid == key.pid &&
                                 $0.process.launchEpochMicroseconds == key.birth },
                             "currentRoleRequested": currentNumbers.contains(key.number), "backgroundRoleRequested": otherNumbers.contains(key.number),
                             "scopedMetadataEmitted": windows.contains { $0.metadata?.number == key.number && $0.metadata?.pid == key.pid &&
                                 $0.metadata?.launchMicroseconds == key.birth }]
                for (k,v) in first.audit[key.number] ?? [:] { flags["first." + k] = v }
                for (k,v) in second.audit[key.number] ?? [:] { flags["second." + k] = v }
                let prior = firstBoundary?.membership[key.number], latest = lastBoundary?.membership[key.number]
                flags["membershipStable"] = prior != nil && prior == latest
                if case let .known(ids) = latest { flags["membershipExclusive"] = ids.count == 1 }
                let owner = currentNumbers.contains(key.number) ? roles[key.pid] : otherRoles[key.pid]
                flags["ownerAXListRead"] = owner != nil
                flags["ownerAllNumbersRead"] = owner?.everyNumberKnown
                flags["listedAXWindow"] = owner?.windows[key.number] != nil
                return .init(key, flags: flags)
            }
        }
        if diagnostic != nil, Set(first.windows.map(\.windowID)) != Set(second.windows.map(\.windowID)) {
            traceRosterChange(first: first, second: second, opening: firstBoundary, closing: lastBoundary,
                activeBefore: activeBeforeRead, activeAfter: activeAfterRead, roles: roles, closingRoles: closingRoles)
        }
        let ownerLookupsComplete = [first.census, second.census].allSatisfy {
            $0?.ownersUnavailable == 0 && $0?.ownersMissingBundle == 0
        }
        guard !complete else {
            return .init(snapshot: result, unavailableOwners: nil, issueCount: issues.count, ownerLookupsComplete: ownerLookupsComplete)
        }
        func completeRoles(_ targets: [OverviewWindowRole.Target], _ owners: [Int32: OverviewWindowRole.Owner],
                           current: Bool) -> Bool {
            targets.allSatisfy { target in
                guard let owner = owners[target.pid], owner.everyNumberKnown, owner.allRolesRead else { return false }
                return target.numbers.allSatisfy { number in
                    guard let role = owner.windows[number] else { return !current }
                    return role.ordinary == true && role.minimized != nil
                }
            }
        }
        let currentRolesComplete = completeRoles(targets, roles, current: true)
        let backgroundRolesComplete = completeRoles(others, otherRoles, current: false)
        let retry = Self.unavailableOverviewOwners(first: first, second: second, issues: issues, snapshot: result,
            activeBefore: activeBeforeRead, activeAfter: activeAfterRead,
            rolesComplete: currentRolesComplete && backgroundRolesComplete)
        if diagnostic != nil, retry == nil,
           (first.census?.ownersUnavailable ?? 0) > 0 || (second.census?.ownersUnavailable ?? 0) > 0 {
            // Failure-only facts from the reads already completed. A matching
            // census alone does not establish which strict retry gate rejected.
            func roleFacts(_ targets: [OverviewWindowRole.Target], _ owners: [Int32: OverviewWindowRole.Owner]) -> [String: Int] {
                var facts = ["targets": targets.count, "windows": 0, "ownerUnavailable": 0,
                    "numbersIncomplete": 0, "rolesIncomplete": 0, "missingRow": 0,
                    "ordinary": 0, "nonordinary": 0, "unknownOrdinary": 0, "ordinaryMinimizedUnknown": 0]
                for target in targets {
                    facts["windows", default: 0] += target.numbers.count
                    guard let owner = owners[target.pid] else { facts["ownerUnavailable", default: 0] += 1; continue }
                    if !owner.everyNumberKnown { facts["numbersIncomplete", default: 0] += 1 }
                    if !owner.allRolesRead { facts["rolesIncomplete", default: 0] += 1 }
                    for number in target.numbers {
                        guard let role = owner.windows[number] else { facts["missingRow", default: 0] += 1; continue }
                        let kind = role.ordinary.map { $0 ? "ordinary" : "nonordinary" } ?? "unknownOrdinary"
                        facts[kind, default: 0] += 1
                        if role.ordinary == true, role.minimized == nil { facts["ordinaryMinimizedUnknown", default: 0] += 1 }
                    }
                }
                return facts
            }
            let facts: [String: Any] = ["event": "desktopOverviewOwnerRetryRejected",
                "readSession": request.session.uuidString, "requestRevision": request.revision,
                "nativeBeganUptime": start, "nativeEndedUptime": result.native!.endedUptime,
                "currentRolesComplete": currentRolesComplete, "backgroundRolesComplete": backgroundRolesComplete,
                "currentRoles": roleFacts(targets, roles), "backgroundRoles": roleFacts(others, otherRoles),
                "firstBackgroundComplete": first.backgroundCollectionComplete,
                "secondBackgroundComplete": second.backgroundCollectionComplete,
                "onscreenKnownUnchanged": first.observedOnscreen != nil && first.observedOnscreen == second.observedOnscreen,
                "acrossSpacesKnownUnchanged": first.observedAcrossSpaces != nil && first.observedAcrossSpaces == second.observedAcrossSpaces,
                "activeKnownUnchanged": activeBeforeRead != nil && activeBeforeRead == activeAfterRead,
                "issueCount": issues.count, "rosterChanges": issues.rosterChanges,
                "missingFirstRows": issues.missingFirstRows, "otherIssue": issues.otherFailure]
            if var bytes = try? JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys]) {
                bytes.append(0x0a); try? FileHandle.standardError.write(contentsOf: bytes)
            }
        }
        return .init(snapshot: result, unavailableOwners: retry, issueCount: issues.count, ownerLookupsComplete: ownerLookupsComplete)
    }
}

private enum WindowServerSession {
    static var available: Bool {
        let console = CGSessionCopyCurrentDictionary() as? [String: Any]
        return console?[kCGSessionOnConsoleKey as String] as? Bool == true &&
            console?[kCGSessionLoginDoneKey as String] as? Bool == true && console?["CGSSessionScreenIsLocked"] as? Bool != true
    }
}
