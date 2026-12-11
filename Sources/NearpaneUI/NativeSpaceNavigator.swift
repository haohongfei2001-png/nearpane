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

/// Group selection belongs to the glass outside the projected members. Keep
/// the outer card margin so even a composition that fills the entire canvas
/// still has a real group control, without covering a member's AX hit target.
private struct NativeWindowGroupBackground: Shape {
    let windows: [WindowObservation]
    let display: DisplayObservation

    func path(in rect: CGRect) -> Path {
        let canvas = rect.insetBy(dx: 8, dy: 8)
        let layout = SpacePreviewGroupLayout(windows: windows, display: display, size: canvas.size)
        var path = RoundedRectangle(cornerRadius: 12, style: .continuous).path(in: rect)
        for member in layout.members {
            path = path.subtracting(Path(member.visibleFrame.offsetBy(dx: canvas.minX, dy: canvas.minY)))
        }
        return path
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
    var pending = false
    var body: some View {
        let choices = StageGroupMemberChoice.rows(windows, source: destination, lifetime: feed.lifetime(of:),
                                                  name: { badges[$0.id]?.name ?? "窗口" })
        let byKey = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0) })
        let unplaced = choices.filter { SpacePreviewGeometry.frame(of: $0.window, on: display) == nil }
        SpacePreviewCard(size: previewSize, settings: glass, selected: selected, pending: pending,
                         hoverEnabled: selectGroup != nil, selectBackground: selectGroup) {
            ZStack(alignment: .topLeading) {
                SpacePreviewGroupCanvas(windows: windows, display: display) { projected in
                    let window = projected.window
                    if let choice = byKey[projected.id] {
                        miniature(choice, icon: badges[window.id]?.icon, projected: projected)
                    } else if feed.departingPictures != nil, let target = DesktopWindowTarget(window, in: snapshot) {
                        SpacePreviewMemberPixels(member: projected) {
                            WindowPanePicture(gallery: gallery, target: target, permitted: permitted,
                                              icon: badges[window.id]?.icon, showsHistoryBadge: false)
                                .modifier(SpaceWindowSurface())
                        }
                    }
                }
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
                        .accessibilityIdentifier("native-group-unplaced:" + id.uuidString)
                    }
                }
            }
        }
        .background {
            if let selectGroup {
                Button(action: selectGroup) {
                    Color.clear.contentShape(.interaction, NativeWindowGroupBackground(windows: windows, display: display))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name.map { "切换到窗口组合 " + $0 } ?? "切换到此窗口组合")
                .accessibilityIdentifier("stage-group-select:" + id.uuidString)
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

    private func miniature(_ choice: StageGroupMemberChoice, icon: NSImage?,
                           projected: SpacePreviewGroupLayout.Member) -> some View {
        let member = choice.member
        let dest = member.source
        let target = DesktopWindowTarget.preview(choice.window, in: snapshot)
        let width = projected.visibleFrame.width, height = projected.visibleFrame.height
        let pictureWidth = projected.frame.width, pictureHeight = projected.frame.height
        return Button { select(member, choice.lifetime) } label: {
            SpacePreviewMemberPixels(member: projected) {
                ZStack {
                    Color.clear
                    if let target {
                        WindowPanePicture(gallery:gallery,target:target,permitted:permitted,icon:icon,groupHistory:{
                            feed.stageEngine.returnedHistoryImage(for: member.key, group: id, snapshot: snapshot,
                                gallery: gallery, permitted: permitted) ??
                                gallery?.observedImage(member.key,group:id,snapshot:snapshot,permitted:permitted)
                        }, showsHistoryBadge: false)
                    } else if let icon, min(pictureWidth, pictureHeight) > 11 {
                        Image(nsImage: icon).resizable().scaledToFit()
                            .frame(width: min(16, pictureWidth), height: min(16, pictureHeight))
                    }
                }
                .modifier(SpaceWindowSurface())
            }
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
