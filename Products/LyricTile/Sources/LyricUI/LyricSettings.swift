import LyricCore
import AppKit
import Foundation
import LyricPlayback

public struct LyricSettings: Codable, Equatable, Sendable {
    public enum Appearance: String, Codable, CaseIterable, Sendable { case automatic, light, dark }
    public var appearance: Appearance = .automatic
    public var largeText = false
    public var showTranslation = false
    // Optional on disk so existing settings decode without losing any
    // preferences. A missing value adopts the owner's simplified default.
    public var chineseScriptPreference: LyricChineseScript?
    public var chineseScript: LyricChineseScript {
        get { chineseScriptPreference ?? .simplified }
        set { chineseScriptPreference = newValue }
    }
    public var onlineLyrics = true
    // Retained only to decode existing preferences; visibility now follows playback.
    public var hideWhenIdle = true
    public var showInFullScreen = false
    public var coordinateTiles = true
    public var preferredPlayer: String?
    public var preferredDisplayUUID: String?
    public var completedWelcome = false
    // Session state only. Never encode these into the v1 preference file.
    public private(set) var sessionOnly = false
    public internal(set) var requiresPlayerChoice = false
    public init() {}

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case appearance, largeText, showTranslation, chineseScriptPreference, onlineLyrics
        case hideWhenIdle, showInFullScreen, coordinateTiles, preferredPlayer, preferredDisplayUUID, completedWelcome
    }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        // A missing legacy presentation field must not reset an independent
        // network choice. Only a fresh installation uses the online default.
        appearance = (try? fields.decode(Appearance.self, forKey: .appearance)) ?? appearance
        largeText = (try? fields.decode(Bool.self, forKey: .largeText)) ?? largeText
        showTranslation = (try? fields.decode(Bool.self, forKey: .showTranslation)) ?? showTranslation
        chineseScriptPreference = try? fields.decode(LyricChineseScript.self, forKey: .chineseScriptPreference)
        onlineLyrics = (try? fields.decode(Bool.self, forKey: .onlineLyrics)) ?? false
        hideWhenIdle = (try? fields.decode(Bool.self, forKey: .hideWhenIdle)) ?? hideWhenIdle
        showInFullScreen = (try? fields.decode(Bool.self, forKey: .showInFullScreen)) ?? showInFullScreen
        coordinateTiles = (try? fields.decode(Bool.self, forKey: .coordinateTiles)) ?? coordinateTiles
        preferredPlayer = try? fields.decode(String.self, forKey: .preferredPlayer)
        if fields.contains(.preferredPlayer), player == nil {
            requiresPlayerChoice = true
            sessionOnly = true
            onlineLyrics = false
        }
        preferredDisplayUUID = try? fields.decode(String.self, forKey: .preferredDisplayUUID)
        completedWelcome = (try? fields.decode(Bool.self, forKey: .completedWelcome)) ?? completedWelcome
    }

    private static let key = "LyricTile.settings.v1"
    private static func knownData(_ value: Any) -> Data? {
        guard let data = value as? Data,
              let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(fields.keys).isSubset(of: CodingKeys.allCases.map(\.rawValue)) else { return nil }
        return data
    }

    public var player: PlayerID? { preferredPlayer.flatMap(PlayerID.init(rawValue:)) }
    public static func load(from defaults: UserDefaults) -> Self {
        guard let value = defaults.object(forKey: key) else { return Self() }
        guard let data = value as? Data,
              var settings = try? JSONDecoder().decode(Self.self, from: data) else {
            var offline = Self()
            offline.onlineLyrics = false
            offline.sessionOnly = true
            offline.requiresPlayerChoice = true
            return offline
        }
        // A known player selection is still a restriction, even if this build
        // cannot safely rewrite the enclosing settings object.
        if knownData(value) == nil {
            settings.sessionOnly = true
            settings.onlineLyrics = false
            settings.requiresPlayerChoice = settings.player == nil
        }
        return settings
    }
    public func save(to defaults: UserDefaults) {
        guard !sessionOnly, !requiresPlayerChoice else { return }
        // Even a font change saves the whole object. Preserve unreadable or
        // newer settings rather than replacing them with fallback values.
        if let existing = defaults.object(forKey: Self.key), Self.knownData(existing) == nil { return }
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

public enum LyricAuxiliaryPage: String, Identifiable, Sendable {
    case welcome, settings, candidates, adjustment, source, fullLyrics
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .welcome: LyricLocalization.text("欢迎使用 LyricTile", "Welcome to LyricTile")
        case .settings: LyricLocalization.text("LyricTile 设置", "LyricTile Settings")
        case .candidates: LyricLocalization.text("选择歌词版本", "Choose lyric version")
        case .adjustment: LyricLocalization.text("歌词时间校准", "Adjust lyric timing")
        case .source: LyricLocalization.text("歌词来源", "Lyric source")
        case .fullLyrics: LyricLocalization.text("完整歌词", "Full lyrics")
        }
    }
}

public enum LyricPalette {
    public static func primary(dark: Bool) -> NSColor {
        dark ? NSColor(srgbRed: 0.945, green: 0.945, blue: 0.953, alpha: 1)
             : NSColor(srgbRed: 0.153, green: 0.165, blue: 0.192, alpha: 1)
    }
    public static func secondary(dark: Bool) -> NSColor {
        dark ? NSColor(srgbRed: 0.761, green: 0.776, blue: 0.812, alpha: 1)
             : NSColor(srgbRed: 0.396, green: 0.416, blue: 0.451, alpha: 1)
    }
}
