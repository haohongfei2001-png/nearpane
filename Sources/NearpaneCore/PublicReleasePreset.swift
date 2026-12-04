import Foundation

/// A signed product decision. Developer builds retain their complete development catalog.
public enum PublicReleasePreset {
    public static var isActive: Bool { Bundle.main.object(forInfoDictionaryKey: "NearpaneReleasePreset") as? String == version }
    public static let moduleIDs: Set<String> = [BuiltinCatalog.lyrics, BuiltinCatalog.screenshots]
    public static let initiallyEnabled: Set<String> = [BuiltinCatalog.lyrics]
    public static let version = "0.0.3"
    public static let build = 112
    public static let teamID = "ZB9D4T66QB"
    public static let downloadPage = URL(string: "https://nearpane.com/#download")!
}
