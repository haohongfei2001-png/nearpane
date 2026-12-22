#if canImport(AppKit)
import AppKit
import SwiftUI

/// R4 specifies opaque sRGB text and symbol colors independently of the wallpaper and material.
public enum SidebarTextColor {
    public static let primary = adaptive(light: 0x242424, dark: 0xF4F4F4)
    public static let secondary = adaptive(light: 0x626262, dark: 0xBDBDBD)

    private static func adaptive(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .accessibilityHighContrastAqua: return .black
            case .accessibilityHighContrastDarkAqua: return .white
            case .darkAqua: return opaqueRGB(dark)
            default: return opaqueRGB(light)
            }
        }
    }

    private static func opaqueRGB(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

/// Keep the user's accent on the plate. Adjust only the selected symbol,
/// including the cancel key, so it survives the tint and press overlays.
public struct BoardSymbolStyle: ShapeStyle {
    private let accent: Color?
    private let fallback: Color

    public init(accent: Color?, fallback: Color) {
        self.accent = accent
        self.fallback = fallback
    }

    public func resolve(in environment: EnvironmentValues) -> Color {
        guard let accent else { return fallback }
        guard environment.colorSchemeContrast != .increased else { return .primary }
        let color = accent.resolve(in: environment)
        // Bound extended-range system colors before adjusting linear light.
        let r = min(1, max(0, color.linearRed))
        let g = min(1, max(0, color.linearGreen))
        let b = min(1, max(0, color.linearBlue))
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        // Reserve contrast for the darkest light plate and lightest dark
        // plate, including a held press. Keep already legible colors intact.
        let dark = environment.colorScheme == .dark
        let target: Float = dark ? 0.43 : 0.118
        guard dark ? luminance < target : luminance > target else { return accent }
        let end: Float = dark ? 1 : 0
        let fraction = (target - luminance) / (end - luminance)
        func channel(_ value: Float) -> Double { Double(value + (end - value) * fraction) }
        return Color(.sRGBLinear, red: channel(r), green: channel(g), blue: channel(b))
    }
}
#endif
