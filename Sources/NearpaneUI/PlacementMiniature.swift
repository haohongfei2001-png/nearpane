import NearpaneCore
import SwiftUI

private typealias PlacementState<Value> = State<Value>

/// AppKit display coordinates and SwiftUI's canvas have opposite y directions.
/// Derive both pictures from one reservation so changing edge never mirrors the app.
struct PlacementProjection {
    let rail, application: CGRect

    init(size: CGSize, edge: SurfaceEdge, fraction: Double, avoidance: Double) {
        var app = CGRect(origin: .zero, size: size)
        let axis = edge.isHorizontal ? size.height : size.width
        let side: CGRectEdge = switch edge {
        case .top: .minYEdge
        case .bottom: .maxYEdge
        case .left: .minXEdge
        case .right: .maxXEdge
        }
        let amount = max(0, min(axis, axis * fraction))
        rail = app.divided(atDistance: amount, from: side).slice
        if avoidance > 0 {
            app = app.divided(atDistance: min(axis, amount + avoidance), from: side).remainder
        }
        application = app
    }

    /// Only advertise a destination that will change the current placement.
    static func destination(_ point: CGPoint, in size: CGSize, current: SurfaceEdge) -> SurfaceEdge? {
        guard let target = hit(point, in: size), target != current else { return nil }
        return target
    }

    static func hit(_ point: CGPoint, in size: CGSize) -> SurfaceEdge? {
        let distances: [(SurfaceEdge, CGFloat)] = [(.left, point.x), (.right, size.width - point.x),
            (.top, point.y), (.bottom, size.height - point.y)]
        guard let best = distances.min(by: { $0.1 < $1.1 }),
              best.1 >= 0, best.1 <= min(28, min(size.width, size.height) / 3) else { return nil }
        return best.0
    }
}

struct PlacementMiniature: View {
    let screen: ScreenGeometry, edge: SurfaceEdge, thickness: Double, avoids: Bool
    let select: (SurfaceEdge) -> Void
    var vertical: Bool? = nil
    var viewport = CGSize(width: 240, height: 144)
    @Environment(\.colorScheme) private var scheme
    @Environment(\.paneAppearance) private var appearance
    @Environment(\.colorSchemeContrast) private var contrast
    @PlacementState private var hover: SurfaceEdge?

    var body: some View {
        GeometryReader { box in
            let frame = screen.visibleFrame
            let scale = min(box.size.width / max(1, frame.width), box.size.height / max(1, frame.height))
            let size = CGSize(width: max(1, frame.width * scale), height: max(1, frame.height * scale))
            let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
            Canvas { context, canvas in
                let area = CGRect(origin: .zero, size: canvas)
                Self.landscape(in: area, pink: false, context: &context)
                let areaInset = area.insetBy(dx: 5, dy: 5)
                let desk = CGRect(x: 5, y: 11, width: areaInset.width, height: max(0, areaInset.height - 6))
                let fraction = thickness / max(1, edge.isHorizontal ? frame.height : frame.width)
                let projection = PlacementProjection(size: desk.size, edge: edge, fraction: fraction,
                    avoidance: avoids ? max(1, DesktopWorkArea.avoidanceClearance * scale) : 0)
                let bar = projection.rail.offsetBy(dx: desk.minX, dy: desk.minY)
                let app = projection.application.offsetBy(dx: desk.minX, dy: desk.minY)
                context.fill(Path(CGRect(x: 0, y: 0, width: canvas.width, height: 8)), with: .color(.white.opacity(0.18)))
                for x: CGFloat in [9, 14, 19, canvas.width - 15, canvas.width - 10] {
                    context.fill(Path(ellipseIn: CGRect(x: x, y: 4, width: 2, height: 1.5)), with: .color(.white.opacity(0.8)))
                }
                Self.article(in: app.insetBy(dx: 4, dy: 4), dark: scheme == .dark, context: &context)
                Self.controls(in: bar, edge: edge, vertical: vertical ?? edge.isHorizontal, viewport: viewport,
                    scale: min(desk.width / max(1, frame.width), desk.height / max(1, frame.height)),
                    dark: scheme == .dark, context: &context)
                if let hover, hover != edge {
                    let strong = appearance.highContrast || contrast == .increased
                    let axis = hover.isHorizontal ? desk.height : desk.width
                    let target = PlacementProjection(size: desk.size, edge: hover,
                        fraction: (strong ? 4 : 3) / max(1, axis), avoidance: 0)
                    context.fill(Path(roundedRect: target.rail.offsetBy(dx: desk.minX, dy: desk.minY), cornerRadius: 2),
                                 with: .color(.accentColor.opacity(strong ? 1 : 0.8)))
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color(white: 0.11), lineWidth: 2))
            .shadow(color: .black.opacity(0.12), radius: 5, y: 3)
            .contentShape(shape)
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hover = PlacementProjection.destination(point, in: size, current: edge)
                case .ended: hover = nil
                }
            }
            .onTapGesture { point in
                if let result = PlacementProjection.destination(point, in: size, current: edge) { select(result) }
            }
            .help("点按预览图的四边切换停靠位置")
            .focusable()
            .onMoveCommand { direction in
                let target: SurfaceEdge
                switch direction {
                case .left: target = .left
                case .right: target = .right
                case .up: target = .top
                case .down: target = .bottom
                @unknown default: return
                }
                if target != edge { select(target) }
            }
            .accessibilityRepresentation {
                Picker("停靠位置", selection: Binding(get: { edge }, set: { if $0 != edge { select($0) } })) {
                        Text("左侧").tag(SurfaceEdge.left)
                        Text("右侧").tag(SurfaceEdge.right)
                        Text("上方").tag(SurfaceEdge.top)
                        Text("下方").tag(SurfaceEdge.bottom)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .accessibilityIdentifier("sidebar-position")
            // Give the replacement picker the same proposal as the drawing.
            // Positioning alone lets SwiftUI measure it against the whole row.
            .frame(width: size.width, height: size.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private static func article(in rect: CGRect, dark: Bool, context c: inout GraphicsContext) {
        guard rect.width > 22, rect.height > 20 else { return }
        let base = Path(roundedRect: rect, cornerRadius: 6)
        let ink: Color = dark ? .white : .black
        c.fill(base, with: .color(dark ? Color(white: 0.16) : .white))
        var g = c
        g.clip(to: base)
        let nav = rect.width * 0.23
        g.fill(Path(CGRect(x: rect.minX, y: rect.minY, width: nav, height: rect.height)),
               with: .color(.blue.opacity(0.08)))
        for (i, color) in [Color.red, .yellow, .green].enumerated() {
            g.fill(Path(ellipseIn: CGRect(x: rect.minX + 4 + CGFloat(i) * 4, y: rect.minY + 6, width: 2.5, height: 2.5)),
                   with: .color(color))
        }
        for i in 0..<5 {
            let row = CGRect(x: rect.minX + 4, y: rect.minY + 19 + CGFloat(i * 9),
                             width: max(2, nav - (i == 2 ? 9 : 15)), height: i == 2 ? 5 : 2)
            g.fill(Path(roundedRect: row, cornerRadius: 1.5), with: .color(.gray.opacity(0.32)))
        }
        let page = CGRect(x: rect.minX + rect.width * 0.32, y: rect.minY + rect.height * 0.1,
                          width: rect.width * 0.59, height: rect.height * 0.82)
        for (y, w) in [(0.0, 0.40), (0.13, 1), (0.20, 1), (0.27, 0.66), (0.90, 1), (0.97, 0.82)] {
            let line = CGRect(x: page.minX, y: page.minY + page.height * y, width: page.width * w, height: y == 0 ? 4 : 1.5)
            g.fill(Path(roundedRect: line, cornerRadius: 2), with: .color(ink.opacity(y == 0 ? 0.65 : 0.16)))
        }
        let photo = CGRect(x: page.minX, y: page.minY + page.height * 0.37, width: page.width, height: page.height * 0.46)
        g.clip(to: Path(roundedRect: photo, cornerRadius: 3))
        landscape(in: photo, pink: true, context: &g)
    }

    private static func landscape(in r: CGRect, pink: Bool, context c: inout GraphicsContext) {
        let blue = Color(red: 0.10, green: 0.21, blue: 0.35)
        let sky = pink ? Color(red: 1, green: 0.67, blue: 0.57) : Color(red: 0.71, green: 0.79, blue: 0.85)
        let gradient = Gradient(colors: [pink ? .indigo.opacity(0.45) : blue, sky, sky, blue])
        c.fill(Path(r), with: .linearGradient(gradient, startPoint: CGPoint(x: r.minX, y: r.minY),
                                            endPoint: CGPoint(x: r.minX, y: r.maxY)))
        for i in 0..<3 {
            var ridge = Path()
            let base = r.minY + r.height * (0.56 + Double(i) * 0.1)
            ridge.move(to: CGPoint(x: r.minX, y: base))
            for j in 0...48 {
                let t = Double(j) / 48
                let wave = sin(t * 8 + Double(i)) * 0.05 + cos(t * 24) * 0.025 + sin(t * 96) * 0.019
                let h = (0.11 + wave + pow(t, 4.0) * 0.21) * (i == 2 ? t : 1)
                ridge.addLine(to: CGPoint(x: r.minX + t * r.width, y: base - h * r.height))
            }
            ridge.addLine(to: CGPoint(x: r.maxX, y: base))
            c.fill(ridge, with: .color(blue.opacity(0.47 + Double(i) * 0.23)))
        }
    }

    private static func controls(in r: CGRect, edge: SurfaceEdge, vertical: Bool, viewport: CGSize, scale: CGFloat,
                                 dark: Bool, context c: inout GraphicsContext) {
        guard min(r.width, r.height) > 4 else { return }
        let fill: Color = dark ? Color(white: 0.18) : .white
        let length = vertical ? viewport.height : viewport.width
        let count = max(1, Int((length - 8) / WorkbenchButtonGrid.railPitch))
        let depth = WorkbenchVisualPolicy.keyStripThickness * scale
        let spacing = DualSurfacePolicy.boardGap * scale
        let width = viewport.width * scale, height = viewport.height * scale
        let trailing = vertical && edge == .right
        let x = edge.isHorizontal ? r.midX - depth / 2 : (trailing ? r.maxX - depth : r.minX)
        let keys = CGRect(x: x, y: r.minY, width: vertical ? depth : width, height: vertical ? height : depth)
        c.fill(Path(roundedRect: keys, cornerRadius: 3.2), with: .color(fill.opacity(0.91)))
        for i in 0..<count {
            let offset = (CGFloat(i) + 0.5) * length * scale / CGFloat(count)
            let center = CGPoint(x: vertical ? keys.midX : keys.minX + offset,
                                 y: vertical ? keys.minY + offset : keys.midY)
            let side = max(1, depth * 0.46)
            let key = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
            c.stroke(Path(roundedRect: key, cornerRadius: 1), with: .color(i == 0 ? .accentColor : .secondary), lineWidth: 0.8)
        }
        let left = trailing ? keys.minX - spacing - width : (vertical ? keys.maxX + spacing : keys.minX)
        let note = CGRect(x: left, y: vertical ? keys.minY : keys.maxY + spacing,
                          width: width, height: height)
        c.fill(Path(roundedRect: note, cornerRadius: 3), with: .color(fill.opacity(0.92)))
        for i in 0..<5 where CGFloat(i * 4 + 6) < note.height {
            let line = CGRect(x: note.minX + 3, y: note.minY + CGFloat(i * 4 + 4),
                              width: max(1, (note.width - 6) * (i == 2 ? 0.6 : 1)), height: 1.3)
            c.fill(Path(line), with: .color(.secondary.opacity(0.48)))
        }
    }
}
