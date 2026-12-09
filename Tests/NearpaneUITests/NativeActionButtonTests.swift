import AppKit
import Testing
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct NativeActionButtonTests {
    @Test func accessibilityReturnsTheOperationsAcceptanceWithoutRetrying() {
        _ = NSApplication.shared
        let button = NativeActionButton.Button(frame: NSRect(x: 0, y: 0, width: 24, height: 28))
        var attempts = 0, changes = 0, accepts = false
        button.operation = {
            attempts += 1
            guard accepts else { return false }
            changes += 1
            return true
        }

        #expect(!button.accessibilityPerformPress())
        #expect(attempts == 1 && changes == 0)
        accepts = true
        #expect(button.accessibilityPerformPress())
        #expect(attempts == 2 && changes == 1)
    }

    @Test func disabledOrUnconfiguredControlsRejectWithoutDispatch() {
        _ = NSApplication.shared
        let button = NativeActionButton.Button(frame: NSRect(x: 0, y: 0, width: 24, height: 28))
        #expect(!button.accessibilityPerformPress())
        var changes = 0
        button.operation = { changes += 1; return true }
        button.isEnabled = false
        #expect(!button.accessibilityPerformPress())
        button.performClick(nil)
        #expect(changes == 0)
    }

    @Test func nativeClickAndAccessibilityEachDispatchExactlyOnce() {
        _ = NSApplication.shared
        let button = NativeActionButton.Button(frame: NSRect(x: 0, y: 0, width: 24, height: 28))
        var changes = 0
        button.operation = { changes += 1; return true }
        button.performClick(nil)
        #expect(changes == 1)
        #expect(button.accessibilityPerformPress())
        #expect(changes == 2)
    }
}
