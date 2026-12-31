import Foundation

/// Signed product boundary. The host and its sealed resources ship together.
public enum PublicReleasePreset {
    /// The preview keeps its original identity and data directory across upgrades.
    public static var localPreview: Bool {
        #if DEBUG
        Bundle.main.bundleIdentifier == "com.holdsnow.nearpane.preview020"
        #else
        false
        #endif
    }
    public static var isActive: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NearpaneReleasePreset") as? String == version
    }
    /// These two embedded resources have their own signed manifests.
    public static let moduleIDs: Set<String> = [BuiltinCatalog.lyrics, BuiltinCatalog.screenshots]
    /// Embedded capabilities are registered by the Host and are not installable packages.
    static let hostModuleOrder = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.voice,
                                  BuiltinCatalog.screenshots, BuiltinCatalog.lyrics, BuiltinCatalog.spaceManagement]
    public static let hostModuleIDs = Set(hostModuleOrder)
    public static let initiallyEnabled: Set<String> = [BuiltinCatalog.memo, BuiltinCatalog.tasks,
        BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics]
    public static let version = "0.0.24"
    // QA only. Private update target for signed 149. Never publish.
    public static let build = 150
    public static let teamID = "ZB9D4T66QB"
    public static let downloadPage = URL(string: "https://nearpane.com/#download")!
}
