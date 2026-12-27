import Foundation
import SwiftUI

/// Public SwiftUI assistive-technology environment for the isolated native UI
/// runner, including nonce-bound V2.3/V2.4 local trials. Normal applications,
/// release builds and other local fixtures keep the OS
/// environment. This enables inspection, not permissions or playback ownership.
public enum NativeVerificationAccessibility {
    public static var isEnabled: Bool {
        #if DEBUG
        let localReadback = ["NEARPANE_SETTINGS_EXPERIENCE", "NEARPANE_WORKBENCH_EXPERIENCE",
                             "NEARPANE_SIDEBAR_DESKTOP_VISUAL"].contains { key in
            guard let nonce = ProcessInfo.processInfo.environment[key], UUID(uuidString: nonce) != nil else { return false }
            return CommandLine.arguments.suffix(2).elementsEqual(["--native-settings-readback", nonce])
        }
        return (localReadback || ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" ||
         UUID(uuidString: ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V23"] ?? "") != nil ||
         UUID(uuidString: ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V24"] ?? "") != nil ||
         UUID(uuidString: ProcessInfo.processInfo.environment["NEARPANE_BROWSER_FULLSCREEN"] ?? "") != nil) &&
            ProcessInfo.processInfo.environment["NEARPANE_ACCEPTANCE_CHECKOUT"] != nil &&
            Bundle.main.bundleIdentifier == "com.holdsnow.nearpane.alpha" &&
            CommandLine.arguments.contains("--native-settings-readback")
        #else
        false
        #endif
    }
}

extension View {
    @MainActor @ViewBuilder
    func nativeVerificationAccessibility() -> some View {
        #if DEBUG
        if NativeVerificationAccessibility.isEnabled {
            environment(\.accessibilityEnabled, true)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
