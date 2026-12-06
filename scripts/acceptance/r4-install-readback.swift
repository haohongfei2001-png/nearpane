// Metadata only for the standard installation and current user's public profile.
import AppKit
import CoreFoundation
import CryptoKit
import Darwin

@main @MainActor struct R4InstallReadback {
    static func main() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.count == 4 && args[0] == "--verify-ed25519" {
            guard let key = Data(base64Encoded: args[1]), let signature = Data(base64Encoded: args[2]),
                  try Curve25519.Signing.PublicKey(rawRepresentation: key).isValidSignature(signature, for:
                    Data(contentsOf: URL(fileURLWithPath: args[3]), options: [.mappedIfSafe])) else { exit(1) }
            return
        }
        let env = ProcessInfo.processInfo.environment
        guard CommandLine.arguments.count == 1, getuid() == geteuid(), getuid() != 0,
              getpwuid(getuid()).map({ String(cString: $0.pointee.pw_dir) }) == env["HOME"],
              !["CFFIXED_USER_HOME", "CFPREFERENCES_AVOID_DAEMON", "__CFPREFERENCES_AVOID_DAEMON",
                "NEARPANE_PROFILE_ACCEPTANCE", "NEARPANE_NATIVE_ACCEPTANCE_ROOT"].contains(where: { env[$0] != nil })
        else { exit(2) }
        let domain = "com.holdsnow.nearpane.alpha"
        var preferences: [String: [String: Any]] = [:]
        for (scope, host) in [("anyHost", kCFPreferencesAnyHost), ("currentHost", kCFPreferencesCurrentHost)] {
            guard CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, host) else { exit(3) }
            var values: [String: Any] = [:]
            for key in ["SUEnableAutomaticChecks", "SUAutomaticallyUpdate", "SUSendProfileInfo"] {
                if let raw = CFPreferencesCopyValue(key as CFString, domain as CFString, kCFPreferencesCurrentUser, host) {
                    guard CFGetTypeID(raw) == CFBooleanGetTypeID(), let value = raw as? Bool else { exit(4) }
                    values[key] = value
                }
            }
            // Older user domains may retain a feed override. The release Host
            // selects its signed channel in code; preserve legacy values privately.
            for key in ["SUFeedURL", "SUPublicEDKey", "SUSkippedVersion", "SUScheduledCheckInterval"] {
                if let value = CFPreferencesCopyValue(key as CFString, domain as CFString, kCFPreferencesCurrentUser, host) {
                    let data = try PropertyListSerialization.data(fromPropertyList: [key: value], format: .binary, options: 0)
                    values[key] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                }
            }
            preferences[scope] = values
        }
        let row: [String: Any] = ["preferences": preferences, "uid": getuid(),
            "support": FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].path,
            "hosts": NSRunningApplication.runningApplications(withBundleIdentifier: domain).map {
                ["pid": $0.processIdentifier, "path": $0.bundleURL?.resolvingSymlinksInPath().path ?? "",
                 "finished": $0.isFinishedLaunching] as [String: Any]
            }]
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: row))
    }
}
