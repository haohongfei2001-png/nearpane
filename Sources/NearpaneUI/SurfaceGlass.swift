import AppKit
import SwiftUI
import NearpaneCore

/// The unified transparency control keeps one adaptive layer balance. Explicit
/// historical layer tokens remain readable for archived rendering evidence.
extension PanelGlassSettings {
    var usesRecommendedTransparency: Bool {
        overallTransparency == nil && outerTransparency == nil && innerTransparency == nil
    }

    var restoringRecommendedTransparency: Self {
        var result = Self()
        result.rimWidth = rimWidth
        return result
    }

    func resolvedTransparency(dark: Bool) -> Self {
        var result = self
        if outerTransparency == nil && innerTransparency == nil {
            result.overallTransparency = overallTransparency ?? 24
            result.outerTransparency = dark ? 68 : 65
            result.innerTransparency = dark ? 7 : 8
        } else {
            result.overallTransparency = overallTransparency ?? 0
            result.outerTransparency = outerTransparency ?? (dark ? 60 : 48)
            result.innerTransparency = innerTransparency ?? (dark ? 90 : 80)
        }
        return result
    }
}

/// The two masks attenuate one native behind-window material. Text and controls
/// never inherit their opacity. The original transfer curve stays continuous for
/// existing saved percentages and for a user editing the recommended appearance.
struct SurfaceGlassLevels {
    let outerTint, innerTint, outerMaterial, innerMaterial, foldedTint: Double

    init(_ settings: PanelGlassSettings, dark: Bool, reduceTransparency: Bool) {
        let values = settings.resolvedTransparency(dark: dark)
        let overall = 1 - (values.overallTransparency ?? 0) / 100
        let outerKnee = dark ? 60.0 : 48.0
        let innerKnee = dark ? 90.0 : 80.0
        func levels(_ percent: Double, knee: Double) -> (Double, Double) {
            if reduceTransparency { return (1, 1) }
            let local = (100 - percent) / 100
            return (overall * local, overall * min(1, local / ((100 - knee) / 100)))
        }
        let outer = values.outerTransparency ?? outerKnee
        (outerTint, outerMaterial) = levels(outer, knee: outerKnee)
        (innerTint, innerMaterial) = levels(values.innerTransparency ?? innerKnee, knee: innerKnee)
        foldedTint = reduceTransparency ? 1 : overall * max(0, 1 - outer / outerKnee)
    }
}

/// The rim has one even width and density. Equal-alpha color stops give the shell
/// and its independently cut cards a soft daylight edge without painting a wallpaper.
struct SurfaceGlassPalette {
    let outer: LinearGradient
    let inner: LinearGradient
    let folded: Color
    let rim: LinearGradient
    let innerRim: LinearGradient
    let outerOpacity: Double
    let innerOpacity: Double

    init(dark: Bool, increasedContrast: Bool, reduceTransparency: Bool, settings: PanelGlassSettings = .init()) {
        let levels = SurfaceGlassLevels(settings, dark: dark, reduceTransparency: reduceTransparency)
        outerOpacity = levels.outerTint
        innerOpacity = levels.innerTint
        let shellColor = dark ? Color(red: 38/255, green: 38/255, blue: 38/255) : .white
        let cardColor = dark ? Color(white: 36/255) : .white
        let solid = dark ? shellColor : Color(red: 241/255, green: 241/255, blue: 241/255)
        func wash(_ top: Color, _ bottom: Color, opacity: Double) -> LinearGradient {
            let colors = reduceTransparency ? [top, top] : [top.opacity(opacity), bottom.opacity(opacity)]
            return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        }

        outer = wash(reduceTransparency ? solid : shellColor, shellColor, opacity: levels.outerTint)
        inner = wash(cardColor, cardColor, opacity: levels.innerTint)
        folded = reduceTransparency ? solid : shellColor.opacity(levels.foldedTint)

        func edge(strength: Double, highlight: Double, shade: Double) -> LinearGradient {
            let colors = increasedContrast ? Array(repeating: Color.primary.opacity(0.65), count: 2)
                : [Color.white.opacity(highlight * strength), Color.black.opacity(shade * strength)]
            return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        rim = edge(strength: levels.outerMaterial, highlight: dark ? 0.39 : 0.80, shade: dark ? 0.28 : 0.10)
        innerRim = edge(strength: levels.innerMaterial, highlight: dark ? 0.32 : 0.90, shade: dark ? 0.20 : 0.10)
    }
}

struct SurfaceCardGeometry {
    static func frame(in section: SurfaceRect, width: Double, settings: DisplaySettings = .init()) -> CGRect {
        CGRect(x: section.x, y: section.y, width: max(0, section.width), height: max(0, section.height))
    }

    static func radius(settings: DisplaySettings, width: Double, moduleID: String? = nil) -> Double {
        switch moduleID {
        case BuiltinCatalog.voice: 20
        case BuiltinCatalog.lyrics, BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.screenshots: 24
        case BuiltinCatalog.clock: 12
        default: 16
        }
    }

    static func shellRadius(settings: DisplaySettings, size: CGSize) -> CGFloat {
        // There is no shared shell in V2. Each actual panel owns its clipping.
        0
    }

    static func cardPaths(layout: SurfaceLayout, width: Double, settings: DisplaySettings) -> Path {
        Path { path in
            let boards = [layout.buttonBoard, layout.overflowBoard].compactMap { $0 }
            for section in [layout.voice, layout.screenshots] + Array(layout.additionalTools.values) + boards where section.height > 0 {
                let frame = frame(in: section, width: width, settings: settings)
                guard !frame.isEmpty else { continue }
                let radius = min(radius(settings: settings, width: width), min(frame.width, frame.height) / 2)
                path.addPath(RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: frame))
            }
        }
    }
}

/// The native behind-window material remains the single blur source. The cutouts
/// ensure the more opaque frame wash cannot compound with the transparent cards.
struct SurfaceShell: View {
    let layout: SurfaceLayout
    let width: Double
    let settings: DisplaySettings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.displayScale) private var scale

    var body: some View {
        let palette = SurfaceGlassPalette(dark: scheme == .dark, increasedContrast: contrast == .increased,
                                          reduceTransparency: opaque, settings: settings.glass)
        GeometryReader { geometry in
            let shell = RoundedRectangle(
                cornerRadius: SurfaceCardGeometry.shellRadius(settings: settings, size: geometry.size),
                style: .continuous)
            palette.outer.mask {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: geometry.size))
                    path.addPath(SurfaceCardGeometry.cardPaths(layout: layout, width: width, settings: settings))
                }.fill(style: FillStyle(eoFill: true))
            }
            .clipShape(shell)
            .overlay {
                shell.strokeBorder(palette.rim, lineWidth: contrast == .increased ? 1 : 1 / max(1, scale))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum SurfaceGlassRole: Equatable {
    case tool, space, controls, reading

    // NSVisualEffectView already diffuses and lightens the desktop. Applying
    // web alpha stops a second time would produce a nearly solid white slab.
    func stops(dark: Bool) -> [Double] {
        switch self {
        case .controls: return dark ? [0.62, 0.37, 0.46] : [0.54, 0.24, 0.36]
        case .reading: return dark ? [0.51, 0.72, 0.74, 0.55] : [0.49, 0.71, 0.78, 0.52]
        case .space: return [dark ? 0.24 : 0.18]
        case .tool: return [0.58]
        }
    }
}

/// Neutral fill and native blur share the user's one transparency control.
/// The Space backing is intentionally lighter; it never contains a desktop image.
struct SurfaceGlassAppearance {
    let tint: Color
    let opacity: Double
    let materialOpacity: Double
    let washes: [Double]

    init(settings: PanelGlassSettings, role: SurfaceGlassRole, dark: Bool, opaque: Bool) {
        tint = dark ? Color(white: 36.0 / 255) : .white
        if opaque {
            opacity = 1
            washes = [1]
            materialOpacity = 0
        } else {
            let transparency = min(100, max(0, settings.overallTransparency ?? 24))
            let strength = (100 - transparency) / 76
            // The native under-window material supplies the diffusion. A lighter
            // neutral veil avoids stacking an opaque painted card over that blur.
            washes = role.stops(dark: dark).map { min(1, $0 * strength) }
            opacity = washes[0]
            materialOpacity = min(1, strength)
        }
    }
}

/// One native material per panel leaves the gaps genuinely transparent. It is a
/// background sibling only: opacity never attenuates text, images or controls.
struct SurfaceCardMaterial: NSViewRepresentable {
    let radius: Double
    let opacity: Double
    var material: NSVisualEffectView.Material = .underWindowBackground
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        view.setAccessibilityElement(false)
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        if view.material != material { view.material = material }
        view.layer?.cornerRadius = radius
        view.alphaValue = opacity
    }
}

/// Decoration only: no synthetic wallpaper or sampled user-window pixels.
struct SurfaceGlass: View {
    var radius: Double = 16
    var settings = PanelGlassSettings()
    var role: SurfaceGlassRole = .tool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    @Environment(\.paneAppearance) private var appearance

    var body: some View {
        SurfaceGlassRendering(radius: radius, settings: settings, role: role, dark: scheme == .dark,
                              increasedContrast: contrast == .increased || appearance.highContrast,
                              reduceTransparency: opaque || appearance.opaque)
    }
}

/// Resolved native material policy. Keeping system preference reading in the
/// wrapper lets previews and native render verification exercise this same view
/// without writing read-only accessibility environment values or OS preferences.
struct SurfaceGlassRendering: View {
    @Environment(\.displayScale) private var displayScale
    var radius: Double = 16
    var settings = PanelGlassSettings()
    var role: SurfaceGlassRole = .tool
    var dark = false
    var increasedContrast = false
    var reduceTransparency = false

    var body: some View {
        let appearance = SurfaceGlassAppearance(settings: settings, role: role, dark: dark, opaque: reduceTransparency)
        let refined = role == .controls || role == .reading
        let edgeStrength = reduceTransparency ? 1 : appearance.materialOpacity
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let rimStrength = edgeStrength * (role == .space ? 0.8 : 1)
        let rim = LinearGradient(colors: [
            Color.white.opacity((dark ? 0.29 : 0.81) * rimStrength),
            Color.white.opacity((dark ? 0.10 : 0.32) * rimStrength),
            Color.black.opacity((dark ? 0.24 : 0.10) * rimStrength)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
        ZStack {
            if appearance.materialOpacity > 0 {
                SurfaceCardMaterial(radius: radius, opacity: appearance.materialOpacity,
                                    material: refined ? .sidebar : .underWindowBackground)
            }
            if appearance.washes.count > 1 {
                shape.fill(LinearGradient(colors: appearance.washes.map { appearance.tint.opacity($0) },
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            } else {
                shape.fill(appearance.tint.opacity(appearance.opacity))
            }
        }
            .clipShape(shape)
            .overlay {
                if increasedContrast {
                    shape.strokeBorder(Color.primary.opacity(0.65), lineWidth: 1)
                } else {
                    // One directional, neutral rim replaces the two uniform
                    // stacked outlines; its lower edge recedes into the desk.
                    shape.strokeBorder(rim, lineWidth: max(refined ? 0.75 : 0, 1 / max(1, displayScale)))
                }
            }
            .shadow(color: .black.opacity((dark ? 0.12 : 0.065) * edgeStrength), radius: 5, y: 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    func surfaceCard(width: Double, settings: DisplaySettings, moduleID: String? = nil) -> some View {
        self.background {
            let reading = moduleID == BuiltinCatalog.memo || moduleID == BuiltinCatalog.tasks
                || moduleID == BuiltinCatalog.lyrics || moduleID == BuiltinCatalog.screenshots
            SurfaceGlass(radius: SurfaceCardGeometry.radius(settings: settings, width: width, moduleID: moduleID),
                         settings: settings.glass, role: reading ? .reading : .tool)
        }
    }
}
