import AppKit
import Darwin
import Foundation
import Testing

/// Run the existing SwiftPM test bundle without Swift's async-main run loop.
/// AppKit owns its launch and event pump; Testing owns discovery and results.
@main
@MainActor
struct NearpaneNativeTestHost {
    static func main() {
        guard let bundle = ProcessInfo.processInfo.environment["NEARPANE_NATIVE_TEST_BUNDLE"], !bundle.isEmpty else {
            fail("NEARPANE_NATIVE_TEST_BUNDLE is required")
        }
        // Match SwiftPM's Darwin loader, retaining the bundle until process exit.
        guard dlopen(bundle, RTLD_LAZY | RTLD_FIRST) != nil else {
            let reason = dlerror().map { String(cString: $0) } ?? "unknown loader error"
            fail("Cannot load test bundle: \(reason)")
        }
        Task {
            // The generated SwiftPM runner uses this same entry point for
            // discovery, arguments, reporting and the success/failure exit.
            await Testing.__swiftPMEntryPoint() as Never
        }
        // A CFRunLoop alone does not consume WindowServer events. Use AppKit's
        // synchronous application loop so native system panels receive input.
        NSApplication.shared.run()
        fail("AppKit stopped before Swift Testing completed")
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(EXIT_FAILURE)
    }
}
