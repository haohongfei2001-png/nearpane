import Foundation

/// Stable 24 retires usage reporting. Never decode, regenerate or upload an
/// old batch, including when a previous version left transmission pending.
public enum RetiredUsage {
    public static func discardLocalBatch() {
        #if !DEBUG
        guard let store = UserDefaults(suiteName: "com.holdsnow.nearpane.usage") else { return }
        discardLocalBatch(in: store)
        #endif
    }

    static func discardLocalBatch(in store: UserDefaults) {
        // Do not remove the domain: exclusion and unrelated privacy choices survive.
        for key in ["consentedUsageWindowV1", "usageNextAllowedDayV1"] where store.object(forKey: key) != nil {
            store.removeObject(forKey: key)
        }
    }
}
