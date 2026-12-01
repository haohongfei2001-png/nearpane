import CoreFoundation
import Foundation
import WindowGeometryCore

public extension SurfaceRect {
    var geometry: Rect { Rect(x, y, width, height) }
    init(_ rect: Rect) { self.init(x: rect.x, y: rect.y, width: rect.width, height: rect.height) }
}

/// The preference describes this login's configuration, not the presentation of a particular window.
public enum StageManagerPreference {
    /// An unset preference is the factory-off state. An unreadable stored type
    /// cannot safely give a second switcher ownership of the display.
    public static var ownsWindowDispatch: Bool {
        read() != false
    }

    static func read(effective: () -> CFPropertyList?, confirmsUnset: () -> Bool) -> Bool? {
        if let value = effective() {
            return CFGetTypeID(value) == CFBooleanGetTypeID() ? value as? Bool : nil
        }
        // The setting can appear while the two host domains are being read.
        guard confirmsUnset(), effective() == nil else { return nil }
        return false
    }

    public static func read() -> Bool? {
        let domain = "com.apple.WindowManager" as CFString, key = "GloballyEnabled" as CFString
        return read(effective: { CFPreferencesCopyAppValue(key, domain) }, confirmsUnset: {
            guard !CFPreferencesAppValueIsForced(key, domain) else { return false }
            let requested = [key] as CFArray
            return [kCFPreferencesCurrentHost, kCFPreferencesAnyHost].allSatisfy { host in
                CFDictionaryGetCount(CFPreferencesCopyMultiple(requested, domain, kCFPreferencesCurrentUser, host)) == 0
            }
        })
    }
}

public enum DesktopReadPopulation: String, Codable, Sendable { case workWindows, markedFixture }
public enum SpaceReadStatus: String, Codable, Sendable { case disabled, unsupportedBuild, unavailable, unstable, observed }
public enum AXReadStatus: String, Codable, Sendable { case available, denied, partial }

public struct ObservedWindowMetadata: Codable, Equatable, Sendable {
    public let number: UInt32
    public let pid: Int32
    public let launchMicroseconds: UInt64?
    public let element: UUID?
    public let globalFrame: SurfaceRect
    public let axFrame: SurfaceRect?
    /// Returned by the unique, twice-read standard AX window. May be absent in an older sample.
    public let axStandardWindowNumber: UInt32?
    /// Presentation only: this otherwise unmatched CG surface is the exact,
    /// twice-read AXToolbar of this native-fullscreen window. It gains no AX
    /// window identity, Space witness, focus target or management capability.
    public package(set) var fullscreenToolbarOwner: ManagedWindowID?
    public let isOnscreen: Bool?
    /// Two public AppKit current-Space reads around the CG/AX sample. Absent in older snapshots.
    public let onActiveDesktop: Bool?
    /// The overview reader twice matched this window's membership to this display's
    /// current ordinary Space. WindowServer may present it outside the active stage.
    public let overviewSpaceID: String?
    /// Display-only evidence. Both forward and reverse WindowServer membership reads agreed on this active fullscreen Space.
    public let activeFullscreenSpaceID: String?
    /// True only for this exact owner and window in the current system tile manager. Nil when its data was unavailable.
    public let matchesNativeTile: Bool?
    /// Repeated CG frame and usable display intersection in the fast inventory. A
    /// stage-strip presentation or changing frame has membership but no map geometry.
    public let hasCatalogGeometry: Bool?
    /// Stable logical rectangle, independent of the compositor's current presentation.
    /// Only the roster uses it. Selection, management and recovery retain their separate evidence.
    public let catalogLogicalFrame: SurfaceRect?
    /// Public ordering, owner visibility and (when available) exact AX window classification.
    /// Membership alone also includes minimized, hidden and ordered-out surfaces.
    public package(set) var overviewIsPresented: Bool?
    /// Exact-number AX role classification for the overview reader. Nil means no role evidence.
    public package(set) var overviewOrdinaryRole: Bool?
    public var presentation: WindowPresentationGeometry {
        .init(cg: globalFrame.geometry, ax: axFrame?.geometry, onScreen: isOnscreen)
    }
    public let frontToBack: Int
    public package(set) var minimized, fullScreen: Bool?
    public init(number: UInt32, pid: Int32, launchMicroseconds: UInt64?, element: UUID?, globalFrame: SurfaceRect,
                frontToBack: Int, minimized: Bool?, fullScreen: Bool?, axFrame: SurfaceRect? = nil, isOnscreen: Bool? = nil,
                axStandardWindowNumber: UInt32? = nil, onActiveDesktop: Bool? = nil, overviewSpaceID: String? = nil, hasCatalogGeometry: Bool? = nil,
                catalogLogicalFrame: SurfaceRect? = nil, overviewIsPresented: Bool? = nil, overviewOrdinaryRole: Bool? = nil,
                activeFullscreenSpaceID: String? = nil, matchesNativeTile: Bool? = nil,
                fullscreenToolbarOwner: ManagedWindowID? = nil) {
        self.fullscreenToolbarOwner = fullscreenToolbarOwner
        self.activeFullscreenSpaceID = activeFullscreenSpaceID
        self.matchesNativeTile = matchesNativeTile
        self.overviewOrdinaryRole = overviewOrdinaryRole
        self.overviewIsPresented = overviewIsPresented
        self.hasCatalogGeometry = hasCatalogGeometry
        self.catalogLogicalFrame = catalogLogicalFrame
        self.onActiveDesktop = onActiveDesktop
        self.overviewSpaceID = overviewSpaceID
        self.number = number; self.pid = pid; self.launchMicroseconds = launchMicroseconds; self.element = element
        self.globalFrame = globalFrame; self.frontToBack = frontToBack; self.minimized = minimized; self.fullScreen = fullScreen
        self.axFrame = axFrame; self.isOnscreen = isOnscreen; self.axStandardWindowNumber = axStandardWindowNumber
    }
}

public extension WindowObservation {
    /// Read-only admission to look up this exact number on demand. A successful lookup is not an action.
    /// A busy application may have missed the reader's shared AX time budget.
    var canRequestCurrentDesktopFocus: Bool {
        guard let m = metadata, m.activeFullscreenSpaceID == nil, m.onActiveDesktop == true, m.isOnscreen == true, m.pid > 0,
              (m.launchMicroseconds ?? 0) > 0, m.number > 0, m.minimized != true, m.fullScreen != true,
              confidence != .ambiguous, confidence != .synthetic else { return false }
        if canWitnessCurrentSpace { return true }
        return confidence == .unknown && m.axFrame == nil && m.element == nil && m.axStandardWindowNumber == nil
    }

    /// Membership and active-Space visibility are checked separately by the reader.
    var canWitnessCurrentSpace: Bool {
        guard confidence == .geometryOnly || confidence == .corroboratedMetadata,
              let m = metadata, m.activeFullscreenSpaceID == nil, m.number > 0, m.axStandardWindowNumber == m.number,
              m.pid > 0, (m.launchMicroseconds ?? 0) > 0, m.element != nil else { return false }
        return m.presentation == .confirmed && m.fullScreen == false && m.minimized == false
    }
}

public enum ActiveSpaceWitness: String, Codable, Sendable { case ownedWindow, appKitActiveList }

/// Identifies the independent public AppKit observation used to attest the current record.
public struct ActiveSpaceAnchor: Equatable, Codable, Sendable {
    public let number: UInt32
    public let displayID: String
    public let globalFrame: SurfaceRect
    public let witness: ActiveSpaceWitness
    public init(number: UInt32, displayID: String, globalFrame: SurfaceRect, witness: ActiveSpaceWitness = .ownedWindow) {
        self.number = number; self.displayID = displayID; self.globalFrame = globalFrame; self.witness = witness
    }
}

public struct ObservedSpaceRow: Equatable, Codable, Sendable {
    public let displayID, scopeID, recordID: String
    public let anchor: ActiveSpaceAnchor
    public init(displayID: String, scopeID: String, recordID: String, anchor: ActiveSpaceAnchor) {
        self.displayID = displayID; self.scopeID = scopeID; self.recordID = recordID; self.anchor = anchor
    }
}

public struct DesktopReadRequest: Codable, Sendable {
    public let version: Int
    public let session: UUID
    public let revision: UInt64
    public let parentPID: Int32
    /// nil samples ordinary work windows. A non-nil allowlist admits only these windows of parentPID.
    public let fixtureWindows: [UInt32]?
    public let anchors: [ActiveSpaceAnchor]
    public let experimentalSpaces: Bool
    public let sidebarAuditWindows: [NativeSpaceWindow]?
    /// Exact Host-owned auxiliary tool panels. Only presentation completeness may
    /// exclude these numbers after independently matching their owner and level.
    public let presentationToolWindows: [UInt32]?
    public init(session: UUID, revision: UInt64, parentPID: Int32, fixtureWindows: [UInt32]?,
                anchors: [ActiveSpaceAnchor], experimentalSpaces: Bool, sidebarAuditWindows: [NativeSpaceWindow]? = nil,
                presentationToolWindows: [UInt32]? = nil) {
        self.sidebarAuditWindows = sidebarAuditWindows
        self.presentationToolWindows = presentationToolWindows
        version = 1; self.session = session; self.revision = revision; self.parentPID = parentPID
        self.fixtureWindows = fixtureWindows; self.anchors = anchors; self.experimentalSpaces = experimentalSpaces
    }
}

public struct SidebarWindowReaderProof: Equatable, Codable, Sendable {
    public let window: NativeSpaceWindow
    public var flags: [String: Bool]
    public init(_ window: NativeSpaceWindow, flags: [String: Bool]) { self.window = window; self.flags = flags }
}

#if DEBUG
/// Diagnostic metadata only. No classifier or management admission consumes it.
/// At most twelve relevant public surfaces; never titles, paths or screen pixels.
public struct EmptyDesktopReadDiagnostic: Equatable, Codable, Sendable {
    public struct Surface: Equatable, Codable, Sendable {
        public let read, reason: String
        public let displayID: String?
        public let index: Int
        public let number: UInt32?
        public let pid: Int32?
        public let layer: Int?
        public let alpha: Double?
        public let frame: SurfaceRect?
        public let sharing: Int?
        public init(read: String, reason: String, displayID: String? = nil, index: Int,
                    number: UInt32?, pid: Int32?, layer: Int?, alpha: Double?, frame: SurfaceRect?, sharing: Int? = nil) {
            self.read = read; self.reason = reason; self.displayID = displayID; self.index = index
            self.number = number; self.pid = pid; self.layer = layer; self.alpha = alpha; self.frame = frame
            self.sharing = sharing
        }
    }
    public var reasons: [String: String] = [:]
    public private(set) var surfaces: [Surface] = []
    public private(set) var truncated = false
    public init() {}
    public mutating func append(_ surface: Surface) {
        if surfaces.count < 12 { surfaces.append(surface) } else { truncated = true }
    }
}
#endif

public struct DesktopReadEvidence: Equatable, Codable, Sendable {
    #if DEBUG
    public var emptyDesktopDiagnostic: EmptyDesktopReadDiagnostic? = nil
    #endif
    public var sidebarWindowAudit: [SidebarWindowReaderProof]? = nil
    /// Bounded reason codes for an incomplete roster; never window titles or contents.
    public var catalogIssues: [String]? = nil
    /// Two complete public on-screen lists found no work window on these displays.
    /// Missing in old messages means no evidence. This cannot name or authorize a Space.
    public var emptyDesktopDisplayIDs: [String]? = nil
    public let population: DesktopReadPopulation
    public package(set) var accessibility: AXReadStatus
    public var spaces: SpaceReadStatus
    public var rows: [ObservedSpaceRow]
    /// Read-only system preference, independent of any individual window's presentation.
    public let stageManagerEnabled: Bool?
    /// Completeness of the regular-app, layer-zero window inventory, including background desktops.
    public let catalogComplete: Bool?
    public let windowLimitReached: Bool
    public let beganUptime, endedUptime: Double

    public init(population: DesktopReadPopulation, accessibility: AXReadStatus, spaces: SpaceReadStatus,
                rows: [ObservedSpaceRow], windowLimitReached: Bool, beganUptime: Double, endedUptime: Double, stageManagerEnabled: Bool? = nil,
                catalogComplete: Bool? = nil, emptyDesktopDisplayIDs: [String]? = nil) {
        self.emptyDesktopDisplayIDs = emptyDesktopDisplayIDs
        self.catalogComplete = catalogComplete
        self.stageManagerEnabled = stageManagerEnabled
        self.population = population; self.accessibility = accessibility; self.spaces = spaces; self.rows = rows
        self.windowLimitReached = windowLimitReached; self.beganUptime = beganUptime; self.endedUptime = endedUptime
    }

    func validates(_ snapshot: DesktopSnapshot) -> Bool {
        guard snapshot.source == "macos-window-server", snapshot.capabilities.observation == .readOnly,
              beganUptime.isFinite, endedUptime.isFinite, beganUptime >= 0, endedUptime >= beganUptime,
              snapshot.displays.allSatisfy({ d in
                  guard let usable = d.usable?.geometry, usable.isValid else { return false }
                  return usable.intersection(Rect(0, 0, d.frame.width, d.frame.height)) == usable
              }), Set(rows.map(\.displayID)).count == rows.count, Set(rows.map(\.recordID)).count == rows.count,
              Set(snapshot.windows.compactMap { $0.metadata?.frontToBack }).count == snapshot.windows.count,
              Set(snapshot.windows.compactMap { $0.metadata?.number }).count == snapshot.windows.count,
              snapshot.userSpaceSemantics == (rows.isEmpty ? .unknown : .witnessedCurrent) else { return false }
        if spaces != .observed && (!rows.isEmpty || !snapshot.scopes.isEmpty) { return false }
        if let empty = emptyDesktopDisplayIDs, !empty.isEmpty {
            guard Set(empty).count == empty.count, population == .workWindows, catalogComplete == nil,
                  accessibility == .available, !windowLimitReached, snapshot.topologyConsistent,
                  snapshot.freshness == .fresh,
                  empty.allSatisfy({ id in
                      guard let display = snapshot.displays.first(where: { $0.id == id }),
                            !rows.contains(where: { $0.displayID == id }),
                            !snapshot.scopes.contains(where: { scope in
                                scope.displayID == id && scope.records.contains { $0.isCurrent && $0.nativeKind == .fullscreen }
                            }) else { return false }
                      return snapshot.windows.allSatisfy {
                          $0.metadata?.globalFrame.geometry.intersection(display.frame.geometry) == nil
                      }
                  }) else { return false }
        }
        if !rows.isEmpty && (!snapshot.topologyConsistent || windowLimitReached ||
            (snapshot.displays.count > 1 && snapshot.separateSpaces != true)) { return false }
        for row in rows {
            guard row.anchor.number > 0, row.displayID == row.anchor.displayID,
                  let display = snapshot.displays.first(where: { $0.id == row.displayID }),
                  display.frame.geometry.intersection(row.anchor.globalFrame.geometry) == row.anchor.globalFrame.geometry,
                  snapshot.scopes.contains(where: { scope in
                      scope.id == row.scopeID && scope.displayID == row.displayID &&
                      scope.records.contains { $0.id == row.recordID && $0.isCurrent }
                  }) else { return false }
            if row.anchor.witness == .appKitActiveList {
                guard population == .workWindows, snapshot.windows.contains(where: {
                    $0.metadata?.number == row.anchor.number && $0.metadata?.globalFrame == row.anchor.globalFrame &&
                    $0.displayID == row.displayID && $0.canWitnessCurrentSpace &&
                    $0.membership == .known(recordIDs: [row.recordID])
                }) else { return false }
            }
        }
        return snapshot.windows.allSatisfy { w in
            guard let m = w.metadata, m.number > 0, m.pid > 0, m.frontToBack >= 0, m.globalFrame.geometry.isValid,
                  w.confidence != .synthetic else { return false }
            let catalogMember: Bool
            if catalogComplete != nil, m.hasCatalogGeometry == false, case .known(let ids) = w.membership {
                catalogMember = snapshot.scopes.contains { $0.displayID == w.displayID && $0.records.contains { ids.contains($0.id) } }
            } else { catalogMember = false }
            guard let display = snapshot.displays.first(where: { $0.id == w.displayID }),
                  (m.globalFrame.geometry.intersection(display.frame.geometry) != nil || m.overviewSpaceID != nil || catalogMember ||
                    (catalogComplete != nil && m.catalogLogicalFrame?.geometry.intersection(display.frame.geometry) != nil)),
                  w.bounds == SurfaceRect(x: m.globalFrame.x - display.frame.x, y: m.globalFrame.y - display.frame.y,
                                          width: m.globalFrame.width, height: m.globalFrame.height) else { return false }
            if let ax = m.axFrame, !ax.geometry.isValid { return false }
            if let owner = m.fullscreenToolbarOwner {
                guard population == .workWindows, catalogComplete == nil,
                      snapshot.windows.contains(where: { w.isToolbarSurface(of: $0, identity: owner) })
                else { return false }
            }
            if let logical = m.catalogLogicalFrame, catalogComplete == nil || !logical.geometry.isValid { return false }
            if let id = m.activeFullscreenSpaceID {
                guard m.overviewSpaceID == nil, catalogComplete != nil, spaces == .observed,
                      (m.launchMicroseconds ?? 0) > 0, w.membership == .known(recordIDs: [id]),
                      snapshot.scopes.contains(where: { $0.displayID == w.displayID &&
                          $0.records.contains(where: { $0.isCurrent && $0.id == id && $0.nativeKind == .fullscreen }) })
                else { return false }
            } else if m.matchesNativeTile != nil { return false }
            if let id = m.overviewSpaceID {
                guard (m.launchMicroseconds ?? 0) > 0, case .known(let ids) = w.membership, ids.contains(id),
                      snapshot.scopes.contains(where: { $0.displayID == w.displayID &&
                        $0.records.contains(where: { $0.isCurrent && $0.id == id && $0.ordinaryUUID != nil }) })
                else { return false }
            }
            if w.confidence == .corroboratedMetadata && (m.element == nil || m.axFrame == nil || (m.launchMicroseconds ?? 0) == 0) { return false }
            if case let .known(ids) = w.membership {
                return spaces == .observed && !ids.isEmpty && Set(ids).count == ids.count
            }
            return true
        }
    }
}

public extension DesktopSnapshot {
    static func observed(_ request: DesktopReadRequest, from: Date, to: Date, build: String, topology: String,
                         consistent: Bool, separateSpaces: Bool, displays: [DisplayObservation],
                         scopes: [ManagedDisplayScope], windows: [WindowObservation], evidence: DesktopReadEvidence) -> Self {
        Self(revision: request.revision, sessionID: request.session, sampledFrom: from, sampledTo: to,
             source: "macos-window-server", sourceBuild: build, freshness: consistent ? .fresh : .transient,
             topologyFingerprint: topology, topologyConsistent: consistent, identityConfidence: .unknown,
             capabilities: .init(observation: .readOnly), separateSpaces: separateSpaces,
             userSpaceSemantics: evidence.rows.isEmpty ? .unknown : .witnessedCurrent,
             displays: displays, scopes: scopes, windows: windows, native: evidence)
    }

    /// A reference is meaningful only during this exact sample, including the process and AX incarnation.
    func containsObservation(_ window: WindowObservation, target: DesktopTarget, now: Date, uptime: Double) -> Bool {
        guard nativeIsFresh(now: now, uptime: uptime), target.sessionID == sessionID, target.revision == revision,
              target.runtimeID == window.id, window.confidence == .corroboratedMetadata,
              window.metadata?.presentation == .confirmed else { return false }
        return windows.first(where: { $0.id == target.runtimeID }) == window
    }

    func nativeIsFresh(now: Date, uptime: Double) -> Bool {
        guard let native, effectiveFreshness(at: now, maxAge: 12) == .fresh else { return false }
        return uptime >= native.endedUptime && uptime - native.beganUptime <= 12 &&
            native.endedUptime - native.beganUptime <= 3
    }
}
