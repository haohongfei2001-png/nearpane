import AppKit
import ApplicationServices
import CryptoKit
import Darwin
import Security
import NearpaneCore
import WindowGeometryCore
import CReadOnlySpaces

@MainActor
struct Reader {
    let request: DesktopReadRequest
    let clock = ProcessInfo.processInfo
    let windowLimit = 192
    #if NEARPANE_ISOLATED_GUI_LAB
    // Scope-only console fixtures can report type evidence from this very read,
    // without another trip to WindowServer or changing the product wire format.
    var scopeTypes: (([String: [String]]) -> Void)?
    #endif

    private func titleToken(_ title: String) -> String? {
        Self.titleToken(title, session: request.session)
    }

    // Both CG and AX may report a title on every directory read. Preserve
    // the exact session-scoped wire token without 32 formatter allocations.
    private nonisolated static let hexDigits = Array("0123456789abcdef".utf8)
    nonisolated static func titleToken(_ title: String, session: UUID) -> String? {
        guard !title.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data((session.uuidString + title).utf8))
        var bytes = [UInt8]()
        bytes.reserveCapacity(2 * SHA256.Digest.byteCount)
        for byte in digest {
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 15)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func boundWindowRows(_ rows: [[String: Any]], originals: [NativeSpaceWindow])
        -> (rows: [[String: Any]], complete: Bool) {
        guard DesktopReadRequest.validBoundWindows(originals) else { return ([], false) }
        let owners = Set(originals.map(\.pid))
        let byNumber = Dictionary(uniqueKeysWithValues: originals.map { ($0.number, $0.pid) })
        var selected = [[String: Any]](), seen = Set<UInt32>(), complete = true
        for row in rows {
            let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)
                .flatMap(SpaceInventory.windowNumber).flatMap { Int32(exactly: $0) }
            let number = (row[kCGWindowNumber as String] as? NSNumber).flatMap(SpaceInventory.windowNumber)
            // An unidentifiable surface cannot be asserted to be unrelated.
            guard let pid, pid > 0, let number, number > 0 else { complete = false; continue }
            guard owners.contains(pid) || byNumber[number] != nil else { continue }
            guard (byNumber[number] == nil || byNumber[number] == pid), seen.insert(number).inserted else {
                complete = false
                continue
            }
            // Keep additional same-owner surfaces for the full reader's existing
            // classification. Raw AppKit menu/backing surfaces are not themselves
            // new work windows, nor may they be discarded before that proof.
            selected.append(row)
        }
        return (selected, complete && Set(byNumber.keys).isSubset(of: seen))
    }

    /// A parked original can be missing from both the public list and
    /// AppKit's ordering. Include its number in the existing exact CG batch.
    /// This is a read request only. Never add an ID to any observed list.
    static func missingNumbers(ordered: Set<UInt32>, known: Set<UInt32>,
                               originals: [NativeSpaceWindow]?) -> Set<UInt32> {
        var missing = ordered.subtracting(known)
        if let originals, DesktopReadRequest.validBoundWindows(originals) {
            for target in originals where !known.contains(target.number) {
                missing.insert(target.number)
            }
        }
        return missing
    }

    /// Missing AppKit numbers share one public WindowServer request. A missing
    /// or malformed batch still uses the original exact-number lookup, so a
    /// closed window cannot make an unrelated new owner disappear from the census.
    static func missingWindowRows(_ numbers: Set<UInt32>,
                                  batch: ([UInt32]) -> [[String: Any]]? = {
                                      NPReadWindowDescriptions($0, Int32($0.count)) as? [[String: Any]]
                                  },
                                  single: (UInt32) -> [[String: Any]]? = {
                                      CGWindowListCopyWindowInfo(.optionIncludingWindow, $0) as? [[String: Any]]
                                  }) -> [[String: Any]] {
        guard !numbers.isEmpty else { return [] }
        let ordered = numbers.sorted()
        var resolved = [UInt32: [String: Any]]()
        if let rows = batch(ordered) {
            for row in rows {
                guard let number = row[kCGWindowNumber as String] as? UInt32,
                      numbers.contains(number), resolved[number] == nil else {
                    resolved.removeAll()
                    break
                }
                resolved[number] = row
            }
        }
        return ordered.compactMap { number in
            if let row = resolved[number] { return row }
            guard let exact = single(number), exact.count == 1,
                  exact[0][kCGWindowNumber as String] as? UInt32 == number else { return nil }
            return exact[0]
        }
    }

    private func incarnation(_ pid: Int32) -> ProcessIdentity {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_pid == UInt32(pid),
              info.pbi_start_tvsec > 0 else { return .init(pid: pid, launchEpochMicroseconds: nil) }
        return .init(pid: pid, launchEpochMicroseconds: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec)
    }

    struct List: Equatable {
        var windows: [CGWindowMetadata] = []
        var limited = false
        var backgroundCollectionComplete = false
        var boundScopeComplete = false
        var census: CatalogCensusFacts.Sample?
        var unresolvedOwnerCollapse = false
        var audit = [UInt32: [String: Bool]]()
        var orderedAcrossSpaces = Set<UInt32>()
        // Complete raw number census before owner, layer or visibility filtering.
        // A missing accepted row is not itself evidence that its window left.
        var enumeratedWindowNumbers: Set<UInt32>?
        var observedAcrossSpaces: Set<UInt32>?
        var observedOnscreen: Set<UInt32>?
        var observedOnscreenOrder: [UInt32]?
        var unhiddenOwners = Set<Int32>()
        var acceptedOpeningApplications = [Int32: NSRunningApplication]()
    }

    func windowList(overview: Bool = false, backgroundInventory: SpaceInventory? = nil,
                    ownerDeadline: Double? = nil, traceOwnerBoundary: String? = nil, openingList: List? = nil,
                    diagnostic: ((String) -> Void)? = nil,
                    presentation: ((EmptyDesktopPresentationInventory?, [[String: Any]]) -> Void)? = nil) throws -> List {
        let fixture = request.fixtureWindows.map(Set.init), anchors = Set(request.anchors.map(\.number))
        let requested = fixture.map { $0.union(anchors) }
        // Opening and closing share these seven timing keys, keeping the existing
        // bounded trace while distinguishing native calls from owner classification.
        diagnostic?("window-list/public-records")
        let descriptions: CFArray?
        if let requested {
            guard !requested.isEmpty else { return List() }
            descriptions = NPReadVisibleWindowDescriptions(Array(requested), Int32(requested.count))
        } else {
            descriptions = CGWindowListCopyWindowInfo([overview ? .optionAll : .optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        }
        guard var list = descriptions as? [[String: Any]] else { throw DesktopActionError.unsupported }
        if let presentation {
            presentation(!overview && fixture == nil ? EmptyDesktopPresentationInventory(rows: list) : nil, list)
        }
        var result = List()
        if overview {
            result.census = .init()
            result.census?.publicRows = list.count
        }
        let requestedAudit = Array((request.sidebarAuditWindows ?? []).prefix(2))
        func auditRows(_ name: String, in rows: [[String: Any]]) {
            for w in requestedAudit {
                let matching = rows.first { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == w.number }
                result.audit[w.number, default: [:]][name] = matching?[kCGWindowOwnerPID as String] as? Int32 == w.pid
            }
        }
        if overview {
            auditRows("publicCG", in: list)
            // IsOnscreen is an optional CG dictionary key. A separate complete
            // onscreen enumeration supplies negative visibility evidence without
            // treating a missing key as false.
            // The independent complete list supplies numbers only. Do not ask
            // WindowServer to construct every visible window's description just
            // to discard all fields except its ID. Opening/closing full records,
            // AX roles, process births and Space membership remain separate.
            diagnostic?("window-list/onscreen-numbers")
            if let order = Self.onscreenNumberOrder() {
                result.observedOnscreenOrder = order
                result.observedOnscreen = Set(order)
            }
            // The WindowServer enumeration and AppKit's ordered window numbers are
            // independent during a stage transition. Resolve a missing number against
            // its own CG record; never infer its owner or Space from another window.
            var known = Set(list.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value })
            diagnostic?("window-list/ordered-numbers")
            result.observedAcrossSpaces = Self.windowNumberSet(NSWindow.windowNumbers(options: [.allApplications, .allSpaces]))
            result.orderedAcrossSpaces = result.observedAcrossSpaces ?? []
            diagnostic?("window-list/missing-records")
            let missing = Self.missingNumbers(ordered: result.orderedAcrossSpaces, known: known,
                                              originals: request.boundWindows)
            for row in Self.missingWindowRows(missing) {
                list.append(row)
                if let number = row[kCGWindowNumber as String] as? UInt32 { known.insert(number) }
            }
            diagnostic?("window-list/background-members")
            if let backgroundInventory {
                let background=Self.backgroundRows(in:backgroundInventory,known:known)
                auditRows("addedBySpaceLookup", in: background.rows)
                list.append(contentsOf:background.rows)
                result.backgroundCollectionComplete=background.complete
            }
        }
        if overview {
            let rawNumbers = list.compactMap { $0[kCGWindowNumber as String] as? NSNumber }
            if rawNumbers.count == list.count { result.enumeratedWindowNumbers = Self.windowNumberSet(rawNumbers) }
            for w in requestedAudit {
                var flags = result.audit[w.number] ?? [:]
                let row = list.first { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == w.number &&
                    $0[kCGWindowOwnerPID as String] as? Int32 == w.pid }
                flags["sameProcessBirth"] = incarnation(w.pid).launchEpochMicroseconds == w.birth
                flags["appKitAllSpaces"] = result.orderedAcrossSpaces.contains(w.number)
                flags["rowFound"] = row != nil
                if let row {
                    flags["rowLayerZero"] = row[kCGWindowLayer as String] as? Int == 0
                    flags["rowDrawn"] = (row[kCGWindowAlpha as String] as? Double ?? 0) > 0
                    flags["rowHasBounds"] = row[kCGWindowBounds as String] is NSDictionary
                }
                result.audit[w.number] = flags
            }
        }
        diagnostic?("window-list/scoped-filter")
        if let bound = request.boundWindows {
            // Keep the real public/Space-number census above. Only the original
            // owners are classified or queried below. The final two-boundary
            // identity proof still rejects any additional work window or attachment.
            let selected = Self.boundWindowRows(list, originals: bound)
            list = selected.rows
            result.boundScopeComplete = selected.complete
        }
        diagnostic?("window-list/owners")
        var seen = Set<UInt32>(), owners = [Int32: OwnerClassification](), processes = [Int32: ProcessIdentity]()
        var applications: ApplicationCensus<NSRunningApplication>?
        func applicationCensus() -> ApplicationCensus<NSRunningApplication> {
            if let applications { return applications }
            let census = ApplicationCensus(applications: { NSWorkspace.shared.runningApplications })
            applications = census
            return census
        }
        var missingOwners = [MissingOwnerRead]()
        var missingRows = [(Int32, UInt32, [String: Any])]()
        result.census?.expandedRows = list.count
        func appendWindow(_ pid: Int32, _ number: UInt32, _ row: [String: Any]) throws {
            guard seen.insert(number).inserted, let fields = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: fields) else { throw GeometryError.invalidGeometry }
            let frame = Rect(rect.minX, rect.minY, rect.width, rect.height)
            guard frame.isValid, !overview || min(frame.width, frame.height) > 1 else { return }
            guard result.windows.count < (overview ? 4096 : windowLimit) else { result.limited = true; return }
            let process = processes[pid] ?? incarnation(pid); processes[pid] = process
            let reportedOnscreen: Bool?
            if let value = row[kCGWindowIsOnscreen as String], CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() {
                reportedOnscreen = (value as? NSNumber)?.boolValue
            } else { reportedOnscreen = nil }
            result.windows.append(CGWindowMetadata(process: process, windowID: number,
                title: overview ? nil : (row[kCGWindowName as String] as? String).flatMap(titleToken), frame: frame,
                isOnscreen: reportedOnscreen,
                frontToBackIndex: result.windows.count))
        }
        func count(_ owner: OwnerClassification, pid: Int32) {
            if owner.unhidden { result.unhiddenOwners.insert(pid) }
            switch owner.kind {
            case .accepted: result.census?.ownersAccepted += 1
            case .unavailable: result.census?.ownersUnavailable += 1
            case .nonregular: result.census?.ownersNotRegular += 1
            case .missingBundle: result.census?.ownersMissingBundle += 1
            case .excludedBundle: result.census?.ownersExcludedBundle += 1
            }
        }
        for row in list {
            guard let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid > 0,
                  let number = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value, number != 0,
                  (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  overview || (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true,
                  (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0 > 0 else { continue }
            result.census?.eligibleSurfaceRows += 1
            if let fixture {
                guard pid == request.parentPID, fixture.contains(number) || anchors.contains(number) else { continue }
            } else if pid == request.parentPID {
                guard anchors.contains(number) else {
                    result.census?.parentExcludedRows += 1
                    continue
                }
            } else {
                if owners[pid] == nil {
                    let opening = overview ? OwnerProcessRead.read(pid) : nil
                    let app: NSRunningApplication?
                    if let opening {
                        if request.boundWindows != nil {
                            app = ApplicationCensus<NSRunningApplication>.boundApplication(for: opening,
                                direct: { NSRunningApplication(processIdentifier: $0) }, roster: applicationCensus)
                        } else {
                            app = applicationCensus().application(for: opening, direct: { NSRunningApplication(processIdentifier: $0) })
                        }
                    } else { app = NSRunningApplication(processIdentifier: pid) }
                    let owner = OwnerClassification(app, overview: overview)
                    owners[pid] = owner
                    if overview, openingList == nil, owner.kind == .accepted, let app {
                        result.acceptedOpeningApplications[pid] = app
                    }
                    if let opening {
                        processes[pid] = opening.identity
                        if app == nil { missingOwners.append(.init(pid: pid, firstWindow: number, opening: opening)) }
                        result.census?.ownersChecked += 1
                        count(owner, pid: pid)
                    }
                }
                guard owners[pid]?.kind == .accepted else {
                    if overview, owners[pid]?.kind == .unavailable { missingRows.append((pid, number, row)) }
                    result.census?.ownerRejectedRows += 1
                    continue
                }
            }
            try appendWindow(pid, number, row)
            if result.limited { break }
        }
        if overview, !missingOwners.isEmpty {
            let collapse = !result.limited && result.windows.isEmpty &&
                owners.values.allSatisfy { $0.kind == .unavailable || $0.kind == .nonregular }
            let missingByOwner = Dictionary(grouping: missingRows, by: { $0.0 }).mapValues { $0.map { $0.1 } }
            let originalPID = Self.singleClosingOwner(missingOwners, rows: missingByOwner, opening: openingList, partial: result)
            let retained = originalPID.flatMap { openingList?.acceptedOpeningApplications[$0] }
            let missingOriginal = retained != nil
            let eligible = collapse || missingOriginal
            var recovered = false
            // The original application's independent AppKit/kernel repair must
            // not wait for an unrelated unavailable process to become readable.
            // Whole-owner collapse retains its original all-or-nothing path.
            let repairIndices = missingOriginal ? missingOwners.indices.filter { missingOwners[$0].pid == originalPID } : Array(missingOwners.indices)
            var repair = repairIndices.map { missingOwners[$0] }
            let checked = eligible ? ownerDeadline.flatMap {
                Self.resolveMissingOwners(&repair, deadline: $0, original: missingOriginal ? retained : nil)
            } : nil
            for (index, observed) in zip(repairIndices, repair) { missingOwners[index] = observed }
            if let checked, !missingOriginal || originalPID.map({ checked[$0]?.kind == .accepted }) == true {
                for (pid, owner) in checked {
                    result.census?.ownersUnavailable -= 1
                    count(owner, pid: pid)
                }
                if missingOriginal {
                    // Rebuild in the closing CG order. Appending the recovered
                    // owner's rows after its peers would change the stacking order.
                    var accepted = Dictionary(uniqueKeysWithValues: result.windows.map { ($0.windowID, $0.process.pid) })
                    let recoveredRows = missingRows.filter { checked[$0.0]?.kind == .accepted }
                    for (pid, number, _) in recoveredRows { accepted[number] = pid }
                    result.census?.ownerRejectedRows -= recoveredRows.count
                    result.windows.removeAll(keepingCapacity: true)
                    seen.removeAll(keepingCapacity: true)
                    for row in list {
                        guard let pid = row[kCGWindowOwnerPID as String] as? Int32,
                              let number = row[kCGWindowNumber as String] as? UInt32, accepted[number] == pid else { continue }
                        try appendWindow(pid, number, row)
                        if result.limited { break }
                    }
                } else {
                    for (pid, number, row) in missingRows where checked[pid]?.kind == .accepted {
                        result.census?.ownerRejectedRows -= 1
                        try appendWindow(pid, number, row)
                        if result.limited { break }
                    }
                }
                recovered = true
            }
            result.unresolvedOwnerCollapse = collapse && !recovered
            if let traceOwnerBoundary {
                traceMissingOwners(missingOwners, boundary: traceOwnerBoundary, retried: eligible,
                                   resolved: recovered && repair.count == missingOwners.count)
            }
        }
        // Optional-chain mutation holds exclusive access to result; finish its
        // independent window count read before opening that mutable access.
        let acceptedWindowCount = result.windows.count
        result.census?.acceptedWindows = acceptedWindowCount
        return result
    }

    private struct ReadAX {
        var values = [Int32: [AXWindowMetadata]]()
        var fullScreen = [UUID: Bool]()
        var fullscreenToolbars = [UUID: [AXFullscreenToolbar]]()
        var status: AXReadStatus = .available
    }

    private func accessibility(_ windows: [CGWindowMetadata], deadline: Double) -> ReadAX {
        var result = ReadAX()
        guard AXIsProcessTrusted() else { result.status = .denied; return result }
        let reader = AXMetadataReader(titleToken: titleToken, cgWindows: windows,
                                      nestedPresentationToolbars: !request.experimentalSpaces)
        var seen = Set<Int32>()
        for window in windows where seen.insert(window.process.pid).inserted {
            guard clock.systemUptime < deadline else { result.status = .partial; break }
            var issues = [MetadataIssue]()
            let first = reader.read(window.process, deadline: deadline, issues: &issues)
            let states = reader.fullScreen
            let toolbars = reader.fullscreenToolbars
            reader.fullScreen.removeAll()
            reader.fullscreenToolbars.removeAll()
            let second = reader.read(window.process, deadline: deadline, issues: &issues)
            guard issues.isEmpty, first == second, clock.systemUptime <= deadline,
                  first.allSatisfy({ states[$0.elementToken] == reader.fullScreen[$0.elementToken] }),
                  incarnation(window.process.pid) == window.process else {
                result.status = .partial; continue
            }
            result.values[window.process.pid] = second
            result.fullScreen.merge(reader.fullScreen) { _, new in new }
            result.fullscreenToolbars.merge(FullscreenToolbarEvidence.matchingReads(toolbars, reader.fullscreenToolbars)) { _, new in new }
        }
        return result
    }

    func activeNumbers() -> Set<UInt32> {
        observedActiveNumbers() ?? []
    }

    func observedActiveNumbers() -> Set<UInt32>? {
        // The allSpaces flag must stay absent. Only numbers are requested from AppKit.
        guard let active = Self.windowNumberSet(NSWindow.windowNumbers(options: .allApplications)) else { return nil }
        if let fixture = request.fixtureWindows { return active.intersection(fixture) }
        return active
    }

    nonisolated static func windowNumberSet(_ raw: [NSNumber]?) -> Set<UInt32>? {
        guard let raw, raw.count <= 16_384 else { return nil }
        var result = Set<UInt32>(minimumCapacity: raw.count)
        for value in raw {
            guard let id = SpaceInventory.windowNumber(value), id != 0,
                  result.insert(id).inserted else { return nil }
        }
        return result
    }

    nonisolated static func windowNumberOrder(_ raw: [NSNumber]?) -> [UInt32]? {
        guard let raw, raw.count <= 16_384 else { return nil }
        var seen = Set<UInt32>(minimumCapacity: raw.count)
        var numbers = [UInt32]()
        numbers.reserveCapacity(raw.count)
        for value in raw {
            guard let id = SpaceInventory.windowNumber(value), id != 0,
                  seen.insert(id).inserted else { return nil }
            numbers.append(id)
        }
        return numbers
    }

    nonisolated static func onscreenNumberOrder(
        read: (UnsafeMutablePointer<UInt32>, Int32) -> Int32 = NPReadOnscreenWindowNumbers
    ) -> [UInt32]? {
        var buffer = [UInt32](repeating: 0, count: 16_384)
        let count = buffer.withUnsafeMutableBufferPointer { read($0.baseAddress!, Int32($0.count)) }
        guard count >= 0, Int(count) <= buffer.count else { return nil }
        let values = buffer.prefix(Int(count)), numbers = Set(values)
        // A partial, duplicated or malformed list is unavailable, never absence.
        guard numbers.count == values.count, !numbers.contains(0) else { return nil }
        // Keep WindowServer's original front-to-back order for consumers that
        // need depth as well as set membership. Never perform a second read.
        return Array(values)
    }

    func sample() throws -> DesktopSnapshot {
        let console = CGSessionCopyCurrentDictionary() as? [String: Any]
        #if NEARPANE_ISOLATED_GUI_LAB
        // This separately compiled test helper can only inspect its parent's one
        // marked window in a different user's GUI, or perform a scope-only read.
        var physicalConsole = stat()
        let scopedConsole = CommandLine.arguments.dropFirst().first == "--read-enrolled-console"
        guard stat("/dev/console", &physicalConsole) == 0,
              scopedConsole ? (physicalConsole.st_uid == getuid() && console?[kCGSessionOnConsoleKey as String] as? Bool == true) : physicalConsole.st_uid != getuid(),
              console?[kCGSessionUserIDKey as String] as? UInt32 == getuid(),
              console?[kCGSessionLoginDoneKey as String] as? Bool == true,
              console?["CGSSessionScreenIsLocked"] as? Bool != true,
              request.parentPID == getppid(), request.experimentalSpaces,
              let allowedIDs = request.fixtureWindows, allowedIDs.count <= 1,
              request.anchors.map(\.number) == allowedIDs, request.anchors.allSatisfy({ $0.witness == .ownedWindow })
        else { throw DesktopActionError.unsupported }
        #else
        guard console?["kCGSSessionOnConsoleKey"] as? Bool == true,
              console?["CGSSessionScreenIsLocked"] as? Bool != true else { throw DesktopActionError.unsupported }
        #endif
        let build = clock.operatingSystemVersionString
        let stageBefore = StageManagerPreference.read()
        #if DEBUG
        var emptyDiagnostic = EmptyDesktopReadDiagnostic()
        #endif
        var firstPresentation: EmptyDesktopPresentationInventory?
        let from = Date(), start = clock.systemUptime, before = try Topology()
        let screenshotBefore = request.fixtureWindows == nil ? ScreenshotPresentationOwner.read(deadline: start + 0.25) : nil
        let dockBefore = request.fixtureWindows == nil ? DockPresentationOwner.read(
            deadline: min(start + 0.5, clock.systemUptime + 0.25)) : nil
        let list = try windowList(presentation: { inventory, raw in
            firstPresentation = inventory
            #if DEBUG
            EmptyDesktopPresentationInventory.diagnoseRead("first", rows: raw, inventory: inventory, into: &emptyDiagnostic)
            #endif
        })
        var status: SpaceReadStatus = .disabled
        if request.experimentalSpaces {
            switch NPReadOnlySpacesOpen() {
            case 1: status = .observed
            case 0: status = .unsupportedBuild
            default: status = .unavailable
            }
        }
        let activeBefore = activeNumbers()
        let ids = list.windows.map(\.windowID)
        let first = status == .observed ? SpaceBoundary.read(displays: before.displays, windowIDs: ids) : nil
        let ax = accessibility(list.windows, deadline: start + 1.25)
        let second = first?.inventory == nil ? nil : SpaceBoundary.read(displays: before.displays, windowIDs: ids)
        let activeAfter = activeNumbers()
        var secondPresentation: EmptyDesktopPresentationInventory?
        let again = try windowList(presentation: { inventory, raw in
            secondPresentation = inventory
            #if DEBUG
            EmptyDesktopPresentationInventory.diagnoseRead("second", rows: raw, inventory: inventory, into: &emptyDiagnostic)
            #endif
        }), topology = try Topology()
        let screenshotAfter = screenshotBefore == nil ? nil : ScreenshotPresentationOwner.read(
            deadline: min(start + 2.8, clock.systemUptime + 0.25))
        let screenshotOwner = ScreenshotPresentationOwner.matching(screenshotBefore, screenshotAfter)
        let dockAfter = dockBefore == nil ? nil : DockPresentationOwner.read(
            deadline: min(start + 2.8, clock.systemUptime + 0.25))
        let dockOwner = DockPresentationOwner.matching(dockBefore, dockAfter)
        let end = clock.systemUptime
        let stageAfter = StageManagerPreference.read()
        let stable = before == topology && list == again && stageBefore == stageAfter && end-start <= 3
        if status == .observed {
            if first?.inventory == nil || second?.inventory == nil { status = .unavailable }
            else if !stable || first != second { status = .unstable }
        }
        let boundary = status == .observed ? second : nil
        let scopes = boundary?.inventory?.scopes ?? []
        #if NEARPANE_ISOLATED_GUI_LAB
        if scopedConsole, request.fixtureWindows?.isEmpty == true, let inventory = boundary?.inventory {
            scopeTypes?(inventory.ordinaryRecordsByDisplay)
        }
        #endif
        var windows = [WindowObservation]()
        var candidates = request.anchors.filter { $0.witness == .ownedWindow }
        let elements = ax.values.sorted { $0.key < $1.key }.flatMap(\.value)
        // A presentation-only read has no Space membership or action grants.
        // Keep experimental inventory and all action-side identity checks on
        // their existing matchers; only fullscreen display follows title changes.
        let matches = request.experimentalSpaces
            ? WindowMatcher.matches(cg: list.windows, ax: elements)
            : DesktopPresentationWindowMatching.matches(cg: list.windows, ax: elements)
        for (index, entry) in list.windows.enumerated() {
            if entry.process.pid == request.parentPID && request.fixtureWindows?.contains(entry.windowID) != true { continue }
            let slices = try before.geometry.slices(of: entry.frame)
            guard let slice = slices.max(by: { $0.fractionOfWindow < $1.fractionOfWindow }),
                  let display = before.displays.first(where: { $0.id == slice.displayID }) else { continue }
            let match = matches[index]
            let unique = match.confidence == .corroboratedMetadata || match.confidence == .geometryOnly
            let element = unique ? elements[match.axCandidateIndices[0]] : nil
            let standardNumber = element?.standardWindowNumber.flatMap { n in
                elements.filter { $0.process == entry.process && $0.standardWindowNumber == n }.count == 1 ? n : nil
            }
            let confidence: NearpaneCore.IdentityConfidence
            switch match.confidence {
            case .corroboratedMetadata where standardNumber != nil && standardNumber != entry.windowID: confidence = .ambiguous
            case .corroboratedMetadata: confidence = .corroboratedMetadata
            case .geometryOnly: confidence = .geometryOnly
            case .ambiguous: confidence = .ambiguous
            case .unknown: confidence = .unknown
            }
            let data = ObservedWindowMetadata(number: entry.windowID, pid: entry.process.pid,
                launchMicroseconds: entry.process.launchEpochMicroseconds, element: element?.elementToken,
                globalFrame: SurfaceRect(entry.frame), frontToBack: entry.frontToBackIndex,
                minimized: element?.minimized, fullScreen: element.flatMap { ax.fullScreen[$0.elementToken] },
                axFrame: element?.frame.map(SurfaceRect.init), isOnscreen: entry.isOnscreen,
                axStandardWindowNumber: standardNumber,
                onActiveDesktop: stable && activeBefore.contains(entry.windowID) && activeAfter.contains(entry.windowID))
            let local = SurfaceRect(x: entry.frame.x-display.frame.x, y: entry.frame.y-display.frame.y,
                                    width: entry.frame.width, height: entry.frame.height)
            let observed = WindowObservation(id: "\(request.revision)/\(entry.process.pid)/\(entry.windowID)", displayID: display.id,
                                 bounds: local, membership: boundary?.membership[entry.windowID] ?? .unknown,
                                 confidence: confidence, metadata: data)
            windows.append(observed)
            if observed.canWitnessCurrentSpace, entry.process.pid != request.parentPID,
               activeBefore.contains(entry.windowID), activeAfter.contains(entry.windowID) {
                candidates.append(.init(number: entry.windowID, displayID: display.id, globalFrame: data.globalFrame, witness: .appKitActiveList))
            }
        }
        if stable, ax.status == .available, request.fixtureWindows == nil, !list.limited {
            let owners = FullscreenToolbarEvidence.owners(in: windows, toolbars: ax.fullscreenToolbars)
            for index in windows.indices {
                if let number = windows[index].metadata?.number { windows[index].metadata?.fullscreenToolbarOwner = owners[number] }
            }
        }
        let rows = boundary?.confirmedRows(displays: before.displays, separateSpaces: before.separateSpaces,
            complete: stable && !list.limited, candidates: candidates, windows: list.windows, parent: request.parentPID) ?? []
        // This independent receipt does not change List equality, ordinary Space
        // witnesses, memberships or any existing management admission condition.
        let emptyDisplays = stable && !list.limited && ax.status == .available && request.fixtureWindows == nil
            ? firstPresentation?.emptyDisplays(comparedTo: secondPresentation, displays: before.displays,
                parentPID: request.parentPID, toolWindows: Set(request.presentationToolWindows ?? []),
                screenshotOwner: screenshotOwner, dockOwner: dockOwner) ?? [] : []
        let ordinaryEmptyDisplays = emptyDisplays.filter { id in
            !scopes.contains { scope in
                scope.displayID == id && scope.records.contains { $0.isCurrent && $0.nativeKind == .fullscreen }
            }
        }
        var evidence = DesktopReadEvidence(population: request.fixtureWindows == nil ? .workWindows : .markedFixture,
            accessibility: ax.status, spaces: status, rows: rows, windowLimitReached: list.limited,
            beganUptime: start, endedUptime: end, stageManagerEnabled: stageBefore == stageAfter ? stageAfter : nil,
            emptyDesktopDisplayIDs: status == .unstable ? [] : ordinaryEmptyDisplays)
        #if DEBUG
        emptyDiagnostic.reasons["readerGate"] = !stable ? "unstableWorkInventoryOrTopology" : list.limited ? "windowLimit" :
            ax.status != .available ? "accessibilityUnavailable" : request.fixtureWindows != nil ? "fixture" :
            status == .unstable ? "unstableSpaces" : "eligible"
        firstPresentation?.diagnoseComparison(comparedTo: secondPresentation, displays: before.displays,
            parentPID: request.parentPID, toolWindows: Set(request.presentationToolWindows ?? []),
            screenshotOwner: screenshotOwner, dockOwner: dockOwner, into: &emptyDiagnostic)
        emptyDiagnostic.reasons["screenshotOwner"] = screenshotBefore == nil ? "beforeUnavailable" :
            screenshotAfter == nil ? "afterUnavailable" : screenshotOwner == nil ? "identityChanged" : "sameLiveAppleNoninteractiveOwner"
        if let screenshotOwner {
            emptyDiagnostic.reasons["screenshotOwnerPID"] = String(screenshotOwner.image.pid)
            emptyDiagnostic.reasons["screenshotOwnerBirth"] = String(screenshotOwner.image.birth)
        }
        emptyDiagnostic.reasons["dockOwner"] = dockBefore == nil ? "beforeUnavailable" :
            dockAfter == nil ? "afterUnavailable" : dockOwner == nil ? "identityChanged" : "sameLiveAppleOrdinaryDock"
        if let dockOwner {
            emptyDiagnostic.reasons["dockOwnerPID"] = String(dockOwner.image.pid)
            emptyDiagnostic.reasons["dockOwnerBirth"] = String(dockOwner.image.birth)
        }
        evidence.emptyDesktopDiagnostic = emptyDiagnostic
        #endif
        return .observed(request, from: from, to: Date(), build: build, topology: before.fingerprint, consistent: stable && status != .unstable,
                         separateSpaces: before.separateSpaces, displays: before.displays, scopes: scopes, windows: windows, evidence: evidence)
    }
}

@main enum DesktopReader {
    @MainActor static func validate(_ request: DesktopReadRequest, overview: Bool) throws {
        guard request.version == 1, request.revision > 0, request.parentPID == getppid(),
              request.anchors.count <= 16, (request.fixtureWindows?.count ?? 0) <= 32,
              (request.presentationToolWindows?.count ?? 0) <= 2,
              Set(request.presentationToolWindows ?? []).count == (request.presentationToolWindows?.count ?? 0),
              request.presentationToolWindows?.allSatisfy({ $0 > 0 }) != false else { throw DesktopActionError.unsupported }
        if let bound = request.boundWindows {
            guard overview, request.fixtureWindows == nil, request.anchors.isEmpty, !request.experimentalSpaces,
                  request.sidebarAuditWindows == nil, request.presentationToolWindows == nil,
                  DesktopReadRequest.validBoundWindows(bound) else { throw DesktopActionError.unsupported }
        }
        if let targets = request.sidebarAuditWindows {
            let own = try OrdinaryProcessImage.read(getpid())
            let parent = try OrdinaryProcessImage.read(getppid())
            let app = own.executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            guard overview, (1...2).contains(targets.count), Set(targets).count == targets.count,
                  app.pathExtension.lowercased() == "app",
                  own.executable == app.appendingPathComponent("Contents/Helpers/NearpaneDesktopReader"),
                  parent.executable == app.appendingPathComponent("Contents/MacOS/NearpaneHost"),
                  Bundle(url:app)?.executableURL?.resolvingSymlinksInPath() == parent.executable
            else { throw DesktopActionError.unsupported }
            var code: SecCode?, rule: SecRequirement?
            let requirement = #"anchor apple generic and identifier "com.holdsnow.nearpane.alpha" and certificate leaf[subject.OU] = "ZB9D4T66QB" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"#
            guard SecRequirementCreateWithString(requirement as CFString,[],&rule) == errSecSuccess,
                  SecCodeCopyGuestWithAttributes(nil,[kSecGuestAttributePid as String:parent.pid] as CFDictionary,[],&code) == errSecSuccess,
                  let code, let rule, SecCodeCheckValidity(code,SecCSFlags(rawValue:kSecCSStrictValidate),rule) == errSecSuccess,
                  try OrdinaryProcessImage.read(getppid()) == parent else { throw DesktopActionError.unsupported }
        }
    }

    @MainActor static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--self-check"] { print("Nearpane desktop reader 1"); return }
        do {
            #if NEARPANE_ISOLATED_GUI_LAB
            if arguments.count == 2, arguments[0] == "--enrolled-move-check", arguments[1].utf8.count <= 16384,
               let bytes = Data(base64Encoded: arguments[1]) {
                let request = try JSONDecoder().decode(EnrolledMoveRequest.self, from: bytes)
                let reply = try request.observe()
                FileHandle.standardOutput.write(try JSONEncoder().encode(reply))
                if !reply.matchesCheckpoint { exit(3) }
                return
            }
            if arguments.count == 4, ["--enrolled-route", "--enrolled-current-route"].contains(arguments[0]),
               let source = UInt32(arguments[2]), let target = UInt32(arguments[3]) {
                let result = try EnrolledRoute.sample(display: arguments[1], numbers: [source, target],
                                                      currentDisplayOnly: arguments[0] == "--enrolled-current-route")
                FileHandle.standardOutput.write(try JSONEncoder().encode(result))
                return
            }
            #else
            if arguments == ["--window-overview-service"] {
                NSApplication.shared.setActivationPolicy(.prohibited)
                let service = OverviewReaderService()
                service.start()
                withExtendedLifetime(service) { NSApplication.shared.run() }
                return
            }
            if arguments.count == 2, arguments[0] == "--admission", arguments[1].utf8.count < 16384,
               let bytes = Data(base64Encoded: arguments[1]) {
                let request = try JSONDecoder().decode(AdmissionReadRequest.self, from: bytes)
                FileHandle.standardOutput.write(try JSONEncoder().encode(AdmissionAXRead.observe(request)))
                return
            }
            #endif
            #if NEARPANE_ISOLATED_GUI_LAB
            let encodedCommands = ["--read-encoded", "--read-enrolled-console"]
            #else
            let encodedCommands = ["--read-encoded", "--window-overview"]
            #endif
            let bytes: Data
            if arguments == ["--read-once"] {
                bytes = FileHandle.standardInput.readData(ofLength: 8193)
            } else if arguments.count == 2, encodedCommands.contains(arguments[0]), arguments[1].utf8.count <= 10924,
                      let decoded = Data(base64Encoded: arguments[1]) {
                bytes = decoded
            } else { exit(2) }
            guard bytes.count <= 8192 else { exit(2) }
            let request = try JSONDecoder().decode(DesktopReadRequest.self, from: bytes)
            try validate(request, overview: arguments.first == "--window-overview")
            NSApplication.shared.setActivationPolicy(.prohibited)
            #if NEARPANE_ISOLATED_GUI_LAB
            var ordinary: [String: [String]]?
            let snapshot = try Reader(request: request, scopeTypes: { ordinary = $0 }).sample()
            if let ordinary, snapshot.isStructurallyValid {
                let reply = OrdinaryScopeSample(snapshot: snapshot, ordinaryRecordsByDisplay: ordinary)
                FileHandle.standardOutput.write(try JSONEncoder().encode(reply))
                return
            }
            #else
            let reader = Reader(request: request)
            let snapshot = try arguments.first == "--window-overview" ? reader.windowOverview() : reader.sample()
            #endif
            guard snapshot.isStructurallyValid else { exit(3) }
            FileHandle.standardOutput.write(try JSONEncoder().encode(snapshot))
        } catch { FileHandle.standardError.write(Data("Read-only desktop sample unavailable.\n".utf8)); exit(3) }
    }
}

#if NEARPANE_ISOLATED_GUI_LAB
private struct OrdinaryScopeSample: Encodable {
    let snapshot: DesktopSnapshot
    let ordinaryRecordsByDisplay: [String: [String]]
    private enum Keys: String, CodingKey { case ordinaryRecordsByDisplay }
    func encode(to encoder: Encoder) throws {
        try snapshot.encode(to: encoder)
        var fields = encoder.container(keyedBy: Keys.self)
        try fields.encode(ordinaryRecordsByDisplay, forKey: .ordinaryRecordsByDisplay)
    }
}
#endif
