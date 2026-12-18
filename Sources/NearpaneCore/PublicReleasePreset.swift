import Foundation

/// Signed product boundary. Downloadable modules and embedded Host modules are
/// intentionally separate: the notebook ships inside Nearpane, never as a package.
public enum PublicReleasePreset {
    public static var isActive: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NearpaneReleasePreset") as? String == version
    }
    /// Only independently downloaded modules belong in the signed module catalog.
    public static let moduleIDs: Set<String> = [BuiltinCatalog.lyrics, BuiltinCatalog.screenshots]
    /// Embedded capabilities are registered by the Host and are not installable packages.
    static let hostModuleOrder = [BuiltinCatalog.screenshots, BuiltinCatalog.files, BuiltinCatalog.memo,
                                  BuiltinCatalog.lyrics, BuiltinCatalog.tasks]
    public static let hostModuleIDs = Set(hostModuleOrder)
    public static let initiallyEnabled: Set<String> = [BuiltinCatalog.lyrics, BuiltinCatalog.memo]
    public static let version = "0.0.16"
    public static let build = 137
    public static let teamID = "ZB9D4T66QB"
    public static let downloadPage = URL(string: "https://nearpane.com/#download")!
}
