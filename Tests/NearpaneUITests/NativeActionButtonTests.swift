import AppKit
import Testing
import SwiftUI
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct NativeActionButtonTests {
    @Test func accessibilityReturnsTheOperationsAcceptanceWithoutRetrying() {
        _ = NSApplication.shared
        let button = NativeActionButton.Button(frame: NSRect(x: 0, y: 0, width: 24, height: 28))
        var attempts = 0, changes = 0, accepts = false
        button.operation = { _ in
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
        button.operation = { _ in changes += 1; return true }
        button.isEnabled = false
        #expect(!button.accessibilityPerformPress())
        button.performClick(nil)
        #expect(changes == 0)
    }

    @Test func nativeClickAndAccessibilityEachDispatchExactlyOnce() {
        _ = NSApplication.shared
        let button = NativeActionButton.Button(frame: NSRect(x: 0, y: 0, width: 24, height: 28))
        var changes = 0
        button.operation = { _ in changes += 1; return true }
        button.performClick(nil)
        #expect(changes == 1)
        #expect(button.accessibilityPerformPress())
        #expect(changes == 2)
    }
    @Test func parentDisabledEnvironmentDisablesAndReenablesTheNativeControl() async throws {
        _ = NSApplication.shared
        var changes = 0
        func content(disabled: Bool) -> some View {
            NativeActionButton(symbol: "circle", label: "验收动作", identifier: "native-action-environment") {
                changes += 1
                return true
            }
            .frame(width: 24, height: 28)
            .disabled(disabled)
        }

        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000) :
            CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: CGSize(width: 100, height: 60)),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let hosting = NSHostingView(rootView: content(disabled: true))
        hosting.sizingOptions = []
        hosting.frame = CGRect(x: 0, y: 0, width: 100, height: 60)
        panel.contentView = hosting
        panel.orderFront(nil)
        defer { panel.orderOut(nil); panel.close() }

        func findButton(in view: NSView) -> NativeActionButton.Button? {
            if let button = view as? NativeActionButton.Button { return button }
            for child in view.subviews {
                if let button = findButton(in: child) { return button }
            }
            return nil
        }

        func requireEnabled(_ enabled: Bool) async throws -> NativeActionButton.Button {
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            repeat {
                hosting.layoutSubtreeIfNeeded()
                if let button = findButton(in: hosting), button.isEnabled == enabled { return button }
                try await Task.sleep(for: .milliseconds(20))
            } while ContinuousClock.now < deadline
            let button = try #require(findButton(in: hosting), "The hosted native button is missing.")
            try #require(button.isEnabled == enabled, "The SwiftUI disabled environment did not reach the native control.")
            return button
        }

        let disabled = try await requireEnabled(false)
        #expect(!disabled.accessibilityPerformPress())
        disabled.performClick(nil)
        #expect(changes == 0)
        hosting.rootView = content(disabled: false)
        let enabled = try await requireEnabled(true)
        #expect(enabled.accessibilityPerformPress())
        #expect(changes == 1)
        hosting.rootView = content(disabled: true)
        let disabledAgain = try await requireEnabled(false)
        #expect(!disabledAgain.accessibilityPerformPress())
        disabledAgain.performClick(nil)
        #expect(changes == 1)
    }

}
