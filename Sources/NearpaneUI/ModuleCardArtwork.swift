import AppKit
import SwiftUI
import NearpaneCore

/// Noninteractive examples from the first four-card study (84c97d5b).
/// Never fetch a notebook, recording, screenshot, task or player to draw these.
struct ModuleCardArtwork: View {
    let id: String
    var inline = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.paneAppearance) private var appearance

    private var secondary: Color {
        if contrast == .increased || appearance.highContrast { return .primary }
        return Color(nsColor: SidebarTextColor.secondary)
    }

    private var readingInk: Color {
        if contrast == .increased || appearance.highContrast { return .primary }
        return Color(nsColor: SidebarTextColor.primary).opacity(0.85)
    }

    var body: some View {
        GeometryReader { area in
            let w = area.size.width, h = area.size.height
            let small = h < 78 || w < 240
            let step = min(26.6, (h - 4) / 3)
            Group {
                switch id {
                case BuiltinCatalog.memo:
                    Text(inline ? "在湖边坐了一会儿。\n风从对岸吹来。" : "在湖边坐了一会儿。\n风从对岸吹来，先吹皱远处的水，再把松树的倒影送到脚边。")
                        .foregroundStyle(readingInk)
                        .lineSpacing(max(2, step - 18)).lineLimit(inline ? 2 : 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case BuiltinCatalog.tasks:
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(["整理周五读书会的摘录", "核对插图和正文里的编号", "去图书馆取预约的书"].prefix(inline ? 2 : 3), id: \.self) { label in
                            HStack(spacing: small ? 8 : 11) {
                                Circle().strokeBorder(secondary.opacity(0.8), lineWidth: 1)
                                    .frame(width: small ? 14 : 16, height: small ? 14 : 16)
                                Text(label).lineLimit(1).foregroundStyle(readingInk)
                            }.frame(height: inline ? 19 : step)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                case BuiltinCatalog.screenshots:
                    let width = min(w * 0.43, h * 1.16)
                    ZStack {
                        printCard(.print, width: width, angle: 7, x: 0.60)
                        printCard(.chart, width: width, angle: -7, x: -0.60)
                        printCard(.lake, width: width, angle: 0, x: 0)
                    }
                case BuiltinCatalog.lyrics:
                    let side = min(82, h - 6, w * 0.32)
                    HStack(spacing: small ? 9 : 14) {
                        // Preserve the shoreline at thumbnail scale. This treatment
                        // belongs only to the bundled night sample, never a live cover.
                        SamplePhoto.night.image.resizable().scaledToFill()
                            .brightness(0.20).contrast(1.6)
                            .frame(width: side, height: side)
                            .clipShape(.rect(cornerRadius: side * 0.18))
                            .overlay(RoundedRectangle(cornerRadius: side * 0.18).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("岸边的信").font(.system(size: small ? 14 : 15, weight: .semibold))
                                .foregroundStyle(Color(nsColor: .labelColor))
                            Text("远岸乐队").font(.system(size: 12))
                        }.fixedSize()
                        Spacer(minLength: 0)
                    }
                case DualSurfacePolicy.dot:
                    VStack(alignment: .leading, spacing: inline ? 4 : 8) {
                        Text("几点出发能赶上日落？")
                            .foregroundStyle(readingInk).lineLimit(1)
                        Text("五点半出发，沿湖走到西岸。").lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                case BuiltinCatalog.voice:
                    VStack(alignment: .leading, spacing: small ? 7 : 11) {
                        HStack(spacing: 9) {
                            Image(systemName: "waveform").font(.system(size: 19))
                            Text("00:06").monospacedDigit().font(.system(size: 12))
                        }
                        Text(inline ? "雨停了。树叶还挂着水珠。" : "雨停了。沿街的树叶还挂着水珠。")
                            .lineLimit(1).foregroundStyle(readingInk)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                case BuiltinCatalog.spaceManagement, BuiltinCatalog.desktop:
                    windowPair(width: w, height: h)
                case BuiltinCatalog.clock:
                    VStack(spacing: 3) {
                        Text("10:08")
                            .font(.system(size: min(h * 0.55, 32), weight: .light, design: .rounded))
                            .monospacedDigit().foregroundStyle(readingInk)
                        if h >= 64 { Text("6月12日").font(.system(size: 12)) }
                    }
                default:
                    EmptyView()
                }
            }
            .font(.system(size: small ? 12 : 13))
            .foregroundStyle(secondary)
            .frame(width: w, height: h)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    // A pair of snapped windows. The photograph and manuscript share a
    // title line and a baseline even when the last card becomes a short row.
    private func windowPair(width: CGFloat, height: CGFloat) -> some View {
        let h = min(height * 0.84, width * 0.44, 82)
        let split = h * 1.02
        let frame = RoundedRectangle(cornerRadius: h * 0.10, style: .continuous)
        return HStack(spacing: max(3, h * 0.065)) {
            ForEach(0..<2, id: \.self) { column in
                VStack(spacing: 0) {
                    Rectangle().fill(secondary.opacity(0.14)).frame(height: h * 0.14)
                    if column == 0 {
                        SamplePhoto.lake.image.resizable().scaledToFill()
                            .frame(width: split, height: h * 0.86).clipped()
                    } else {
                        VStack(alignment: .leading, spacing: h * 0.075) {
                            Capsule().fill(readingInk).frame(width: h * 0.44, height: h * 0.054)
                                .padding(.bottom, h * 0.04)
                            ForEach([0.70, 0.62, 0.68, 0.39], id: \.self) { length in
                                Capsule().fill(secondary.opacity(0.62))
                                    .frame(width: h * length, height: max(1, h * 0.025))
                            }
                        }.frame(width: split, height: h * 0.86)
                    }
                }
                .frame(width: split, height: h)
                .clipShape(frame)
                .overlay(frame.strokeBorder(secondary.opacity(contrast == .increased || appearance.highContrast ? 1 : 0.35),
                                            lineWidth: 0.75))
            }
        }
    }

    private func printCard(_ photo: SamplePhoto, width: CGFloat, angle: Double, x: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: width * 0.075, style: .continuous)
        return photo.image.resizable().scaledToFit().frame(width: width).clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.14), radius: 3, y: 2)
            .rotationEffect(.degrees(angle))
            .offset(x: x * width, y: (x == 0 ? -0.025 : 0.05) * width)
    }
}

enum SamplePhoto: String, CaseIterable {
    case chart = "Chart.png", print = "Print.png", lake = "Lake.jpg", night = "Night.jpg"

    @MainActor private static let images = Dictionary(uniqueKeysWithValues: allCases.map { photo in
        let path = "ModuleSamples/" + photo.rawValue
        var url = Bundle.main.resourceURL?.appendingPathComponent(path)
        #if DEBUG
        // Swift Testing has no application bundle.
        if Bundle.main.bundleURL.pathExtension != "app" {
            url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources/" + path)
        }
        #endif
        return (photo, url.flatMap(NSImage.init(contentsOf:)))
    })

    @MainActor var bitmap: NSImage? { Self.images[self] ?? nil }
    @MainActor var image: Image { bitmap.map(Image.init(nsImage:)) ?? Image(systemName: "photo") }
}

/// The main window uses the study's outlined marks. The live desktop
/// board can still use its separate capture and recording state artwork.
struct ModuleWindowGlyph: View {
    let kind: WorkbenchGlyph.Kind?
    let size: CGFloat
    let fallback: String
    var selected = false

    var body: some View {
        if let kind, let template = WorkbenchGlyph.template(kind, size: size, selected: selected) {
            Image(nsImage: template).renderingMode(.template).resizable()
                .frame(width: size, height: size).accessibilityHidden(true)
        } else {
            WorkbenchGlyph(kind, size: size, selected: selected, fallback: fallback)
        }
    }
}
