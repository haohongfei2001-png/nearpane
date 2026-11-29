import Foundation

/// A signed product decision. Developer builds retain their complete development catalog.
public enum PublicReleasePreset {
    public static var isActive: Bool { Bundle.main.object(forInfoDictionaryKey: "NearpaneReleasePreset") as? String == "0.0.0" }
    public static let moduleIDs: Set<String> = [BuiltinCatalog.lyrics, BuiltinCatalog.screenshots]
    public static let initiallyEnabled: Set<String> = [BuiltinCatalog.lyrics]
    public static let version = "0.0.0"
    public static let build = 100
    public static let teamID = "ZB9D4T66QB"
    public static let downloadPage = URL(string: "https://nearpane.com/#download")!
}
