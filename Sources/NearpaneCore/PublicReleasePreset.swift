import Foundation

/// The initial public preset and its successor share the same product identity.
public enum PublicReleasePreset {
    public static let teamID = "ZB9D4T66QB"
    public static let downloadPage = URL(string: "https://nearpane.com/#download")!
    public static let initiallyEnabled: Set<String> = [BuiltinCatalog.lyrics]

    public static var isR4: Bool {
        let bundle = Bundle.main
        return bundle.bundleIdentifier == "com.holdsnow.nearpane.alpha"
            && bundle.object(forInfoDictionaryKey: "NearpaneReleasePreset") as? String == "0.1.0"
            && bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == "0.1.0"
            && bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == "102"
    }
    public static var isActive: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NearpaneReleasePreset") as? String == "0.0.0" || isR4
    }
    static func moduleIDs(for build: Int) -> Set<String> {
        var ids: Set<String> = [BuiltinCatalog.lyrics, BuiltinCatalog.screenshots]
        if build == 102 { ids.insert(BuiltinCatalog.desktop) }
        return ids
    }
    public static var moduleIDs: Set<String> { moduleIDs(for: build) }
    public static var version: String { isR4 ? "0.1.0" : "0.0.0" }
    public static var build: Int { isR4 ? 102 : 101 }
}
