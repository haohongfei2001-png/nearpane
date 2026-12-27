import Foundation

/// Signed product boundary. Downloadable modules and embedded Host modules are
/// intentionally separate: the notebook ships inside Nearpane, never as a package.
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
    /// Only separately installable modules belong in the signed module catalog.
    public static let moduleIDs: Set<String> = [BuiltinCatalog.lyrics, BuiltinCatalog.screenshots]
    /// Embedded capabilities are registered by the Host and are not installable packages.
    static let hostModuleOrder = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.voice,
                                  BuiltinCatalog.screenshots, BuiltinCatalog.lyrics, BuiltinCatalog.spaceManagement]
    public static let hostModuleIDs = Set(hostModuleOrder)
    public static let initiallyEnabled: Set<String> = [BuiltinCatalog.memo, BuiltinCatalog.tasks,
        BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics]
    public static let version = "0.0.23"
    public static let build = 147
    public static let teamID = "ZB9D4T66QB"
    public static let downloadPage = URL(string: "https://nearpane.com/#download")!
}
