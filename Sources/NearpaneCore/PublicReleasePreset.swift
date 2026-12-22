import Foundation

/// Signed product boundary. Downloadable modules and embedded Host modules are
/// intentionally separate: notebook and task boards ship inside Nearpane.
public enum PublicReleasePreset {
    public static let teamID = "ZB9D4T66QB"
    public static let downloadPage = URL(string: "https://nearpane.com/#download")!

    // The release tooling reads the same reviewed literals when freezing a candidate.
    static let currentVersion = "0.0.19"
    static let currentBuild = 140
    public static let r4Build = 141
    public static let r4Version = "0.1.0"

    public static var isR4: Bool {
        let bundle = Bundle.main
        return bundle.bundleIdentifier == "com.holdsnow.nearpane.alpha"
            && bundle.object(forInfoDictionaryKey: "NearpaneReleasePreset") as? String == r4Version
            && bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == r4Version
            && bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == String(r4Build)
    }
    private static var isFirstRelease: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NearpaneReleasePreset") as? String == "0.0.0"
    }
    public static var isActive: Bool {
        isFirstRelease || Bundle.main.object(forInfoDictionaryKey: "NearpaneReleasePreset") as? String == currentVersion || isR4
    }
    static func persistedModules(_ saved: [ModulePreference], registered: [ModulePreference]) -> [ModulePreference] {
        guard !saved.isEmpty else { return registered }
        guard !saved.contains(where: { $0.id == BuiltinCatalog.desktop }),
              let spaces = registered.first(where: { $0.id == BuiltinCatalog.desktop && !$0.enabled })
        else { return saved }
        return saved + [spaces]
    }

    static func moduleIDs(for build: Int) -> Set<String> {
        var ids: Set<String> = [BuiltinCatalog.lyrics, BuiltinCatalog.screenshots]
        if build == r4Build { ids.insert(BuiltinCatalog.desktop) }
        return ids
    }
    static func hostModuleIDs(for build: Int) -> Set<String> {
        moduleIDs(for: build).union([BuiltinCatalog.memo, BuiltinCatalog.tasks])
    }
    /// Only independently downloaded modules belong in the signed module catalog.
    public static var moduleIDs: Set<String> { moduleIDs(for: build) }
    /// Embedded capabilities are registered by the Host and are not installable packages.
    static var hostModuleOrder: [String] {
        var order = [BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.lyrics, BuiltinCatalog.tasks]
        if isR4 { order.append(BuiltinCatalog.desktop) }
        return order
    }
    public static var hostModuleIDs: Set<String> { hostModuleIDs(for: build) }
    public static let initiallyEnabled: Set<String> = [BuiltinCatalog.lyrics, BuiltinCatalog.memo]
    public static var version: String { isR4 ? r4Version : (isFirstRelease ? "0.0.0" : currentVersion) }
    public static var build: Int { isR4 ? r4Build : (isFirstRelease ? 101 : currentBuild) }
}
