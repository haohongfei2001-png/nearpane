import SwiftUI
import NearpaneCore

private typealias ViewState<Value> = State<Value>

/// One content transform for the whole group. Fit its full window union, not the
/// surrounding desktop or reserved strip, without changing any real window frame.
struct SpacePreviewGeometry {
    let contentFrame: SurfaceRect
    let size: CGSize

    init(contentFrames: [SurfaceRect], size: CGSize) {
        self.size = size
        let valid = contentFrames.filter { $0.geometry.isValid }
        guard let first = valid.first else {
            contentFrame = .init(width: 0, height: 0)
            return
        }
        let left = valid.reduce(first.x) { min($0, $1.x) }
        let top = valid.reduce(first.y) { min($0, $1.y) }
        let right = valid.reduce(first.x + first.width) { max($0, $1.x + $1.width) }
        let bottom = valid.reduce(first.y + first.height) { max($0, $1.y + $1.height) }
        contentFrame = .init(x: left, y: top, width: right - left, height: bottom - top)
    }

    var scale: Double {
        guard contentFrame.geometry.isValid, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return 0 }
        return min(size.width / contentFrame.width, size.height / contentFrame.height)
    }

    var origin: CGPoint {
        CGPoint(x: (size.width - contentFrame.width * scale) / 2,
                y: (size.height - contentFrame.height * scale) / 2)
    }

    func project(_ frame: SurfaceRect) -> CGRect? {
        guard scale > 0, frame.geometry.isValid,
              frame.geometry.intersection(contentFrame.geometry) != nil else { return nil }
        return CGRect(x: origin.x + (frame.x - contentFrame.x) * scale,
                      y: origin.y + (frame.y - contentFrame.y) * scale,
                      width: frame.width * scale, height: frame.height * scale)
    }

    /// Only a confirmed native rectangle can position a window in the miniature.
    /// The fast reader can corroborate repeated CG bounds without logical-bounds
    /// API support; its explicit geometry flag is that fallback's evidence.
    static func frame(of window: WindowObservation, on display: DisplayObservation) -> SurfaceRect? {
        guard window.displayID == display.id, let metadata = window.metadata else { return nil }
        let catalogFrame = metadata.hasCatalogGeometry == true ? metadata.globalFrame : nil
        let frame = metadata.catalogLogicalFrame ?? catalogFrame ?? (
            metadata.presentation == .confirmed && metadata.axStandardWindowNumber == metadata.number
                ? metadata.axFrame : nil)
        guard let frame, frame.geometry.isValid,
              frame.geometry.intersection(display.frame.geometry) != nil else { return nil }
        return frame
    }
}

/// The clickable viewport is the visible intersection; the picture keeps its
/// original dimensions and is cropped inside that viewport.
struct StageGroupMiniatureFrame: Equatable {
    let original: SurfaceRect
    let visible: SurfaceRect

    init?(original: SurfaceRect, canvas: SurfaceRect) {
        guard let intersection = original.geometry.intersection(canvas.geometry) else { return nil }
        self.original = original
        self.visible = SurfaceRect(intersection)
    }

    var pictureInVisibleFrame: SurfaceRect {
        SurfaceRect(x: original.x - visible.x, y: original.y - visible.y,
                    width: original.width, height: original.height)
    }
}

/// A workgroup is one composition, not a collection of independently fitted
/// window cards. Every member uses the same union transform; front members
/// paint last and an unavailable position never becomes a guessed tile.
struct SpacePreviewGroupLayout {
    struct Member: Identifiable {
        let id: DesktopWindowKey
        let window: WindowObservation
        /// The uncropped image rectangle preserves the observed aspect ratio.
        let frame: CGRect
        /// Button, drag and AX bounds use the same fitted rectangle as the image.
        let visibleFrame: CGRect

        var pictureOrigin: CGPoint {
            CGPoint(x: frame.minX - visibleFrame.minX, y: frame.minY - visibleFrame.minY)
        }
    }

    let members: [Member]

    init(windows: [WindowObservation], display: DisplayObservation, size: CGSize) {
        let frontToBack = windows.sorted { ($0.metadata?.frontToBack ?? .max) < ($1.metadata?.frontToBack ?? .max) }
        let positioned: [(row: DesktopWindowRow, frame: SurfaceRect)] = DesktopWindowRow.rows(frontToBack).reversed().compactMap { row in
            guard let frame = SpacePreviewGeometry.frame(of: row.window, on: display) else { return nil }
            return (row, frame)
        }
        let projection = SpacePreviewGeometry(contentFrames: positioned.map(\.frame), size: size)
        members = positioned.compactMap { row, frame in
            guard let rect = projection.project(frame) else { return nil }
            return Member(id: row.id, window: row.window, frame: rect, visibleFrame: rect)
        }
    }
}

/// The production visible-group strip contributes its full natural length to
/// the surrounding roster, which may append held or historical group cards.
struct SpacePreviewCardStrip<Content: View>: View {
    let horizontal: Bool
    let cardWidth: CGFloat
    let content: Content

    init(horizontal: Bool, cardWidth: CGFloat, @ViewBuilder content: () -> Content) {
        self.horizontal = horizontal; self.cardWidth = cardWidth; self.content = content()
    }

    var body: some View {
        let stack = horizontal ? AnyLayout(HStackLayout(alignment: .top, spacing: 8))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        stack { content }
            // Only the cross-axis is one card wide. Constraining a horizontal
            // strip to that width loses scroll extent and overlaps later cards.
            .frame(width: horizontal ? nil : cardWidth, alignment: .topLeading)
    }
}

/// Shared by the live workgroup and native visual acceptance. This view only
/// positions already attributed members; it cannot invent membership or actions.
struct SpacePreviewGroupCanvas<Content: View>: View {
    let windows: [WindowObservation]
    let display: DisplayObservation
    let content: (SpacePreviewGroupLayout.Member) -> Content

    init(windows: [WindowObservation], display: DisplayObservation,
         @ViewBuilder content: @escaping (SpacePreviewGroupLayout.Member) -> Content) {
        self.windows = windows
        self.display = display
        self.content = content
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = SpacePreviewGroupLayout(windows: windows, display: display, size: proxy.size)
            ZStack(alignment: .topLeading) {
                ForEach(layout.members) { member in
                    content(member)
                        .frame(width: member.visibleFrame.width, height: member.visibleFrame.height)
                        .offset(x: member.visibleFrame.minX, y: member.visibleFrame.minY)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .clipped()
    }
}

/// Crop the pixels inside the interactive viewport, instead of only clipping an
/// oversized Button outside it. SwiftUI's visual clipping alone does not bound AX.
struct SpacePreviewMemberPixels<Content: View>: View {
    let member: SpacePreviewGroupLayout.Member
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(width: member.frame.width, height: member.frame.height)
            .offset(x: member.pictureOrigin.x, y: member.pictureOrigin.y)
            .frame(width: member.visibleFrame.width, height: member.visibleFrame.height, alignment: .topLeading)
            .clipped()
    }
}

struct SpacePreviewPresentation {
    let displayFrame: SurfaceRect
    let windowFrame: SurfaceRect?
    let size: CGSize
    var settings = PanelGlassSettings()
    var selected = false
    var pending = false
}

/// All current, held and remembered worksets use the same frame. Selection is
/// neutral and outside the pixels; neither glass opacity nor selection dims content.
struct SpacePreviewCard<Content: View>: View {
    let size: CGSize
    var settings = PanelGlassSettings()
    var selected = false
    var pending = false
    var hoverEnabled = false
    var selectBackground: (() -> Void)?
    let content: Content
    @ViewState private var hovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled

    init(size: CGSize, settings: PanelGlassSettings = .init(), selected: Bool = false, pending: Bool = false,
         hoverEnabled: Bool = false, selectBackground: (() -> Void)? = nil,
         @ViewBuilder content: () -> Content) {
        self.size = size
        self.settings = settings
        self.selected = selected
        self.pending = pending
        self.hoverEnabled = hoverEnabled
        self.selectBackground = selectBackground
        self.content = content()
    }

    var body: some View {
        content
            .frame(width: max(0, size.width - 16), height: max(0, size.height - 16))
            .clipped()
            .padding(8)
            .frame(width: size.width, height: size.height)
            .background { SurfaceGlass(radius: 12, settings: settings, role: .space) }
            .background {
                if let selectBackground {
                    // This target sits behind the content. Member controls and the
                    // historical hit map keep their existing first-click, drag and
                    // missing-image behavior; only otherwise empty glass selects the group.
                    DesktopMapWindowSelection<Bool>(target: { point in
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .path(in: CGRect(origin: .zero, size: size)).contains(point) ? true : nil
                    }, select: { _ in selectBackground() })
                    .accessibilityHidden(true)
                }
            }
            .overlay {
                if pending {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.95 : scheme == .dark ? 0.72 : 0.56),
                                      style: StrokeStyle(lineWidth: contrast == .increased ? 2 : 1.4, dash: [3, 3]))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                } else if selected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.95 : scheme == .dark ? 0.72 : 0.56),
                                      lineWidth: contrast == .increased ? 2 : 1.4)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                } else if hoverEnabled && isEnabled && hovered {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.65 : scheme == .dark ? 0.24 : 0.18),
                                      lineWidth: contrast == .increased ? 1 : 0.8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onHover { hovered = $0 && hoverEnabled && isEnabled }
            .onChange(of: hoverEnabled && isEnabled) { _, enabled in
                if !enabled { hovered = false }
            }
            .onDisappear { hovered = false }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A single physical-pixel contour separates adjacent light or dark documents
/// from neutral glass without adding a second card or tinting captured pixels.
struct SpaceWindowSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { Rectangle().fill(DesktopWindowCard.windowBacking(for: scheme)) }
            .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.65 : scheme == .dark ? 0.30 : 0.23),
                                  lineWidth: contrast == .increased ? 1 : 1 / max(1, displayScale))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

/// Opaque window backing prevents alpha in a captured window from becoming a
/// transparent hole in the miniature. The surrounding canvas remains shared glass.
struct SpaceWindowPixels: View {
    let image: CGImage?
    var icon: NSImage?

    var body: some View {
        ZStack {
            Color.clear
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else if let icon {
                Image(nsImage: icon).resizable().scaledToFit()
                    .frame(maxWidth: 24, maxHeight: 24).padding(2)
            }
        }
        .modifier(SpaceWindowSurface())
    }
}
