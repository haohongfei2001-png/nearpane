import NearpaneCore
import SwiftUI

private typealias ArtworkState<Value> = State<Value>

/// The middle of a module card is a small, silent illustration. Its only
/// input is the module's identity. It must never mount a live module.
struct ModuleCardArtwork: View {
    let id: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ArtworkState private var hovered = false

    var body: some View {
        let dark = scheme == .dark
        Canvas { context, size in
            let scale = min(size.width / 200, size.height / 64)
            guard scale > 0 else { return }
            context.translateBy(x: (size.width - 200 * scale) / 2, y: (size.height - 64 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            switch id {
            case BuiltinCatalog.screenshots: Self.photographs(context)
            case BuiltinCatalog.memo: Self.handwriting(context, dark: dark)
            case BuiltinCatalog.voice: Self.transcription(context, dark: dark)
            case BuiltinCatalog.tasks: Self.list(context, dark: dark)
            case BuiltinCatalog.lyrics: Self.record(context)
            case BuiltinCatalog.clock: Self.clock(context, dark: dark)
            case BuiltinCatalog.spaceManagement, BuiltinCatalog.desktop: Self.windows(context)
            default: break
            }
        }
        .offset(y: hovered && !reduceMotion ? -1.5 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
        .onHover { hovered = $0 }
        .accessibilityHidden(true)
    }

    private static func color(_ hex: Int) -> Color {
        Color(red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255,
              blue: Double(hex & 255) / 255)
    }

    private static func wash(_ rgb: [Int], from: CGPoint, to: CGPoint) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: rgb.map(color)), startPoint: from, endPoint: to)
    }

    private static func disk(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x-r, y: y-r, width: 2*r, height: 2*r))
    }

    private static func stroke(_ g: GraphicsContext, _ points: [CGPoint], _ ink: Color, _ width: CGFloat) {
        var p = Path()
        p.addLines(points)
        g.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private static func photographs(_ g: GraphicsContext) {
        // Three different exposures of the same hills. The white edges
        // separate the prints even where two ridges meet.
        func printAt(_ x: CGFloat, _ y: CGFloat, _ angle: Double, _ sky: [Int], _ ridge: Int, _ sun: CGFloat) {
            var card = g
            card.translateBy(x: x, y: y)
            card.rotate(by: .degrees(angle))
            let frame = Path(roundedRect: .init(x: -39, y: -23, width: 78, height: 46), cornerRadius: 4)
            var shade = card
            shade.translateBy(x: 0, y: 1.4)
            shade.fill(frame, with: .color(.black.opacity(0.09)))
            card.clip(to: frame)
            card.fill(frame, with: wash(sky, from: .init(x: -30, y: -26), to: .init(x: 22, y: 21)))
            card.fill(disk(sun, -10, 5.2), with: .color(color(0xffefbc)))
            var back = Path()
            back.move(to: .init(x: -42, y: 7))
            back.addCurve(to: .init(x: 41, y: 5), control1: .init(x: -6, y: -26), control2: .init(x: -8, y: 22))
            back.addLine(to: .init(x: 41, y: 26))
            back.addLine(to: .init(x: -42, y: 26))
            card.fill(back, with: .color(color(ridge).opacity(0.42)))
            var front = Path()
            front.move(to: .init(x: -43, y: 14))
            front.addCurve(to: .init(x: 42, y: -5), control1: .init(x: -6, y: 19), control2: .init(x: 1, y: -4))
            front.addLine(to: .init(x: 42, y: 25))
            front.addLine(to: .init(x: -43, y: 25))
            card.fill(front, with: .color(color(ridge)))
            card.stroke(frame, with: .color(.white.opacity(0.8)), lineWidth: 1.5)
        }
        printAt(45, 33, -9, [0x8cd3c8, 0x48a89c], 0x217f7b, -20)
        printAt(155, 33, 9, [0x95c9d8, 0x4c93b0], 0x246381, 22)
        printAt(100, 28, 0, [0xf8e8ad, 0x83d4ad, 0x36aa96], 0x17866e, 15)
    }

    private static func handwriting(_ g: GraphicsContext, dark: Bool) {
        let ink = color(dark ? 0xa6c9ff : 0x38629c)
        for y: CGFloat in [21, 38, 55] {
            stroke(g, [.init(x: 11, y: y), .init(x: 186, y: y)], ink.opacity(0.19), 0.9)
        }
        var p = Path()
        p.move(to: .init(x: 17, y: 40))
        p.addCurve(to: .init(x: 62, y: 11), control1: .init(x: 31, y: 33), control2: .init(x: 47, y: 5))
        p.addCurve(to: .init(x: 44, y: 48), control1: .init(x: 75, y: 18), control2: .init(x: 26, y: 47))
        p.addCurve(to: .init(x: 117, y: 36), control1: .init(x: 59, y: 48), control2: .init(x: 102, y: 5))
        p.addCurve(to: .init(x: 94, y: 44), control1: .init(x: 129, y: 57), control2: .init(x: 79, y: 55))
        p.addQuadCurve(to: .init(x: 139, y: 39), control: .init(x: 105, y: 36))
        g.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: 1.95, lineCap: .round))
        var pencil = g
        pencil.translateBy(x: 139, y: 39)
        pencil.rotate(by: .degrees(-36))
        let shaft = Path(roundedRect: CGRect(x: 10, y: -5, width: 43, height: 10), cornerRadius: 2)
        pencil.fill(shaft, with: wash([0xf5ac38, 0xffdb74, 0xe29322], from: .init(x: 0, y: -5), to: .init(x: 0, y: 5)))
        var tip = Path()
        tip.addLines([.zero, .init(x: 11, y: -5), .init(x: 11, y: 5)])
        pencil.fill(tip, with: .color(color(0xe7c49a)))
        stroke(pencil, [.zero, .init(x: 3, y: 0)], ink, 2.6)
        pencil.fill(Path(CGRect(x: 43, y: -5, width: 4, height: 10)), with: .color(color(0x8e6640)))
    }

    private static func transcription(_ g: GraphicsContext, dark: Bool) {
        let tones = dark ? [0x58decc, 0x72c8ff, 0x9592ff, 0xbb96ff]
                         : [0x1ca997, 0x32bdda, 0x3c71dd, 0x9467d8]
        let silk = wash(tones, from: .init(x: 40, y: 32), to: .init(x: 137, y: 32))

        // The sound tapers into the middle line of type.
        func band(_ peak: CGFloat, _ dip: CGFloat, _ thickness: CGFloat, _ opacity: Double) {
            var p = Path()
            p.move(to: .init(x: 47, y: 32))
            p.addCurve(to: .init(x: 76, y: peak), control1: .init(x: 57, y: 32), control2: .init(x: 60, y: peak))
            p.addCurve(to: .init(x: 109, y: dip), control1: .init(x: 90, y: peak), control2: .init(x: 96, y: dip))
            p.addCurve(to: .init(x: 137, y: 32), control1: .init(x: 121, y: dip), control2: .init(x: 122, y: 32))
            p.addCurve(to: .init(x: 105, y: dip + thickness), control1: .init(x: 119, y: 32),
                       control2: .init(x: 118, y: dip + thickness))
            p.addCurve(to: .init(x: 81, y: peak + thickness), control1: .init(x: 92, y: dip + thickness),
                       control2: .init(x: 95, y: peak + thickness))
            p.addCurve(to: .init(x: 47, y: 32), control1: .init(x: 64, y: peak + thickness), control2: .init(x: 59, y: 32))
            var layer = g
            layer.opacity = opacity
            layer.fill(p, with: silk)
            layer.stroke(p, with: silk, lineWidth: 0.85)
        }
        band(58, 23, -10, 0.53)
        band(17, 45, 11, 0.41)
        band(41, 16, 9, 0.64)
        band(7, 37, 12, 0.89)

        let ink = color(dark ? 0xc6c9ed : 0x6466a0)
        for (i, width) in [CGFloat(46), 53, 28].enumerated() {
            let y = CGFloat(17 + i * 15)
            stroke(g, [.init(x: 139, y: y), .init(x: 139 + width, y: y)], ink.opacity(i == 2 ? 0.85 : 0.49), 4.3)
        }
        stroke(g, [.init(x: 175, y: 41), .init(x: 175, y: 53)], color(0xf29940), 2.7)
        microphone(g)
    }

    private static func microphone(_ g: GraphicsContext) {
        var mic = g
        mic.translateBy(x: 30, y: 32)
        let shadow = Path(ellipseIn: .init(x: -19, y: 24, width: 38, height: 5))
        mic.fill(shadow, with: .color(.black.opacity(0.12)))
        let alloy = wash([0x415272, 0x96abc7, 0xe0eaf7, 0x7487aa, 0x344461],
                         from: .init(x: -5, y: 0), to: .init(x: 5, y: 0))
        mic.fill(Path(CGRect(x: -4, y: 13, width: 8, height: 12)), with: alloy)
        mic.fill(Path(roundedRect: .init(x: -14, y: 23, width: 28, height: 4), cornerRadius: 2),
                 with: wash([0xc4d8ef, 0x42506b], from: .init(x: 0, y: 23), to: .init(x: 0, y: 27)))

        var arc = Path()
        arc.move(to: .init(x: -18, y: -5))
        arc.addLine(to: .init(x: -18, y: -2))
        arc.addCurve(to: .init(x: 18, y: -2), control1: .init(x: -18, y: 24), control2: .init(x: 18, y: 24))
        arc.addLine(to: .init(x: 18, y: -5))
        let rim = wash([0x657996, 0xe0edf9, 0x6b7993], from: .init(x: -18, y: 0), to: .init(x: 18, y: 4))
        mic.stroke(arc, with: .color(color(0x344565)), style: StrokeStyle(lineWidth: 4.4, lineCap: .round))
        mic.stroke(arc, with: rim, style: StrokeStyle(lineWidth: 2.8, lineCap: .round))

        let body = Path(roundedRect: .init(x: -13, y: -28, width: 26, height: 40), cornerRadius: 13)
        mic.fill(body, with: wash([0x557197, 0xc8e1f5, 0xf7fbff, 0xb1cce8, 0x7890b8],
                                  from: .init(x: -13, y: 0), to: .init(x: 13, y: 0)))
        mic.stroke(body, with: .color(.white.opacity(0.8)), lineWidth: 0.8)
        let screen = Path(roundedRect: .init(x: -11.5, y: -26.5, width: 23, height: 27), cornerRadius: 11.5)
        mic.fill(screen, with: wash([0x526587, 0x233558, 0x182542], from: .init(x: -8, y: -23), to: .init(x: 7, y: -4)))
        for (i, height) in [CGFloat(5), 10, 16, 8, 5].enumerated() {
            let x = CGFloat(i - 2) * 3.5
            stroke(mic, [.init(x: x, y: -13 - height/2), .init(x: x, y: -13 + height/2)],
                   color(i < 3 ? 0x8cf7e7 : 0xa1c6ff), 1.9)
        }
        mic.fill(disk(0, 5, 2), with: .color(color(0x315490)))
    }

    private static func list(_ g: GraphicsContext, dark: Bool) {
        let mint = color(dark ? 0x76dbc3 : 0x209f88)
        let ink = color(dark ? 0xc3d6e8 : 0x566b87)
        for (i, w) in [CGFloat(114), 83, 100].enumerated() {
            let y = CGFloat(12 + i * 20)
            if i < 2 {
                g.fill(disk(34, y, 7.2), with: .color(mint))
                stroke(g, [.init(x: 31, y: y), .init(x: 33.2, y: y+2.3), .init(x: 37.3, y: y-2.4)],
                       dark ? color(0x184644) : .white, 1.8)
            } else {
                g.stroke(disk(34, y, 6.5), with: .color(ink.opacity(0.65)), lineWidth: 1.6)
            }
            stroke(g, [.init(x: 54, y: y), .init(x: 54+w, y: y)], ink.opacity(i < 2 ? 0.23 : 0.56), 4)
        }
    }

    private static func record(_ g: GraphicsContext) {
        g.fill(disk(117, 32, 28), with: wash([0x19263b, 0x455875, 0x162236],
                                             from: .init(x: 94, y: 7), to: .init(x: 139, y: 60)))
        for r in stride(from: CGFloat(14), through: 26, by: 3) {
            g.stroke(disk(117, 32, r), with: .color(.white.opacity(0.22)), lineWidth: 0.6)
        }
        g.fill(disk(117, 32, 10), with: .color(color(0xf1ac8a)))
        g.fill(disk(117, 32, 1.9), with: .color(.white))
        let cover = Path(roundedRect: .init(x: 53, y: 5, width: 54, height: 54), cornerRadius: 4)
        g.fill(cover, with: wash([0x645898, 0xd58494, 0xffcf92], from: .init(x: 64, y: 4), to: .init(x: 84, y: 59)))
        g.fill(disk(80, 31, 12), with: .color(color(0xffdf9c)))
        var sleeve = g
        sleeve.clip(to: cover)
        for i in 0..<7 {
            let y = CGFloat(34 + i*4)
            stroke(sleeve, [.init(x: 53, y: y), .init(x: 107, y: y)], color(0x553d72).opacity(0.44), CGFloat(i+1)*0.63)
        }
    }

    private static func clock(_ g: GraphicsContext, dark: Bool) {
        let ink = color(dark ? 0xd0ddef : 0x455977)
        for x: CGFloat in [67, 133] {
            g.stroke(disk(x, 32, 26), with: .color(ink.opacity(0.65)), lineWidth: 1.8)
            for i in 0..<12 {
                let angle = CGFloat(i) * .pi / 6
                g.fill(disk(x + 21*cos(angle), 32 + 21*sin(angle), i % 3 == 0 ? 1.3 : 0.7), with: .color(ink))
            }
            stroke(g, [.init(x: x + (x == 67 ? -10 : 8), y: x == 67 ? 25 : 40),
                       .init(x: x, y: 32), .init(x: x+8, y: 17)], ink, 2.5)
            g.fill(disk(x, 32, 2.7), with: .color(color(0xf79754)))
        }
    }

    private static func windows(_ g: GraphicsContext) {
        for x: CGFloat in [21, 103] {
            let pane = Path(roundedRect: .init(x: x, y: 7, width: 76, height: 50), cornerRadius: 7)
            g.fill(pane, with: wash(x == 21 ? [0x94cfe1, 0x5089cd] : [0xbdb2ed, 0x8875c4],
                                     from: .init(x: x, y: 0), to: .init(x: x+68, y: 52)))
            for i in 0..<3 {
                g.fill(disk(x + 8 + CGFloat(i)*5, 14, 1.5), with: .color(.white.opacity(0.88)))
            }
            g.fill(Path(roundedRect: .init(x: x+3, y: 20, width: 70, height: 34), cornerRadius: 4),
                   with: .color(.white.opacity(0.53)))
        }
    }
}
