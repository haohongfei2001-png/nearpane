import AppKit
import SwiftUI
import NearpaneCore

private typealias ViewState<T> = State<T>

/// Both the drag and its destination bind to the original card lifetimes. The drop point
/// is local to the destination card, including its neutral glass hit area.
struct SidebarPairDrop {
    let dragged, target: NativeSidebarMember
    let draggedLifetime, targetLifetime: UUID
    let draggedOnLeft: Bool

    static func left(at x: CGFloat, width: CGFloat) -> Bool? {
        guard width.isFinite, width > 0, x.isFinite, x >= 0, x <= width else { return nil }
        return x < width / 2
    }
}

struct SidebarWindowDragAndDrop: ViewModifier {
    let member: NativeSidebarMember?
    let lifetime: UUID?
    let width: CGFloat
    let feed: CurrentDesktopWindows?
    let select: () -> Void
    let place: (SidebarPairDrop) -> Void
    var prepare: () -> Void = {}
    var stack: SidebarCardPointer.StackPosition?
    var detach: (() -> Void)?

    @ViewState private var highlightedSide: Bool?

    @ViewBuilder func body(content: Content) -> some View {
        if let member, let lifetime, let feed, member.source.kind == .ordinary {
            content
                .background(SidebarCardPointer(member: member, lifetime: lifetime,
                    current: {
                        if let stack { return feed.stillGroups(member, in: stack.group, appearance: lifetime) }
                        return feed.lifetime(of: member.key) == lifetime
                    }, select: select, place: place,
                    highlight: { highlightedSide = $0 }, prepare: prepare, stack: stack, detach: detach).accessibilityHidden(true))
                .overlay(alignment: highlightedSide == true ? .leading : .trailing) { indicator }
                .accessibilityHint(member.selectionOnly ? "将这扇窗口切换到前台" : detach == nil ?
                    "拖到另一扇窗口预览的左半或右半可在本屏分屏" : "拖到另一扇预览可分屏，拖出侧栏到本屏工作区可独立成组")
        } else { content }
    }

    @ViewBuilder private var indicator: some View {
        if highlightedSide != nil {
            RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.10))
                .frame(width: width / 2).allowsHitTesting(false).accessibilityHidden(true)
        }
    }

}

/// Group and member selection retain their existing dispatch semantics.
enum StageSidebarSelection {
    case group, member

    func withoutEngine(focusMember: () -> Void) throws {
        guard self == .member else { throw StageSwitchError.unavailable }
        focusMember()
    }
}

struct StageGroupMemberChoice: Identifiable {
    let window: WindowObservation
    let member: NativeSidebarMember
    let lifetime: UUID
    let label: String
    var id: DesktopWindowKey { member.key }

    /// Number siblings in sidebar order, independently of which miniature is drawn in front.
    static func rows(_ windows: [WindowObservation], source: NativeSidebarDestination,
                     lifetime: (DesktopWindowKey) -> UUID?, name: (WindowObservation) -> String) -> [Self] {
        let rows = DesktopWindowRow.rows(windows)
        let siblings = Dictionary(grouping: rows, by: { $0.id.pid })
        return rows.compactMap { row in
            guard let appearance = lifetime(row.id), let member = NativeSidebarMember(row.window, source: source),
                  let family = siblings[row.id.pid], let index = family.firstIndex(where: { $0.id == row.id }) else { return nil }
            let suffix = family.count > 1 ? " · \(index + 1)" : ""
            return Self(window: row.window, member: member, lifetime: appearance, label: name(row.window) + suffix)
        }
    }
}

struct NativeWindowGroupCard: View {
    let destination: NativeSidebarDestination
    let display: DisplayObservation
    let feed: CurrentDesktopWindows
    let badges: [String: WindowAppBadges.Badge]
    let gallery: DesktopWindowGallery?
    let permitted: Bool
    let workArea: SurfaceRect?
    let select: (NativeSidebarMember, UUID) -> Void
    let selectGroup: (() -> Void)?
    let id: UUID
    let name: String?
    let windows: [WindowObservation]
    let snapshot: DesktopSnapshot
    let place: (SidebarPairDrop) -> Void
    let remove: (NativeSidebarMember) -> Void
    let rename: () -> Void
    let dissolve: () -> Void
    var previewSize = CGSize(width: 240, height: 142)
    var glass = PanelGlassSettings()
    var selected = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ordered = windows.sorted { ($0.metadata?.frontToBack ?? .max) < ($1.metadata?.frontToBack ?? .max) }
        let canvas: SurfaceRect? = display.frame
        let choices = StageGroupMemberChoice.rows(windows, source: destination, lifetime: feed.lifetime(of:),
                                                  name: { badges[$0.id]?.name ?? "窗口" })
        let byKey = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0) })
        let unplaced = choices.filter { projectedFrame($0.window, canvas: canvas) == nil }
        SpacePreviewCard(size: previewSize, settings: glass, selected: selected,
                         hoverEnabled: selectGroup != nil, selectBackground: selectGroup) {
            ZStack(alignment: .topLeading) {
                if let selectGroup {
                    Button(action: selectGroup) { Color.clear.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(name.map { "切换到窗口组合 " + $0 } ?? "切换到此窗口组合")
                        .accessibilityIdentifier("stage-group-select:" + id.uuidString)
                }
                GeometryReader { proxy in
                    let projection = SpacePreviewGeometry(displayFrame: display.frame, size: proxy.size)
                    ZStack(alignment: .topLeading) {
                        ForEach(DesktopWindowRow.rows(ordered).reversed()) { row in
                            let window = row.window
                            if let frame = projectedFrame(window, canvas: canvas), let rect = projection.project(frame) {
                                Group {
                                    if let choice = byKey[row.id] {
                                        miniature(choice, icon: badges[window.id]?.icon,
                                                  width: rect.width, height: rect.height)
                                    } else if feed.departingPictures != nil, let target = DesktopWindowTarget(window, in: snapshot) {
                                        WindowPanePicture(gallery: gallery, target: target, permitted: permitted,
                                                          icon: badges[window.id]?.icon, showsHistoryBadge: false)
                                            .frame(width: rect.width, height: rect.height)
                                    }
                                }
                                .offset(x: rect.minX, y: rect.minY)
                            }
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                }
                .clipped()
                if !unplaced.isEmpty {
                    HStack {
                        Spacer()
                        Menu {
                            memberButtons(unplaced)
                        } label: {
                            Image(systemName: "macwindow.on.rectangle").font(.caption2)
                        }
                        .menuStyle(.borderlessButton).fixedSize().padding(3)
                        .accessibilityLabel("另有 " + String(unplaced.count) + " 扇窗口的位置尚未确认")
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name ?? "窗口组合")
        .accessibilityValue(String(windows.count) + " 扇窗口")
        .help(name ?? "窗口组合")
        .accessibilityIdentifier("native-window-group:\(id)")
        .contextMenu {
            Button("命名窗口组…", action: rename)
            Button("解散窗口组合", action: dissolve)
            memberButtons(choices)
        }
    }

    private func memberButtons(_ choices: [StageGroupMemberChoice]) -> some View {
        ForEach(choices) { choice in
            Button(choice.label) { select(choice.member, choice.lifetime) }
        }
    }

    private func projectedFrame(_ window: WindowObservation, canvas: SurfaceRect?) -> SurfaceRect? {
        guard canvas != nil else { return nil }
        return SpacePreviewGeometry.frame(of: window, on: display)
    }

    private func miniature(_ choice: StageGroupMemberChoice, icon: NSImage?,
                           width: CGFloat, height: CGFloat) -> some View {
        let member = choice.member
        let dest = member.source
        let target = DesktopWindowTarget.preview(choice.window, in: snapshot)
        return Button { select(member, choice.lifetime) } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 2).fill(DesktopWindowCard.windowBacking(for: scheme))
                if let target {
                    WindowPanePicture(gallery:gallery,target:target,permitted:permitted,icon:icon,groupHistory:{
                        gallery?.observedImage(member.key,group:id,snapshot:snapshot,permitted:permitted)
                    }, showsHistoryBadge: false)
                } else if let icon, min(width, height) > 11 {
                    Image(nsImage: icon).resizable().scaledToFit().frame(width: min(16, width), height: min(16, height))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.primary.opacity(0.20), lineWidth: 0.5) }
            .frame(width: width, height: height).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { Button("从组合中移出") { remove(member) } }
        .modifier(GalleryCardExposure(gallery: gallery, target: target))
        .help(choice.label)
        .accessibilityLabel(choice.label)
        .accessibilityIdentifier("native-space-window:\(dest.display):\(dest.space):\(member.key.pid):\(member.key.number)")
        .modifier(SidebarWindowDragAndDrop(member: member, lifetime: choice.lifetime,
            width: width, feed: feed, select: { select(member, choice.lifetime) }, place: place,
            stack: choice.window.metadata.map { .init(group:id,session:snapshot.sessionID,revision:snapshot.revision,frontToBack:$0.frontToBack) },
            detach: { remove(member) }))
    }
}
