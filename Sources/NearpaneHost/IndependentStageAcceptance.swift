import AppKit
import NearpaneCore
import NearpaneUI

@MainActor enum IndependentStageAcceptanceHost {
    /// Call before the daily AppDelegate/single-instance/profile paths.
    static func startIfRequested(_ arguments: [String]) -> Bool {
        if arguments.contains("--independent-stage-signed-cohort") {
            guard arguments.count == 2, arguments[0] == "--independent-stage-signed-cohort",
                  PublicReleasePreset.isR4, Bundle.main.bundleURL.path == "/Applications/Nearpane.app" else { exit(2) }
            let application = NSApplication.shared
            application.setActivationPolicy(.accessory)
            application.finishLaunching()
            Task { @MainActor in
                let result = await NearpaneUI.IndependentStageAcceptance.runSigned(configuration: URL(fileURLWithPath: arguments[1])) {
                    HostAppDelegate().observeSignedGestureMetrics(host: $0, modules: $1, panels: $2)
                }
                exit(result)
            }
            application.run()
            return true
        }
        guard arguments.contains("--independent-stage-acceptance") else { return false }
        guard IndependentStagePolicy.candidateRequested,
              arguments.count == 3, arguments[0] == "--independent-spaces-candidate",
              arguments[1] == "--independent-stage-acceptance",
              Bundle.main.object(forInfoDictionaryKey: "NearpaneIndependentStageAcceptance") as? Int == 1 else { exit(2) }
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        application.finishLaunching()
        Task { @MainActor in
            exit(await NearpaneUI.IndependentStageAcceptance.run(configuration: URL(fileURLWithPath: arguments[2])))
        }
        application.run()
        return true
    }
}
