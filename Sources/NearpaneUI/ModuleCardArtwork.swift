import NearpaneCore
import SwiftUI

/// A small, noninteractive mark beside the purpose of each module.
/// The management page never opens a module or reads its contents to draw it.
struct ModuleCardArtwork: View {
    let id: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 120, size.height / 64)
            guard scale > 0 else { return }
            context.translateBy(x: size.width - 120 * scale, y: (size.height - 64 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            let palette = ink
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [palette.1, palette.0, palette.1]),
                startPoint: .init(x: 9, y: 48), endPoint: .init(x: 111, y: 14))
            // Fewer contours at the shortest height keep the spaces open at 1×.
            let frames = id == BuiltinCatalog.screenshots || id == BuiltinCatalog.spaceManagement || id == BuiltinCatalog.desktop
            let count = frames ? (scale < 0.75 ? 3 : 5) : (scale < 0.75 ? 5 : 8)
            let weight = (contrast == .increased ? 1.6 : 1.12) / min(1, max(0.6, scale))
            let style = StrokeStyle(lineWidth: weight, lineCap: .round, lineJoin: .round)
            for n in 0...count {
                context.stroke(contour(CGFloat(n) / CGFloat(count)), with: shading, style: style)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var ink: (Color, Color) {
        let pair: (Int, Int)
        switch id {
        case BuiltinCatalog.tasks: pair = (0x187E89, 0x79C7B2)
        case BuiltinCatalog.lyrics: pair = (0x795EAC, 0xB39CDE)
        case BuiltinCatalog.voice: pair = (0x5069C6, 0x72BAEA)
        case BuiltinCatalog.screenshots: pair = (0x117C68, 0x7DCBB6)
        default: pair = (0x346BC4, 0x84BCEF)
        }
        func color(_ rgb: Int) -> Color {
            let lift = scheme == .dark ? 0.34 : 0.0
            func channel(_ value: Int) -> Double {
                lift + (1 - lift) * Double(value & 255) / 255
            }
            return Color(red: channel(rgb >> 16), green: channel(rgb >> 8), blue: channel(rgb))
        }
        return (color(pair.0), color(pair.1))
    }

    private func contour(_ t: CGFloat) -> Path {
        var p = Path()
        switch id {
        case BuiltinCatalog.memo:
            p.move(to: .init(x: 9 + 22*t, y: 30 + 22*t))
            p.addCurve(to: .init(x: 88 + 22*t, y: 10 + 22*t),
                       control1: .init(x: 51 + 19*t, y: 34 + 29*t),
                       control2: .init(x: 52 + 17*t, y: -5 + 27*t))
        case BuiltinCatalog.tasks:
            p.move(to: .init(x: 12 + 12*t, y: 32 - 11*t))
            p.addCurve(to: .init(x: 46, y: 56 - 18*t),
                       control1: .init(x: 24 + 10*t, y: 36 - 11*t),
                       control2: .init(x: 34 + 6*t, y: 45 - 14*t))
            p.addCurve(to: .init(x: 105 - 11*t, y: 16 - 11*t),
                       control1: .init(x: 61 - 4*t, y: 38 - 15*t),
                       control2: .init(x: 85 - 12*t, y: 21 - 12*t))
        case BuiltinCatalog.voice:
            p.move(to: .init(x: 4, y: 32))
            p.addCurve(to: .init(x: 43 + 11*t, y: 7 + 50*t),
                       control1: .init(x: 24, y: 32), control2: .init(x: 27 + 14*t, y: 7 + 50*t))
            p.addCurve(to: .init(x: 79 + 2*t, y: 51 - 38*t),
                       control1: .init(x: 59 + 10*t, y: 7 + 50*t), control2: .init(x: 63 + 6*t, y: 51 - 38*t))
            p.addCurve(to: .init(x: 116, y: 32),
                       control1: .init(x: 94, y: 51 - 38*t), control2: .init(x: 95, y: 32))
        case BuiltinCatalog.lyrics:
            let tilt = CGAffineTransform(translationX: 60, y: 32).rotated(by: -0.24).translatedBy(x: -60, y: -32)
            p.addEllipse(in: .init(x: 13 + 32*t, y: 7 + 17*t, width: 94 - 64*t, height: 50 - 34*t), transform: tilt)
            if t == 0 { p.addEllipse(in: .init(x: 57, y: 30.4, width: 6, height: 3.2), transform: tilt) }
        case BuiltinCatalog.screenshots, BuiltinCatalog.spaceManagement, BuiltinCatalog.desktop:
            let step = id == BuiltinCatalog.screenshots ? 1 - t : t
            p.addRoundedRect(in: .init(x: 9 + 36*t, y: 4 + 20*step, width: 65, height: 36),
                             cornerSize: .init(width: 5, height: 5))
        case BuiltinCatalog.clock:
            p.addEllipse(in: .init(x: 15 + 37*t, y: 6, width: 52, height: 52))
        default: break
        }
        return p
    }
}
