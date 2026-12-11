import AppKit
import Darwin
import Foundation
import WindowGeometryCore

protocol OverviewApplicationOwner: NSObjectProtocol {
    var processIdentifier: pid_t { get }
    var isTerminated: Bool { get }
    var isHidden: Bool { get }
    var activationPolicy: NSApplication.ActivationPolicy { get }
    var bundleIdentifier: String? { get }
}

extension NSRunningApplication: OverviewApplicationOwner {}

extension Reader {
    struct OwnerProcessRead: Equatable, Encodable {
        let queriedPID: Int32, returnedBytes: Int32, systemErrno: Int32?
        let reportedPID: UInt32?, status: UInt32?, birth: UInt64?

        var liveBirth: UInt64? {
            guard returnedBytes == Int32(MemoryLayout<proc_bsdinfo>.size), systemErrno == nil,
                  queriedPID > 0, reportedPID == UInt32(queriedPID), let status, status > 0,
                  status != UInt32(SZOMB), let birth, birth > 0 else { return nil }
            return birth
        }

        static func read(_ pid: Int32) -> Self {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            errno = 0
            let bytes = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
            let error = errno
            let full = bytes == size
            let started = full && info.pbi_start_tvsec > 0 && info.pbi_start_tvusec < 1_000_000
                ? info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec : nil
            return .init(queriedPID: pid, returnedBytes: bytes, systemErrno: full ? nil : error,
                         reportedPID: full ? info.pbi_pid : nil, status: full ? info.pbi_status : nil, birth: started)
        }

        var identity: ProcessIdentity { .init(pid: queriedPID, launchEpochMicroseconds: liveBirth) }
    }

    /// One atomic AppKit roster per CG census avoids a series of independently
    /// failing PID constructors. The roster is metadata, not proof that a PID
    /// still exists: every result needs the original live kernel incarnation
    /// on both sides. A new app absent from this run-loop roster still gets its
    /// own direct lookup; duplicate or terminated entries cannot fall through.
    struct ApplicationCensus<Application: OverviewApplicationOwner> {
        private let byPID: [Int32: [Application]]

        init(applications: () -> [Application]) {
            byPID = Dictionary(grouping: applications(), by: \.processIdentifier)
        }

        /// A bound directory already names every original owner. A positive
        /// direct lookup needs the same two live kernel reads as the full roster,
        /// but does not need to resolve every unrelated application's PID. Keep
        /// the roster recovery for the real AppKit nil-lookup failure.
        static func boundApplication(for opening: OwnerProcessRead,
                                     direct: (Int32) -> Application?,
                                     roster: () -> Self,
                                     process: (Int32) -> OwnerProcessRead = OwnerProcessRead.read) -> Application? {
            guard opening.liveBirth != nil else { return nil }
            let pid = opening.queriedPID
            if let app = direct(pid) {
                guard app.processIdentifier == pid, !app.isTerminated,
                      Reader.sameLiveOwner(opening, process(pid)), !app.isTerminated else { return nil }
                return app
            }
            return roster().application(for: opening, direct: { _ in nil }, process: process)
        }

        func application(for opening: OwnerProcessRead,
                         direct: (Int32) -> Application?,
                         process: (Int32) -> OwnerProcessRead = OwnerProcessRead.read) -> Application? {
            guard opening.liveBirth != nil else { return nil }
            let pid = opening.queriedPID
            let app: Application?
            if let matches = byPID[pid] {
                guard matches.count == 1 else { return nil }
                app = matches.first
            } else { app = direct(pid) }
            guard let app, app.processIdentifier == pid, !app.isTerminated,
                  Reader.sameLiveOwner(opening, process(pid)), !app.isTerminated else { return nil }
            return app
        }
    }

    // Values for one CG census only. The closing census starts with its own
    // AppKit roster and independent kernel incarnation reads.
    struct OwnerClassification {
        enum Kind: String { case accepted, unavailable, nonregular, missingBundle, excludedBundle }
        let kind: Kind
        let unhidden: Bool
        init(_ app: (any OverviewApplicationOwner)?, overview: Bool = true) {
            guard let app else { kind = .unavailable; unhidden = false; return }
            unhidden = overview && !app.isHidden
            let bundle = app.bundleIdentifier?.lowercased() ?? ""
            if app.activationPolicy != .regular { kind = .nonregular }
            else if bundle.isEmpty { kind = .missingBundle }
            else if bundle.hasPrefix("com.holdsnow.nearpane") || (overview && bundle.hasPrefix("org.nearpane.")) ||
                ["com.apple.dock", "com.apple.windowmanager", "com.apple.loginwindow"].contains(bundle) { kind = .excludedBundle }
            else { kind = .accepted }
        }
    }

    struct MissingOwnerRead: Encodable {
        let pid: Int32, firstWindow: UInt32, opening: OwnerProcessRead
        var beforeRetry: OwnerProcessRead?
        var workspaceObjectCount: Int?
        var confirmationCall: String?
        var confirmingObjectCount: Int?
        var confirmingObjectPID: Int32?
        var confirmingObjectTerminated: Bool?
        var equalsWorkspaceObject: Bool?
        var equalsOpeningObject: Bool?
        var closing: OwnerProcessRead?
        var classification: String?
    }

    nonisolated static func sameLiveOwner(_ initial: OwnerProcessRead, _ next: OwnerProcessRead) -> Bool {
        initial.queriedPID == next.queriedPID && initial.liveBirth != nil && initial.liveBirth == next.liveBirth
    }

    /// Recover only the sole previously accepted owner whose exact receivers
    /// disappeared from the closing classification. Unavailable bystanders do
    /// not enter this repair and cannot supply an owner or a window.
    static func singleClosingOwner(_ missing: [MissingOwnerRead], rows: [Int32: [UInt32]], opening: List?, partial: List) -> Int32? {
        guard let opening, !opening.limited, !partial.limited,
              opening.backgroundCollectionComplete, partial.backgroundCollectionComplete,
              let before = opening.census, let after = partial.census,
              after.ownersUnavailable > 0, before.ownersMissingBundle == 0, after.ownersMissingBundle == 0,
              before.ownersAccepted == after.ownersAccepted + 1,
              Set(opening.windows.map(\.windowID)).count == opening.windows.count else { return nil }
        let acceptedPIDs = Set(opening.windows.map { $0.process.pid })
        let candidates = missing.filter { acceptedPIDs.contains($0.pid) }
        guard candidates.count == 1, let owner = candidates.first, owner.opening.queriedPID == owner.pid,
              let birth = owner.opening.liveBirth, let receivers = rows[owner.pid],
              receivers.contains(owner.firstWindow), !receivers.isEmpty,
              Set(receivers).count == receivers.count else { return nil }
        let original = opening.windows.filter { $0.process.pid == owner.pid }
        guard original.allSatisfy({ $0.process.launchEpochMicroseconds == birth }),
              Set(original.map(\.windowID)) == Set(receivers),
              original.count + partial.windows.count == opening.windows.count else { return nil }
        let originalOwners = Dictionary(uniqueKeysWithValues: opening.windows.map { ($0.windowID, $0.process) })
        guard partial.windows.allSatisfy({ window in
            window.process.pid != owner.pid && window.process.hasLifecycleEvidence && originalOwners[window.windowID] == window.process
        }) else { return nil }
        return owner.pid
    }

    /// A Workspace array is run-loop cached. A matching array object alone
    /// cannot repair a nil direct lookup. Query the application's bundle roster
    /// independently, match its unique PID and instance, and bracket both
    /// with the original kernel incarnation. A fresh direct lookup can only
    /// supply a nonregular exclusion if a bundle roster is unavailable.
    static func resolveMissingOwners(_ missing: inout [MissingOwnerRead], deadline: Double, original: (any OverviewApplicationOwner)? = nil,
                                     applications: () -> [any OverviewApplicationOwner] = { NSWorkspace.shared.runningApplications },
                                     byBundle: (String) -> [any OverviewApplicationOwner] = { NSRunningApplication.runningApplications(withBundleIdentifier: $0) },
                                     direct: (Int32) -> (any OverviewApplicationOwner)? = { NSRunningApplication(processIdentifier: $0) },
                                     process: (Int32) -> OwnerProcessRead = OwnerProcessRead.read,
                                     now: () -> Double = { ProcessInfo.processInfo.systemUptime }) -> [Int32: OwnerClassification]? {
        guard !missing.isEmpty, now() < deadline else { return nil }
        // Every missing original in this repair must be positively reidentified.
        var live = true
        for index in missing.indices {
            guard now() < deadline else { return nil }
            let read = process(missing[index].pid)
            missing[index].beforeRetry = read
            live = live && sameLiveOwner(missing[index].opening, read)
        }
        guard live, now() < deadline else { return nil }
        let roster = Dictionary(grouping: applications(), by: \.processIdentifier)
        var resolved = [Int32: OwnerClassification]()
        var bundles = [String: [any OverviewApplicationOwner]]()
        for index in missing.indices {
            guard now() < deadline else { return nil }
            let pid = missing[index].pid, candidates = roster[pid] ?? []
            missing[index].workspaceObjectCount = candidates.count
            guard candidates.count <= 1, candidates.first?.isTerminated != true else { return nil }
            let candidate = candidates.first
            let app: (any OverviewApplicationOwner)?
            if let bundle = candidate?.bundleIdentifier, !bundle.isEmpty {
                missing[index].confirmationCall = "runningApplications(withBundleIdentifier:)"
                let members = bundles[bundle] ?? byBundle(bundle)
                bundles[bundle] = members
                let matches = members.filter { $0.processIdentifier == pid && $0.bundleIdentifier == bundle }
                missing[index].confirmingObjectCount = matches.count
                app = matches.count == 1 ? matches[0] : nil
            } else {
                guard candidate?.activationPolicy != .regular else { return nil }
                missing[index].confirmationCall = "NSRunningApplication(processIdentifier:)"
                app = direct(pid)
                missing[index].confirmingObjectCount = app == nil ? 0 : 1
            }
            let end = process(pid)
            missing[index].confirmingObjectPID = app?.processIdentifier
            missing[index].confirmingObjectTerminated = app?.isTerminated
            if let app, let candidate { missing[index].equalsWorkspaceObject = app.isEqual(candidate) }
            missing[index].closing = end
            guard let app, app.processIdentifier == pid, !app.isTerminated,
                  sameLiveOwner(missing[index].opening, end) else { return nil }
            if let original {
                missing[index].equalsOpeningObject = app.isEqual(original)
                guard app.isEqual(original), original.processIdentifier == pid, !original.isTerminated,
                      original.activationPolicy == .regular, app.bundleIdentifier == original.bundleIdentifier else { return nil }
            }
            if let candidate {
                guard app.isEqual(candidate), !candidate.isTerminated, app.isHidden == candidate.isHidden,
                      app.activationPolicy == candidate.activationPolicy else { return nil }
            } else if app.activationPolicy == .regular {
                // A missing roster object cannot admit a regular application.
                return nil
            }
            let identity = OwnerClassification(app)
            missing[index].classification = identity.kind.rawValue
            resolved[pid] = identity
        }
        return resolved.count == missing.count && now() <= deadline ? resolved : nil
    }

    func traceMissingOwners(_ rows: [MissingOwnerRead], boundary: String, retried: Bool, resolved: Bool) {
        struct Trace: Encodable {
            let event = "desktopOverviewOwnerLookupLoss"
            let initialCall: String
            let initialResult = "noUniqueLiveApplication"
            let systemErrorAvailableFromAppKit = false
            let readSession: UUID, requestRevision: UInt64, boundary: String
            let checkedMissingPIDs: Int, truncated: Bool, retryEligible: Bool, recoveredWholeCohort: Bool
            let originalOwners: [MissingOwnerRead]
        }
        let trace = Trace(initialCall: request.boundWindows == nil
                            ? "NSWorkspace.runningApplications; direct PID lookup only for absent entries"
                            : "bound direct PID lookup; unique live roster recovery after nil",
                          readSession: request.session, requestRevision: request.revision, boundary: boundary,
                          checkedMissingPIDs: rows.count, truncated: rows.count > 128, retryEligible: retried,
                          recoveredWholeCohort: resolved, originalOwners: Array(rows.prefix(128)))
        if var bytes = try? JSONEncoder().encode(trace) {
            bytes.append(0x0a)
            try? FileHandle.standardError.write(contentsOf: bytes)
        }
    }
}
