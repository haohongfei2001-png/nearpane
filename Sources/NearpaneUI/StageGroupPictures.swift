import SwiftUI
import NearpaneCore
import NearpaneOrdinaryWindowRuntime

/// Read-only AX identity for an already displayed ordinary window. This object has no action methods.
@MainActor final class StagePictureOriginal {
    private let key: DesktopWindowKey, element: AXUIElement
    private let forCard: Bool
    private var verifiedAppearance: UUID?
    private static func exact(_ key: DesktopWindowKey, forCard: Bool) -> AXUIElement? {
        guard AXIsProcessTrusted(), let list = try? windows(key.pid) else { return nil }
        let same = list.filter { number($0) == key.number }
        guard same.count == 1, let w = same.first else { return nil }
        func value(_ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(w,name as CFString,&value) == .success ? value : nil
        }
        guard value(kAXRoleAttribute) as? String == kAXWindowRole else { return nil }
        if !forCard {
            guard value(kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                  value("AXFullScreen") as? Bool == false, value(kAXModalAttribute) as? Bool == false else { return nil }
        }
        return w
    }
    init?(_ key: DesktopWindowKey, forCard: Bool = false) {
        guard let w = Self.exact(key, forCard: forCard) else { return nil }
        self.forCard = forCard
        self.key = key; element = w
    }
    func matches(_ now: DesktopWindowKey) -> Bool {
        now == key && Self.exact(now, forCard: forCard).map { CFEqual(element,$0) } == true
    }

    /// Only a fresh appearance can bridge a gap in the roster. The caller checks
    /// current sharing and process ownership independently on every image lookup.
    func matches(_ key: DesktopWindowKey, appearance: UUID, ownerUnchanged: () -> Bool) -> Bool {
        guard self.key == key else { return false }
        if verifiedAppearance == appearance { return true }
        guard ownerUnchanged(), matches(key) else { return false }
        verifiedAppearance = appearance
        return true
    }
}

/// Metadata for one pre-departure layout. Pixels live only in the shared, bounded gallery.
struct StageGroupDeparture: Equatable {
    struct Member: Identifiable, Equatable {
        let id: UUID, before: StageWindowState, appearance: UUID, layout: SurfaceRect, rank: Int
        var key: DesktopWindowKey { .init(pid: before.window.pid, birth: before.window.birth, number: before.window.number) }
    }
    let id, group, generation, session: UUID
    let scope: StageGroupScope, nativeID: UInt64, topology: String, area: SurfaceRect
    let members: [Member]
    func sameLayout(as other: Self) -> Bool {
        group == other.group && generation == other.generation && session == other.session && scope == other.scope &&
            nativeID == other.nativeID && topology == other.topology && area == other.area && members == other.members
    }
    struct Stamp: Equatable {
        let departure, group, generation, member, originalLifetime: UUID
    }
    func stamp(for member: Member) -> Stamp {
        .init(departure:id,group:group,generation:generation,member:member.id,originalLifetime:member.before.lifetime)
    }

    /// These are historical pixels, not a preview of the next restore plan.
    /// The caller already verified each hidden claim; only the same originals
    /// and their actual captured geometry may keep this picture and its hit map.
    @MainActor func matchesHeldMembers(in current: StageGroupDirectory.Group, parked: Set<UUID>,
                                      state: @MainActor (NativeSpaceWindow) -> StageWindowState?) -> Bool {
        guard current.id == group, Set(members.map(\.id)) == parked else { return false }
        return members.allSatisfy { member in
            guard current.members.contains(where: { $0.id == member.id && $0.windowHint == member.before.window }),
                  let observed = state(member.before.window) else { return false }
            return observed.window == member.before.window && observed.lifetime == member.before.lifetime &&
                observed.frame == member.before.frame
        }
    }

    struct Selection: Equatable {
        let departure: UUID, member: Stamp?
    }
    func previewGeometry(in size: CGSize) -> SpacePreviewGeometry {
        SpacePreviewGeometry(contentFrames: members.map(\.before.frame), size: size)
    }

    func selection(at point: CGPoint, in size: CGSize,
                   hasImage: (UUID) -> Bool) -> Selection? {
        guard CGRect(origin: .zero, size: size).contains(point) else { return nil }
        let geometry = previewGeometry(in: size)
        guard geometry.scale > 0 else { return nil }
        for member in members.reversed() {
            if geometry.project(member.before.frame)?.contains(point) == true {
                return hasImage(member.id) ? Selection(departure: id, member: stamp(for: member)) : nil
            }
        }
        return Selection(departure: id, member: nil)
    }

    func parkedMember(_ stamp: Stamp, in sample: StageWindowSample) -> (Member, StageWindowState)? {
        guard sample.scope == scope, sample.generation == generation, sample.nativeID == nativeID,
              let member = members.first(where: { $0.id == stamp.member }), self.stamp(for: member) == stamp,
              let state = sample.windows[member.before.window], state.window == member.before.window,
              state.lifetime == member.before.lifetime else { return nil }
        switch state.visibility {
        case .parked:
            guard state.hiddenSpaceID == nil else { return nil }
        case .stageSpace:
            guard let hidden = state.hiddenSpaceID, hidden > 0, hidden != nativeID else { return nil }
        default: return nil
        }
        return (member, state)
    }

    func matches(_ snapshot: DesktopSnapshot) -> Bool {
        let home = snapshot.scopes.filter { UUID(uuidString: $0.displayID) == scope.display }.flatMap(\.records).filter(\.isCurrent)
        return snapshot.sessionID == session && snapshot.topologyFingerprint == topology && snapshot.native?.stageManagerEnabled == false &&
            snapshot.topologyConsistent && home.count == 1 && home[0].fullscreenUUID == nil &&
            home[0].ordinaryUUID == scope.nativeSpace && UInt64(home[0].id) == nativeID
    }

    /// An observed sidebar picture must still belong to the same ordinary native desktop.
    func containsOriginal(_ member: Member, in snapshot: DesktopSnapshot, appearance: UUID?) -> Bool {
        let original = NativeSpaceWindow(pid: member.key.pid, birth: member.key.birth, number: member.key.number)
        guard matches(snapshot), snapshot.native?.catalogComplete == true ||
                snapshot.native?.confirmsBoundWindows([original]) == true,
              appearance == nil || appearance == member.appearance else { return false }
        let rows = snapshot.windows.filter { $0.metadata?.number == member.key.number }
        guard rows.count == 1, let row = rows.first else { return false }
        return DesktopWindowKey(row) == member.key && row.metadata?.fullScreen != true &&
            UUID(uuidString: row.displayID) == scope.display && row.membership == .known(recordIDs: [String(nativeID)])
    }

    static func observed(_ group: StageGroupDirectory.Group, scope: StageGroupScope, area: SurfaceRect,
                         opening: DesktopSnapshot, closing: DesktopSnapshot, earlierLifetimes: [DesktopWindowKey:UUID], lifetimes: [DesktopWindowKey:UUID],
                         earlierAppearances: [DesktopWindowKey:UUID], appearances: [DesktopWindowKey:UUID]) -> Self? {
        let home = closing.scopes.filter { UUID(uuidString:$0.displayID) == scope.display }.flatMap(\.records).filter(\.isCurrent)
        guard home.count == 1, home[0].ordinaryUUID == scope.nativeSpace, let native = UInt64(home[0].id),
              closing.native?.catalogComplete == true, opening.native?.catalogComplete == true else { return nil }
        var bindings = [NativeSpaceWindow:UUID]()
        func sample(_ inventory: DesktopSnapshot) -> StageWindowSample? {
            var found = [NativeSpaceWindow:StageWindowState]()
            for m in group.members {
                let id = m.windowHint, key = DesktopWindowKey(pid:id.pid,birth:id.birth,number:id.number)
                guard let life = lifetimes[key], life == earlierLifetimes[key],
                      let appeared = appearances[key], appeared == earlierAppearances[key],
                      let row = inventory.windows.first(where:{ DesktopWindowKey($0) == key }),
                      let target = DesktopWindowTarget.preview(row,in:inventory), target.publiclyVisible,
                      row.metadata?.overviewOrdinaryRole == true, row.metadata?.hasCatalogGeometry == true,
                      row.metadata?.catalogLogicalFrame.map({ $0 == target.frame }) != false else { return nil }
                bindings[id] = life
                found[id] = .init(window:id,lifetime:life,frame:target.frame,visibility:.visible)
            }
            return .init(scope:scope,generation:inventory.sessionID,sequence:inventory.revision,workArea:area,
                         windows:found,focus:nil,nativeID:native)
        }
        guard let a = sample(opening), let b = sample(closing) else { return nil }
        return read(group:group,first:a,second:b,opening:opening,closing:closing,appearances:appearances,authorized:bindings)
    }

    static func read(group: StageGroupDirectory.Group, first: StageWindowSample, second: StageWindowSample,
                     opening: DesktopSnapshot, closing: DesktopSnapshot, appearances: [DesktopWindowKey: UUID],
                     authorized: [NativeSpaceWindow: UUID]) -> Self? {
        guard first.scope == second.scope, first.generation == second.generation, first.sequence < second.sequence,
              first.nativeID == second.nativeID, first.workArea == second.workArea else { return nil }
        return capture(group: group, sample: second, previous: first, opening: opening, closing: closing,
                       appearances: appearances, authorized: authorized)
    }

    /// The completed witness already brackets each original AX receiver with two
    /// real directories. This display-only proof also requires both directory
    /// frames to equal that physical state; it creates no second window sample.
    static func read(group: StageGroupDirectory.Group, observed: StageWindowSample,
                     opening: DesktopSnapshot, closing: DesktopSnapshot, appearances: [DesktopWindowKey: UUID],
                     authorized: [NativeSpaceWindow: UUID]) -> Self? {
        capture(group: group, sample: observed, previous: nil, opening: opening, closing: closing,
                appearances: appearances, authorized: authorized)
    }

    private static func capture(group: StageGroupDirectory.Group, sample: StageWindowSample, previous: StageWindowSample?,
                                opening: DesktopSnapshot, closing: DesktopSnapshot,
                                appearances: [DesktopWindowKey: UUID], authorized: [NativeSpaceWindow: UUID]) -> Self? {
        guard !group.members.isEmpty, group.nativeSpace == sample.scope.nativeSpace, group.needsReorganization != true,
              let native = sample.nativeID, native > 0,
              opening.sessionID == closing.sessionID, opening.revision < closing.revision,
              opening.topologyFingerprint == closing.topologyFingerprint,
              opening.displays == closing.displays, opening.separateSpaces == closing.separateSpaces else { return nil }
        func rank(_ key: DesktopWindowKey, state: StageWindowState, in inventory: DesktopSnapshot) -> Int? {
            let rows = inventory.windows.filter { $0.metadata?.number == key.number }
            guard rows.count == 1, let row = rows.first, UUID(uuidString: row.displayID) == sample.scope.display,
                  DesktopWindowKey(row) == key, row.membership == .known(recordIDs:[String(native)]),
                  row.metadata?.isOnscreen == true, let z = row.metadata?.frontToBack, z >= 0 else { return nil }
            if previous == nil {
                guard row.metadata?.globalFrame == state.frame, row.metadata?.minimized != true,
                      row.metadata?.fullScreen != true else { return nil }
            }
            return z
        }
        var ordered = [Member]()
        var openingOrder = [(id: UUID, rank: Int)]()
        for m in group.members {
            let id = m.windowHint, key = DesktopWindowKey(pid:id.pid,birth:id.birth,number:id.number)
            guard let state = sample.windows[id], state.window == id,
                  previous.map({ $0.windows[id] == state }) != false,
                  state.hiddenSpaceID == nil, authorized[id] == state.lifetime else { return nil }
            if state.visibility == .minimized {
                for inventory in [opening, closing] {
                    let rows = inventory.windows.filter { $0.metadata?.number == key.number }
                    guard rows.count == 1, let row = rows.first, DesktopWindowKey(row) == key,
                          row.metadata?.minimized == true, row.metadata?.isOnscreen == false,
                          UUID(uuidString: row.displayID) == sample.scope.display,
                          row.membership == .known(recordIDs:[String(native)]) else { return nil }
                }
                continue
            }
            guard state.visibility == .visible,
                  let appearance = appearances[key], let layout = StageGroupWindow.relativeFrame(state.frame, in: sample.workArea),
                  let z = rank(key, state: state, in: closing), let earlier = rank(key, state: state, in: opening),
                  previous == nil || z == earlier else { return nil }
            openingOrder.append((m.id, earlier))
            ordered.append(.init(id:m.id,before:state,appearance:appearance,layout:layout,rank:z))
        }
        guard !ordered.isEmpty, Set(ordered.map(\.rank)).count == ordered.count,
              Set(openingOrder.map(\.rank)).count == ordered.count,
              openingOrder.sorted(by: { $0.rank > $1.rank }).map(\.id) == ordered.sorted(by: { $0.rank > $1.rank }).map(\.id)
        else { return nil }
        let result = Self(id:UUID(),group:group.id,generation:sample.generation,session:closing.sessionID,
            scope:sample.scope,nativeID:native,topology:closing.topologyFingerprint,area:sample.workArea,
            members:ordered.sorted { $0.rank > $1.rank })
        return result.matches(opening) && result.matches(closing) ? result : nil
    }
}

struct ObservedPictureGroups {
    let scope: StageGroupScope, area: SurfaceRect, groups: [StageGroupDirectory.Group]
    let visible: Set<UUID>, lifetimes: [DesktopWindowKey:UUID]
}

/// A concrete button label keeps per-member rendering independent of the map's
/// conditional view builder and its optional historical-selection closure.
private struct StageGroupHistoryMemberTile: View {
    let image: CGImage?
    let frame: StageGroupMiniatureFrame
    let action: (() -> Void)?
    let label: String
    let identifier: String

    private struct Pixels: View {
        let image: CGImage?
        let frame: StageGroupMiniatureFrame

        var body: some View {
            // Clip the button label itself; clipping only the outer map leaves
            // a partially offscreen member's AX bounds outside its card.
            SpaceWindowPixels(image: image)
                .frame(width: frame.original.width, height: frame.original.height)
                .offset(x: frame.pictureInVisibleFrame.x, y: frame.pictureInVisibleFrame.y)
                .frame(width: frame.visible.width, height: frame.visible.height, alignment: .topLeading)
                .clipped()
                .contentShape(Rectangle())
        }
    }

    private var pixels: Pixels { Pixels(image: image, frame: frame) }

    private func button(action: @escaping () -> Void) -> some View {
        let control: Button<Pixels> = Button(action: action, label: { pixels })
        return control
            .buttonStyle(PlainButtonStyle())
            .accessibilityLabel(Text(label))
            .accessibilityIdentifier(identifier)
    }

    var body: some View {
        Group {
            if let action {
                button(action: action)
            } else {
                pixels.accessibilityHidden(true)
            }
        }
        .offset(x: frame.visible.x, y: frame.visible.y)
    }
}

/// Front members draw last. A missing picture keeps its own opaque outline over windows behind it.
struct StageGroupHistoryPicture: View {
    let departure: StageGroupDeparture
    let images: [UUID: CGImage]
    var select: ((StageGroupDeparture.Stamp?) -> Void)? = nil
    var displayFrame: SurfaceRect? = nil
    private var aspectRatio: Double {
        let canvas = displayFrame ?? departure.area
        return canvas.width / max(1, canvas.height)
    }

    func memberFrame(_ member: StageGroupDeparture.Member, in size: CGSize) -> StageGroupMiniatureFrame? {
        let projection = departure.previewGeometry(in: size)
        guard let original = projection.project(member.before.frame) else { return nil }
        return StageGroupMiniatureFrame(
            original: .init(x: Double(original.minX), y: Double(original.minY),
                            width: Double(original.width), height: Double(original.height)),
            canvas: .init(width: Double(size.width), height: Double(size.height)))
    }

    private func memberTile(_ member: StageGroupDeparture.Member, index: Int, size: CGSize) -> StageGroupHistoryMemberTile? {
        guard let frame = memberFrame(member, in: size) else { return nil }
        let image: CGImage? = images[member.id]
        let action: (() -> Void)?
        if let select, image != nil {
            let stamp: StageGroupDeparture.Stamp = departure.stamp(for: member)
            action = { select(stamp) }
        } else {
            action = nil
        }
        let label: String = "恢复组合并聚焦第 \(index + 1) 扇窗口"
        let identifier: String = "held-window:" + member.id.uuidString
        return StageGroupHistoryMemberTile(image: image, frame: frame, action: action, label: label, identifier: identifier)
    }

    private func mapContent(size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(departure.members.enumerated()), id: \.element.id) { index, member in
                if let tile = memberTile(member, index: index, size: size) { tile }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .overlay {
            if let select {
                DesktopMapWindowSelection(target: { point in
                    departure.selection(at: point, in: size) { images[$0] != nil }
                }, select: { select($0.member) }).accessibilityHidden(true)
            }
        }
    }

    var body: some View {
        GeometryReader { geometry in mapContent(size: geometry.size) }
            .aspectRatio(aspectRatio, contentMode: .fit)
            .clipped()
    }
}
