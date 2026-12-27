import AppKit
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct DotWebPanelTests {
    @Test func aSignedRehearsalCannotTakeOverTheDailyDotProfile() {
        let home = "/Users/example"
        for env in [[:], ["HOME": home], ["HOME": home + "/", "CFFIXED_USER_HOME": home]] {
            #expect(DotChromiumPanel.boardArguments(environment: env, accountHome: home) == ["--nearpane-board"])
        }
        for env in [["CFFIXED_USER_HOME": "/tmp/acceptance"], ["HOME": "/tmp/acceptance"],
                    ["HOME": home, "CFFIXED_USER_HOME": "/tmp/acceptance"], ["HOME": ""]] {
            #expect(DotChromiumPanel.boardArguments(environment: env, accountHome: home)
                == ["--nearpane-board", "--nearpane-isolated"])
        }
    }

    @Test func hidingShortcutSuspendsTheBoardWithoutDiscardingTheWebSession() async {
        @MainActor final class Recorder: DotPanelLifecycle {
            var events: [String] = []
            func hide() { events.append("hide") }
            func stop() { events.append("stop") }
        }
        _ = NSApplication.shared
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let controller = EdgeWindowController(host: host)
        let renderer = Recorder()
        let panels = DisplayPanels(host: host, primary: controller, dotPanel: renderer, present: { _ in })
        defer { panels.stop(); controller.close(); host.stop() }
        for visible in [true, false, true] {
            let changed = await host.setShowsDotShortcut(visible)
            #expect(changed)
            panels.update(screens: [])
        }
        #expect(renderer.events == ["hide"])
        panels.setSuspended(true)
        #expect(renderer.events == ["hide", "hide"])
        panels.withdrawForTermination()
        #expect(renderer.events.last == "stop")
    }

    private func fill(_ pipe: Pipe) throws -> Int {
        let fd = pipe.fileHandleForWriting.fileDescriptor
        try #require(fcntl(fd, F_GETFL) & O_NONBLOCK != 0)
        var total = 0
        for size in [512, 1] {
            let bytes = [UInt8](repeating: 0x20, count: size)
            while total < 2_000_000 {
                let n = Darwin.write(fd, bytes, size)
                if n == -1 { try #require(errno == EAGAIN); break }
                try #require(n > 0)
                total += n
            }
        }
        try #require(total > 0 && total < 2_000_000)
        return total
    }

    private func readAvailable(_ pipe: Pipe) throws -> (Data, Bool) {
        let fd = pipe.fileHandleForReading.fileDescriptor
        try #require(fcntl(fd, F_SETFL, O_NONBLOCK) == 0)
        var bytes = [UInt8](repeating: 0, count: 4096)
        var result = Data()
        while true {
            let n = Darwin.read(fd, &bytes, 4096)
            if n == 0 { return (result, true) }
            if n == -1 { try #require(errno == EAGAIN); return (result, false) }
            result.append(contentsOf: bytes.prefix(n))
        }
    }

    @Test func stalledRendererCoalescesFramesButKeepsTheVoiceStopBoundary() async throws {
        let pipe = Pipe()
        let channel = try #require(DotBoardCommands(pipe.fileHandleForWriting) { Issue.record("unexpected renderer failure") })
        defer { channel.close() }
        for turn in 1...2 {
            let size = try fill(pipe)
            try #require(channel.send("board 1 2 300 400"))
            try #require(channel.send("hide"))
            for x in 1...2000 {
                guard channel.send("board \(x) \(turn) 310 410") else { Issue.record("lost frame"); return }
            }
            let blocked = try readAvailable(pipe)
            #expect(blocked.0.count == size && !blocked.1)
            let expected = Data("hide\nboard 2000 \(turn) 310 410\n".utf8)
            var bytes = Data()
            for _ in 0..<100 where bytes.count < expected.count {
                try await Task.sleep(for: .milliseconds(5))
                bytes.append(try readAvailable(pipe).0)
            }
            #expect(bytes == expected)
        }
        channel.close(quit: true)
        try await Task.sleep(for: .milliseconds(20))
        #expect(try readAvailable(pipe).0 == Data("quit\n".utf8))
    }

    @Test func rendererBackpressureCannotVetoQuitAndDeadReaderDoesNotRaiseSIGPIPE() async throws {
        let pipe = Pipe()
        let channel = try #require(DotBoardCommands(pipe.fileHandleForWriting) { Issue.record("late failure") })
        let size = try fill(pipe)
        try #require(channel.send("board 0 0 300 400"))
        channel.close(quit: true)
        #expect(!channel.send("hide"))
        let bytes = try readAvailable(pipe)
        #expect(bytes.0.count == size)
        var eof = bytes.1
        for _ in 0..<100 where !eof {
            try await Task.sleep(for: .milliseconds(5))
            let next = try readAvailable(pipe)
            #expect(next.0.isEmpty)
            eof = next.1
        }
        #expect(eof)
        let other = Pipe()
        let dead = try #require(DotBoardCommands(other.fileHandleForWriting) { Issue.record("synchronous failure") })
        try other.fileHandleForReading.close()
        #expect(!dead.send("board 0 0 300 400"))
        dead.close()
    }

    @Test func onlyUseBundledRendererAndRejectInvalidFrames() {
        #expect(DotChromiumPanel.executable(in: .main) == nil)
        for size in [CGSize(width: 127, height: 400), CGSize(width: 240, height: 57),
                     CGSize(width: 8200, height: 500), CGSize(width: 200, height: CGFloat.infinity)] {
            #expect(DotChromiumPanel.boardCommand(.init(origin: .zero, size: size), desktopTop: 900) == nil)
        }
    }

    @Test(arguments: [68.0, 124, 144, 163, 182, 240, 280])
    func dotAcceptsTheWholeViewportAtEveryRailStop(height: CGFloat) {
        let rect = CGRect(x: 0, y: 8, width: 236, height: height - 10)
        #expect(DotChromiumPanel.boardCommand(rect, desktopTop: height)
                == "board 0 2 236 \(Int(height) - 10)")
    }

    @Test func oldBrowserSelectionCannotReenableExternalLaunch() throws {
        var config = HostConfiguration()
        config.showsDotShortcut = true
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])
        for old in [true, false] {
            json["dotUsesDefaultBrowser"] = old
            let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONSerialization.data(withJSONObject: json))
            #expect(decoded.showsDotShortcut)
            let saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any])
            #expect(saved["dotUsesDefaultBrowser"] == nil)
        }
    }

    @Test(arguments: [188.0, 240, 350, 480, 680])
    func frameTracksBoardWidthOnDisplaysLeftOfThePrimary(width: CGFloat) {
        let rect = CGRect(x: -width, y: 120, width: width, height: 540)
        #expect(DotChromiumPanel.boardCommand(rect, desktopTop: 900)
                == "board -\(Int(width)) 240 \(Int(width)) 540")
    }

    @Test func boardIsBoundedOnEveryEdgeAndDoesNotSpendAnOverflowSlot() throws {
        let id = DualSurfacePolicy.dot
        for edge in [SurfaceEdge.left, .right, .top, .bottom] {
            for column in [nil, SurfaceEdge.left, .right] {
                let horizontal = edge.isHorizontal && column == nil
                let w = horizontal ? 800.0 : 240
                let h = horizontal ? 300.0 : 540
                let layout = DualSurfaceLayout(width: w, height: h, settings: .init(), content: .full,
                    enabledModuleIDs: [], favoriteButtonCount: 0, activeModuleID: id,
                    showsDotShortcut: true, edge: edge, viewport: .init(width: w, height: h, column: column))
                let board = try #require(layout.buttonBoard)
                let rect = try #require(layout.content.frame(for: id))
                #expect(layout.activeModuleID == id && layout.overflowBoard == nil)
                #expect(rect.width == 240 && rect.height == (column == nil ? 144 : 240))
                if column != nil { #expect(rect.height == board.height && rect.y == board.y) }
                #expect(rect.x >= 0 && rect.y >= 0 && rect.x + rect.width <= layout.width &&
                        rect.y + rect.height <= layout.height)
                #expect(rect.x >= board.x + board.width || rect.y >= board.y + board.height ||
                        rect.x + rect.width <= board.x || rect.y + rect.height <= board.y)
            }
        }
        #expect(DotChromiumPanel.boardCommand(.init(x: -480, y: 90, width: 240, height: 540),
                                               desktopTop: 900) == "board -480 270 240 540")
        #expect(DotChromiumPanel.boardCommand(.zero, desktopTop: 900) == nil)
    }
}
