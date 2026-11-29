import SwiftUI
import NearpaneCore

/// One display transform for every member. The empty region is a material, never
/// a desktop capture; keeping the full display bounds also preserves its reserved strip.
struct SpacePreviewGeometry {
    let displayFrame: SurfaceRect
    let size: CGSize

    var scale: Double {
        guard displayFrame.geometry.isValid, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return 0 }
        return min(size.width / displayFrame.width, size.height / displayFrame.height)
    }

    var origin: CGPoint {
        CGPoint(x: (size.width - displayFrame.width * scale) / 2,
                y: (size.height - displayFrame.height * scale) / 2)
    }

    func project(_ frame: SurfaceRect) -> CGRect? {
        guard scale > 0, frame.geometry.isValid,
              frame.geometry.intersection(displayFrame.geometry) != nil else { return nil }
        return CGRect(x: origin.x + (frame.x - displayFrame.x) * scale,
                      y: origin.y + (frame.y - displayFrame.y) * scale,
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

struct SpacePreviewPresentation {
    let displayFrame: SurfaceRect
    let windowFrame: SurfaceRect?
    let size: CGSize
    var settings = PanelGlassSettings()
    var selected = false
}

/// All current, held and remembered worksets use the same frame. Selection is
/// neutral and outside the pixels; neither glass opacity nor selection dims content.
struct SpacePreviewCard<Content: View>: View {
    let size: CGSize
    var settings = PanelGlassSettings()
    var selected = false
    var hoverEnabled = false
    var selectBackground: (() -> Void)?
    let content: Content
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled

    init(size: CGSize, settings: PanelGlassSettings = .init(), selected: Bool = false,
         hoverEnabled: Bool = false, selectBackground: (() -> Void)? = nil,
         @ViewBuilder content: () -> Content) {
        self.size = size
        self.settings = settings
        self.selected = selected
        self.hoverEnabled = hoverEnabled
        self.selectBackground = selectBackground
        self.content = content()
    }

    var body: some View {
        content
            .frame(width: max(0, size.width - 16), height: max(0, size.height - 16))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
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
                if selected {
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

/// Opaque window backing prevents alpha in a captured window from becoming a
/// transparent hole in the miniature. The surrounding canvas remains shared glass.
struct SpaceWindowPixels: View {
    let image: CGImage?
    var icon: NSImage?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Rectangle().fill(DesktopWindowCard.windowBacking(for: scheme))
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else if let icon {
                Image(nsImage: icon).resizable().scaledToFit()
                    .frame(maxWidth: 24, maxHeight: 24).padding(2)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .strokeBorder(.primary.opacity(0.20), lineWidth: 0.5)
        }
    }
}
