import AppKit
import ApplicationServices

#if NEARPANE_SPLIT_TARGET
/// Built only by the opt-in test below. The fixture opens one inert, background
/// AppKit window and reports its own frame independently of the AX controller.
@main @MainActor final class SplitTarget: NSObject {
    private let folder = Bundle.main.bundleURL.deletingLastPathComponent()
    private let parent = getppid()
    private let deadline = ProcessInfo.processInfo.systemUptime + 45
    private var last: CGRect?
    private var window: NSWindow!
    private var top: CGFloat = 0

    static func main() throws {
        let app = NSApplication.shared
        let target = SplitTarget()
        guard let screen = NSScreen.screens.first, !app.isActive else { exit(2) }
        target.top = screen.frame.maxY
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if CommandLine.arguments.last != "fixed" { style.insert(.resizable) }
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 232, height: 150),
                              styleMask: style, backing: .buffered, defer: false)
        target.window = window
        window.title = "Nearpane · 分屏验收"
        window.isRestorable = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllApplications]
        try target.moveIfRequested()
        if !style.contains(.resizable) {
            window.minSize = window.frame.size
            window.maxSize = window.frame.size
        }
        window.orderBack(nil)
        Timer.scheduledTimer(timeInterval: 0.04, target: target, selector: #selector(SplitTarget.tick), userInfo: nil, repeats: true)
        app.run()
    }

    private func flip(_ f: CGRect) -> CGRect {
        .init(x: f.minX, y: top - f.maxY, width: f.width, height: f.height)
    }

    private func moveIfRequested() throws {
        let request = folder.appendingPathComponent("move")
        guard FileManager.default.fileExists(atPath: request.path) else { return }
        let next = try JSONDecoder().decode(CGRect.self, from: Data(contentsOf: request))
        try FileManager.default.removeItem(at: request)
        guard NSScreen.screens.first?.visibleFrame.contains(flip(next)) == true else { exit(2) }
        window.setFrame(flip(next), display: true)
    }

    @objc private func tick() {
        guard getppid() == parent, ProcessInfo.processInfo.systemUptime < deadline,
              !NSApp.isActive, !window.isKeyWindow, window.isVisible else { exit(2) }
        do {
            try moveIfRequested()
            if last != window.frame {
                try JSONEncoder().encode(flip(window.frame)).write(to: folder.appendingPathComponent("frame"), options: .atomic)
                last = window.frame
            }
        } catch { exit(2) }
    }
}
#else
import NearpaneCore
import Testing
@testable import NearpaneUI

/// NEARPANE_SPACE_MANAGEMENT_NATIVE=1 scripts/dev test --filter SpaceManagementNativeTests
/// No live Host, user profile, permission prompt or pointer synthesis. Only these
/// two fresh child processes are passed to the real AX worker, never a PID list
/// discovered on the desktop. The drag input starts at the mouse-up callback.
@MainActor struct SpaceManagementNativeTests {
    private struct Failure: Error {
        let reason: String
        init(_ reason: String) { self.reason = reason }
    }

    private struct Owner {
        let child: Process
        let app: PublicBoundaryProcess
        let directory: URL

        func move(_ frame: CGRect) throws {
            try JSONEncoder().encode(frame).write(to: directory.appendingPathComponent("move"), options: .atomic)
        }

        func frame() throws -> CGRect {
            try JSONDecoder().decode(CGRect.self, from: Data(contentsOf: directory.appendingPathComponent("frame")))
        }

        func stop() {
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }
    }

    private func run(_ name: String, _ arguments: [String]) throws {
        let command = Process()
        command.executableURL = URL(fileURLWithPath: name)
        command.arguments = arguments
        try command.run()
        command.waitUntilExit()
        guard command.terminationStatus == 0 else { throw Failure("Fixture build failed: \(name)") }
    }

    private func launch(_ name: String, from executable: URL, at frame: CGRect, fixed: Bool) async throws -> Owner {
        let directory = executable.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let app = directory.appendingPathComponent("Fixture.app")
        let contents = app.appendingPathComponent("Contents")
        let binary = contents.appendingPathComponent("MacOS/Fixture")
        let bundle = "net.example.nearpane-split-" + name
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: executable, to: binary)
        let info = ["CFBundleIdentifier": bundle, "CFBundleName": "Split fixture", "CFBundlePackageType": "APPL",
                    "CFBundleExecutable": "Fixture", "CFBundleVersion": "1"]
        try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
        try run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        let child = Process()
        child.executableURL = binary
        child.arguments = [fixed ? "fixed" : "flexible"]
        try JSONEncoder().encode(frame).write(to: directory.appendingPathComponent("move"))
        try child.run()
        let owner = Owner(child: child, app: .init(pid: child.processIdentifier, bundle: bundle), directory: directory)
        do {
            try await wait("initial \(name) frame") {
                guard child.isRunning else { throw Failure("Fixture exited before display") }
                return (try? owner.frame()) == frame && NSRunningApplication(processIdentifier: child.processIdentifier)?.bundleIdentifier == bundle
            }
        } catch { owner.stop(); throw error }
        return owner
    }

    private func wait(_ phase: String, until ready: () throws -> Bool) async throws {
        for _ in 0..<60 {
            if try ready() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Failure(phase)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SPACE_MANAGEMENT_NATIVE"] == "1"))
    func ordinaryPairAcrossRelaunchAndFixedCompanion() async throws {
        guard AXIsProcessTrusted() else { throw Failure("BLOCKED: runner has no existing accessibility grant") }
        let screen = try #require(NSScreen.screens.first)
        let visible = screen.visibleFrame
        guard visible.width >= 1000, visible.height >= 560 else { throw Failure("BLOCKED: insufficient inset desktop") }
        let x = floor(visible.midX - 396), y = floor(screen.frame.maxY - visible.midY - 165)
        let region = SurfaceRect(x: x, y: y, width: 792, height: 330)
        let reservation = PublicBoundaryReservation(displayID: "test", screen: region, usable: region,
                                                     ordinary: .init(x: x, y: y, width: 720, height: 330))
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("split-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("Fixture")
        try run("/usr/bin/xcrun", ["swiftc", "-parse-as-library", "-D", "NEARPANE_SPLIT_TARGET", #filePath, "-o", executable.path])

        for fixed in [false, true] {
            let boundary = PublicBoundaryAvoidance(support: root.appendingPathComponent("support"), worker: nil)
            defer { boundary.stopForExit() }
            boundary.setSpaceManagementEnabled(true)
            // A real mouse press suspends the production writer. Do not spend
            // the fixture's geometry checks or inject a release during that press.
            func idlePointer() async throws {
                try await wait("BLOCKED: desktop pointer in use") { !PanelResizePointer.otherDrag }
            }
            func refresh(_ owners: [Owner]) async throws {
                try await idlePointer()
                guard AXIsProcessTrusted(), owners.allSatisfy({ $0.child.isRunning }) else { throw Failure("Fixture or permission lost") }
                await boundary.refresh(processes: owners.map(\.app), reservations: [reservation], visibleAreas: [region], trusted: true)
                try await Task.sleep(for: .milliseconds(100))
            }

            // Create the companion first but present A to the controller first.
            // The order of WindowServer numbers must never replace observed arrival.
            let b = try await launch("b", from: executable, at: .init(x: x + 12, y: y + 8, width: 232, height: 178), fixed: fixed)
            defer { b.stop() }
            let a = try await launch("a", from: executable, at: .init(x: x + 530, y: y + 70, width: 232, height: 178), fixed: false)
            defer { a.stop() }
            for _ in 0..<12 {
                try await refresh([a])
                if try a.frame().maxX <= x + 720 { break }
            }
            try #require(try a.frame().maxX <= x + 720, "Single window crossed the reserved strip. \(boundary.status)")
            func check(_ width: CGFloat) async throws {
                let left = CGRect(x: x, y: y, width: width, height: 330)
                let right = fixed ? CGRect(x: x + 400, y: y + 76, width: 232, height: 178)
                                  : CGRect(x: x + width + 8, y: y, width: 712 - width, height: 330)
                for _ in 0..<16 {
                    try await refresh([b, a])
                    if try a.frame() == left && b.frame() == right { break }
                }
                try await refresh([a, b])
                let observedA = try a.frame(), observedB = try b.frame()
                try #require(observedA == left, "First window changed slot or width. \(boundary.status)")
                try #require(observedB == right, "Companion did not occupy its own slot. \(boundary.status)")
            }
            if !fixed {
                try await check(356)
                let edited = CGRect(x: x, y: y, width: 304, height: 330)
                try a.move(edited)
                try await wait("owner resize") { try a.frame() == edited }
                try await idlePointer()
                boundary.recordDividerDrag(from: .init(x: x + 356, y: y + 165), to: .init(x: x + 304, y: y + 165))
                // Force the first usable inventory past the old two-second
                // expiry, as when AX is busy until the periodic pass.
                try await Task.sleep(for: .milliseconds(2150))
            }
            try await check(304)
            await boundary.retryAdjustments()
            try await check(304)
            if fixed {
                boundary.setSpaceManagementEnabled(false)
                let moved = CGRect(x: x + 10, y: y + 10, width: 254, height: 180)
                try a.move(moved)
                try await wait("owner edit while disabled") { try a.frame() == moved }
                try await refresh([b, a])
                #expect(try a.frame() == moved)
            }
        }
    }
}
#endif
