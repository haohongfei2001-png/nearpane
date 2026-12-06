#if DEBUG
import AppKit
import NearpaneCore
import SwiftUI

/// Explicit visual fixture groups, never a native membership or dispatch witness.
/// The production reader keeps membership unknown and the action path is absent.
@MainActor final class SidebarDesktopVisualGroups {
    struct Group: Identifiable {
        let id: String
        let numbers: [UInt32]
        let selected: Bool
    }
    let groups: [Group]
    private final class WeakView {
        weak var view: NSView?
        init(_ view: NSView) { self.view = view }
    }
    private var probes = [String: WeakView]()

    init(memberNumbers: [[UInt32]]) {
        groups = memberNumbers.enumerated().map {
            Group(id: "visual-group-\($0.offset + 1)", numbers: $0.element, selected: $0.offset == 0)
        }
    }

    func register(_ view: NSView, group: String) { probes[group] = WeakView(view) }
    func remove(_ view: NSView, group: String) {
        if probes[group]?.view === view { probes[group] = nil }
    }
    func view(for id: String) -> NSView? { probes[id]?.view }
    var frames: [String: NSRect] {
        Dictionary(uniqueKeysWithValues: groups.compactMap { group in
            guard let view = probes[group.id]?.view, view.window != nil else { return nil }
            return (group.id, view.convert(view.bounds, to: nil))
        })
    }
}

private struct SidebarDesktopGroupProbe: NSViewRepresentable {
    let fixture: SidebarDesktopVisualGroups
    let group: String
    final class Probe: NSView {
        weak var fixture: SidebarDesktopVisualGroups?
        var group = ""
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {
        if view.fixture !== fixture || view.group != group {
            view.fixture?.remove(view, group: view.group)
            view.fixture = fixture; view.group = group
            fixture.register(view, group: group)
        }
    }
    static func dismantleNSView(_ view: Probe, coordinator: ()) {
        view.fixture?.remove(view, group: view.group)
    }
}

/// Same projected group canvas, window surface and image pipeline as the product.
/// Only the deterministic membership input is supplied by the visual fixture.
struct SidebarDesktopVisualGroupCards: View {
    let fixture: SidebarDesktopVisualGroups
    let snapshot: DesktopSnapshot
    let screen: DisplayObservation
    let gallery: DesktopWindowGallery?
    let permitted: Bool
    let size: CGSize
    let glass: PanelGlassSettings

    var body: some View {
        ForEach(fixture.groups) { group in
            let windows = snapshot.windows.filter { window in
                window.metadata.map { group.numbers.contains($0.number) } ?? false
            }
            SpacePreviewCard(size: size, settings: glass, selected: group.selected) {
                SpacePreviewGroupCanvas(windows: windows, display: screen) { projected in
                    let target = DesktopWindowTarget.preview(projected.window, in: snapshot)
                    SpacePreviewMemberPixels(member: projected) {
                        Group {
                            if let target {
                                WindowPanePicture(gallery: gallery, target: target,
                                    permitted: permitted, icon: nil, showsHistoryBadge: false)
                                    .modifier(GalleryCardExposure(gallery: gallery, target: target))
                            }
                        }
                        .modifier(SpaceWindowSurface())
                    }
                }
            }
            .background(SidebarDesktopGroupProbe(fixture: fixture, group: group.id))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("验收窗口组")
            .accessibilityValue("\(windows.count) 扇窗口；仅视觉分组，无调度动作")
            .accessibilityIdentifier("sidebar-visual-group:" + group.id)
        }
    }
}
#endif
