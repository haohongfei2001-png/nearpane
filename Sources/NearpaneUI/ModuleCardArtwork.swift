import AppKit
import SwiftUI
import NearpaneCore

/// Noninteractive examples from the first four-card study (84c97d5b).
/// Never fetch a notebook, recording, screenshot, task or player to draw these.
struct ModuleCardArtwork: View {
    let id: String
    var inline = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.paneAppearance) private var appearance

    private var secondary: Color {
        if contrast == .increased || appearance.highContrast { return .primary }
        return scheme == .dark ? .white.opacity(0.82) : Color(red: 0.275, green: 0.32, blue: 0.40)
    }

    var body: some View {
        GeometryReader { area in
            let w = area.size.width, h = area.size.height
            let small = h < 78 || w < 240
            let step = min(26.6, (h - 4) / 3)
            Group {
                switch id {
                case BuiltinCatalog.memo:
                    Text("在湖边坐了一会儿。\n风从对岸吹来，先吹皱远处的水，再一点点把松树的倒影送到脚边。…")
                        .lineSpacing(max(2, step - 18)).lineLimit(inline ? 2 : 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case BuiltinCatalog.tasks:
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(["整理周五读书会的摘录", "核对插图和正文里的编号", "去图书馆取预约的书"].prefix(inline ? 2 : 3), id: \.self) { label in
                            HStack(spacing: small ? 8 : 11) {
                                Circle().strokeBorder(secondary.opacity(0.8), lineWidth: 1)
                                    .frame(width: small ? 14 : 16, height: small ? 14 : 16)
                                Text(label).lineLimit(1)
                            }.frame(height: inline ? 19 : step)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                case BuiltinCatalog.screenshots:
                    let width = min(w * 0.43, h * 1.16)
                    ZStack {
                        printCard(.print, width: width, angle: 12, x: 0.56)
                        printCard(.chart, width: width, angle: -12, x: -0.55)
                        printCard(.lake, width: width, angle: -2, x: 0)
                    }
                case BuiltinCatalog.lyrics:
                    let side = min(82, h - 6, w * 0.32)
                    HStack(spacing: small ? 9 : 14) {
                        SamplePhoto.night.image.resizable().scaledToFill()
                            .frame(width: side, height: side)
                            .clipShape(.rect(cornerRadius: side * 0.18))
                            .overlay(RoundedRectangle(cornerRadius: side * 0.18).stroke(.white.opacity(0.5), lineWidth: 0.8))
                            .shadow(color: .black.opacity(0.14), radius: 6, y: 4)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("岸边的信").font(.system(size: small ? 14 : 15, weight: .semibold))
                                .foregroundStyle(Color(nsColor: .labelColor))
                            Text("远岸乐队").font(.system(size: 12))
                        }.fixedSize()
                        if !inline {
                            Spacer(minLength: 0)
                            Image(systemName: "pause.fill").font(.system(size: small ? 12 : 14))
                                .frame(width: small ? 34 : 42, height: small ? 34 : 42)
                                .background { ModuleGlassDisc() }
                        }
                    }
                case BuiltinCatalog.voice:
                    VStack(alignment: .leading, spacing: small ? 7 : 11) {
                        HStack(spacing: 9) {
                            Image(systemName: "waveform").font(.system(size: 19))
                            Text("00:06").monospacedDigit().font(.system(size: 12))
                        }
                        Text("雨停了。沿街的树叶还挂着水珠。").lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                case BuiltinCatalog.spaceManagement, BuiltinCatalog.desktop:
                    HStack(spacing: 4) {
                        ForEach(0..<2, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 6).strokeBorder(secondary.opacity(0.65))
                                .background(.primary.opacity(0.04), in: .rect(cornerRadius: 6))
                        }
                    }.frame(width: min(w, h * 1.75), height: h * 0.8)
                case BuiltinCatalog.clock:
                    Text("10:08").font(.system(size: min(h * 0.6, 32), weight: .light)).monospacedDigit()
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

    private func printCard(_ photo: SamplePhoto, width: CGFloat, angle: Double, x: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: width * 0.075, style: .continuous)
        return photo.image.resizable().scaledToFit().frame(width: width).clipShape(shape)
            .overlay(shape.stroke(.white.opacity(0.88), lineWidth: 1.8))
            .shadow(color: Color(red: 0.07, green: 0.12, blue: 0.23).opacity(0.18), radius: 6, y: 5)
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

    var body: some View {
        if let kind, let template = WorkbenchGlyph.template(kind, size: size, selected: false) {
            Image(nsImage: template).renderingMode(.template).resizable()
                .frame(width: size, height: size).accessibilityHidden(true)
        } else {
            WorkbenchGlyph(kind, size: size, fallback: fallback)
        }
    }
}

struct ModuleGlassDisc: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        Circle().fill(LinearGradient(colors: [.white.opacity(dark ? 0.16 : 0.75),
                                             .white.opacity(dark ? 0.07 : 0.34),
                                             Color.blue.opacity(dark ? 0.11 : 0.07)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(Circle().strokeBorder(.white.opacity(dark ? 0.28 : 0.88), lineWidth: 1))
            .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
            .shadow(color: Color(red: 0.17, green: 0.30, blue: 0.53).opacity(0.15), radius: 7, y: 5)
    }
}
