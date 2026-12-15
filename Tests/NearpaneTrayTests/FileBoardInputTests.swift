import AppKit
import CryptoKit
import Darwin
import SwiftUI
import Testing
@testable import NearpaneTray

/// The ordinary tests dispatch AppKit events through the installed production
/// board. The separately enabled desktop test also uses actual system pointer
/// state and CoreDrag, including receipts from the independent drop fixture.
@MainActor @Suite(.serialized)
struct FileBoardInputTests {
    @MainActor private final class Receiver: SavedFileAttaching {
        var ids: [UUID] = []
        var pending = false
        var tasks: [Task<SavedFileAttachmentOutcome, Error>] = []
        func prepare() {}
        func attach(_ file: SavedTrayFile, root: URL, eventUptime: TimeInterval) throws -> Task<SavedFileAttachmentOutcome, Error> {
            ids.append(file.id)
            let hold = pending
            let task = Task<SavedFileAttachmentOutcome, Error> {
                if hold { try await Task.sleep(for: .seconds(60)) }
                return .submitted
            }
            tasks.append(task)
            return task
        }
        func attach(_ file: SavedTrayFile, root: URL, eventUptime: TimeInterval,
                    progress: SavedFileAttachmentProgress) throws -> Task<SavedFileAttachmentOutcome, Error> {
            progress.prepare()
            return try attach(file, root: root, eventUptime: eventUptime)
        }
    }

    @MainActor private final class Board {
        let root: URL
        let sources: [URL]
        let receiver: Receiver
        let module: FileTrayModule
        let session = FileBoardSession()
        let window: NSWindow
        let hosting: NSHostingView<AnyView>
        let size: CGSize

        init(size: CGSize = CGSize(width: 248, height: 144)) async throws {
            _ = NSApplication.shared
            self.size = size
            let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
                .appendingPathComponent("Nearpane-file-press-" + UUID().uuidString)
            root = directory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let sources = (0..<6).map { directory.appendingPathComponent("source-\($0).txt") }
            self.sources = sources
            for url in sources { try Data(url.lastPathComponent.utf8).write(to: url) }
            let receiver = Receiver()
            self.receiver = receiver
            let module = FileTrayModule(store: TrayFileStore(root: directory.appendingPathComponent("saved")),
                                    attachmentService: receiver)
            self.module = module
            let frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
            self.window = window
            window.isReleasedWhenClosed = false
            let hosting = NSHostingView(rootView: AnyView(Color.clear))
            self.hosting = hosting
            hosting.sizingOptions = []; hosting.frame = frame
            window.contentView = hosting
            try module.start()
            await module.importFiles(Array(sources.prefix(4)))
            mount()
            window.center(); window.orderFront(nil)
        }
        func mount() {
            hosting.rootView = AnyView(FileTraySurface(module, session: session)
                .frame(width: size.width, height: size.height)
                .environment(\.accessibilityEnabled, true).transaction { $0.disablesAnimations = true })
        }
        func close() {
            hosting.rootView = AnyView(Color.clear)
            window.orderOut(nil); window.close(); module.stop()
            try? FileManager.default.removeItem(at: root)
        }
        func views(_ parent: NSView) -> [NSView] { [parent] + parent.subviews.flatMap(views) }
        func input(_ id: UUID) -> FileBoardInput.HitView? {
            hosting.layoutSubtreeIfNeeded()
            return views(hosting).compactMap { $0 as? FileBoardInput.HitView }.first { $0.file?.id == id }
        }
        func point(_ input: NSView) -> CGPoint { input.convert(CGPoint(x: input.bounds.midX, y: input.bounds.midY), to: nil) }
        func event(_ type: NSEvent.EventType, at point: CGPoint, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        }
        func send(_ type: NSEvent.EventType, at point: CGPoint) throws { NSApp.sendEvent(try event(type, at: point)) }
        func requireTarget(_ input: FileBoardInput.HitView, at point: CGPoint) throws {
            let location = hosting.superview?.convert(point, from: nil) ?? point
            try #require(hosting.hitTest(location) === input, "The production native overlay must own this point")
            try #require(input.window === window && input.visibleRect.height > 40)
        }
    }

    private func until(_ stage: String, _ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while !ready(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(15)) }
        try #require(ready(), "File board pointer: \(stage)")
    }

    @Test(arguments: [CGSize(width: 248, height: 144), CGSize(width: 216, height: 248)], [false, true])
    func fourthFileStaysUnderTheHeldPointerWhileFifthAndSixthAreSaved(size: CGSize, outside: Bool) async throws {
        let board = try await Board(size: size)
        defer { board.close() }
        let file = try #require(board.module.archivedFiles.last)
        try await until("fourth file is mounted") { board.input(file.id)?.visibleRect.height ?? 0 > 40 }
        let input = try #require(board.input(file.id))
        let point = board.point(input)
        try board.requireTarget(input, at: point)
        var releaseCount: UInt32 = 0
        input.mouseReleaseCount = { releaseCount }
        let initial = input.convert(input.bounds, to: nil)
        let original = board.module.archivedFiles
        try board.send(.leftMouseDown, at: point)
        try #require(input.isHoldingPointer && board.session.interaction != nil)
        for index in 4...5 {
            // The WindowServer may see mouse-up before AppKit dispatches it.
            // Publish the second arrival in that gap through the real view
            // update path, then deliver mouseUp below as the user's click.
            if index == 5 { releaseCount += 1 }
            await board.module.importFiles([board.sources[index]])
            board.hosting.layoutSubtreeIfNeeded()
            if index == 5 {
                // Some SwiftUI versions coalesce equal representable inputs.
                // Deliver that production configuration callback explicitly so
                // this counted-but-not-yet-dispatched mouseUp cannot be missed.
                let projection = try #require(board.session.interaction?.projection)
                input.configure(file: file, module: board.module, session: board.session,
                    projection: projection, onContentUse: {}, onPreview: {})
                #expect(input.isHoldingPointer)
                // A tiny queued mouseDragged before that mouseUp must not
                // turn harmless pointer jitter into cancellation either.
                try board.send(.leftMouseDragged, at: CGPoint(x: point.x + 1, y: point.y))
                #expect(input.isHoldingPointer && !input.isDragging)
            }
            #expect(board.module.archivedFiles.count == index + 1) // Saving is never deferred.
            #expect(board.session.interaction?.projection.files == original)
            #expect(board.input(file.id) === input)
            #expect(input.convert(input.bounds, to: nil) == initial)
            try board.requireTarget(input, at: point)
            #expect(board.receiver.ids.isEmpty)
        }
        try board.send(.leftMouseUp, at: outside ? CGPoint(x: -12, y: -12) : point)
        try await until("release retires the projection and attachment") {
            board.hosting.layoutSubtreeIfNeeded()
            return board.session.interaction == nil && board.module.attachments == 0
        }
        #expect(board.receiver.ids == (outside ? [] : [file.id]))
        #expect(!input.isHoldingPointer && board.module.archivedFiles.count == 6)
        let latest = try #require(board.module.archivedFiles.first)
        try await until("the new latest file is visible after release") {
            board.input(latest.id)?.visibleRect.height ?? 0 > 40
        }
    }

    @Test(arguments: ["remove", "rename", "replace"])
    func aChangedHeldCopyCannotAttachOrExportAReplacement(change: String) async throws {
        let board = try await Board()
        defer { board.close() }
        let file = try #require(board.module.archivedFiles.last)
        try await until("copy is mounted") { board.input(file.id) != nil }
        let input = try #require(board.input(file.id))
        let point = board.point(input)
        try board.requireTarget(input, at: point)
        let writer = FileBoardPasteboardWriter(file: file, root: board.module.savedFilesDirectory)
        try #require(writer.pasteboardPropertyList(forType: .fileURL) != nil)
        try board.send(.leftMouseDown, at: point)
        if change == "remove" {
            board.module.moveSavedFileToTrash = { try FileManager.default.removeItem(at: $0) }
            #expect(await board.module.removeFiles([file.id]) == [file.id])
        } else if change == "rename" {
            #expect(await board.module.renameFile(file, to: "renamed.txt"))
        } else {
            try Data("replacement, not the held copy".utf8).write(to: file.url, options: .atomic)
        }
        #expect(board.session.interaction?.projection.files.contains(file) == true)
        #expect(writer.pasteboardPropertyList(forType: .fileURL) == nil)
        try board.send(.leftMouseUp, at: point)
        try await until("changed copy releases the frozen board") { board.session.interaction == nil }
        #expect(board.receiver.ids.isEmpty && board.module.attachmentProgress[file.id] == nil)
        let source = try #require(file.importedFrom)
        #expect(try Data(contentsOf: source) == Data(source.lastPathComponent.utf8))
    }

    @Test(arguments: [false, true])
    func leavingOrOrderingOutTheBoardRetiresThePressWithoutActivation(orderOut: Bool) async throws {
        let board = try await Board()
        defer { board.close() }
        let file = try #require(board.module.archivedFiles.last)
        try await until("copy is mounted") { board.input(file.id) != nil }
        let input = try #require(board.input(file.id))
        let point = board.point(input)
        try board.send(.leftMouseDown, at: point)
        try #require(board.session.interaction != nil)
        if orderOut { board.window.orderOut(nil) }
        else { board.hosting.rootView = AnyView(Color.clear.frame(width: board.size.width, height: board.size.height)) }
        try await until("the abandoned press retires") {
            board.hosting.layoutSubtreeIfNeeded()
            return board.session.interaction == nil && !input.isHoldingPointer
        }
        await board.module.importFiles(Array(board.sources.suffix(2)))
        board.mount(); board.window.orderFront(nil)
        let latest = try #require(board.module.archivedFiles.first)
        try await until("returning observes arrivals") { board.input(latest.id)?.visibleRect.height ?? 0 > 40 }
        try board.send(.leftMouseUp, at: point)
        #expect(board.receiver.ids.isEmpty && board.session.interaction == nil)
    }

    @Test func nativeMenuRetainsQuickLookAndOnlyCancelsItsOriginalRequest() async throws {
        let board = try await Board()
        defer { board.close() }
        let file = try #require(board.module.archivedFiles.last)
        try await until("menu source is mounted") { board.input(file.id) != nil }
        let input = try #require(board.input(file.id))
        let point = board.point(input)
        try board.requireTarget(input, at: point)
        let event = try board.event(.rightMouseDown, at: point)
        let menu = try #require(input.menu(for: event))
        #expect(menu.items.map(\.title) == ["快速查看保存副本"])
        menu.performActionForItem(at: 0)
        typealias Native = TrayCaptureSessionTests
        func preview() -> NSWindow? {
            NSApp.windows.first { $0.isVisible && Native.accessibilityNode("file-quick-look-close", in: $0) != nil }
        }
        try await until("native menu opens the production saved-copy preview") { preview() != nil }
        let previewWindow = try #require(preview())
        let close = try #require(Native.accessibilityNode("file-quick-look-close", in: previewWindow))
        #expect(Native.accessibilityPress(close))
        try await until("preview closes without attaching") { preview() == nil }
        #expect(board.receiver.ids.isEmpty)
        board.receiver.pending = true
        try board.send(.leftMouseDown, at: point); try board.send(.leftMouseUp, at: point)
        try await until("first request can be cancelled") { board.module.attachmentProgress[file.id]?.canCancel == true }
        let oldProgress = try #require(board.module.attachmentProgress[file.id])
        let oldMenu = try #require(input.menu(for: event))
        #expect(oldMenu.items.map(\.title) == ["快速查看保存副本", "取消此次附加"])
        oldMenu.performActionForItem(at: 1)
        try await until("first request finishes cancellation") { board.module.attachments == 0 }
        try board.send(.leftMouseDown, at: point); try board.send(.leftMouseUp, at: point)
        try await until("second request can be cancelled") { board.module.attachmentProgress[file.id]?.canCancel == true }
        let nextProgress = try #require(board.module.attachmentProgress[file.id])
        #expect(oldProgress !== nextProgress)
        oldMenu.performActionForItem(at: 1)
        #expect(nextProgress.canCancel && board.receiver.tasks.last?.isCancelled == false)
        let currentMenu = try #require(input.menu(for: event))
        currentMenu.performActionForItem(at: 1)
        try await until("current request cancels normally") { board.module.attachments == 0 }
        #expect(board.receiver.ids == [file.id, file.id])
    }

    @Test func nativeWriterKeepsTheExistingOwnedFileURLRepresentation() async throws {
        let board = try await Board()
        defer { board.close() }
        let file = try #require(board.module.archivedFiles.first)
        let writer = FileBoardPasteboardWriter(file: file, root: board.module.savedFilesDirectory)
        let pasteboard = NSPasteboard(name: .init("Nearpane-file-writer-" + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        #expect(writer.writableTypes(for: pasteboard) == [.fileURL])
        #expect(writer.writingOptions(forType: .fileURL, pasteboard: pasteboard) == .promised)
        #expect(pasteboard.writeObjects([writer]))
        let value = try #require(pasteboard.string(forType: .fileURL))
        #expect(URL(string: value) == file.url && URL(string: value) != file.importedFrom)
        #expect(writer.pasteboardPropertyList(forType: .string) == nil)
        #expect(await board.module.renameFile(file, to: "later-name.txt"))
        #expect(writer.pasteboardPropertyList(forType: .fileURL) == nil)
    }

    @MainActor private final class MenuObservation: NSObject {
        var titles: [[String]] = []
        @objc func began(_ notification: Notification) {
            guard let menu = notification.object as? NSMenu,
                  menu.items.contains(where: { $0.title == "快速查看保存副本" }) else { return }
            titles.append(menu.items.map(\.title))
        }
    }

    @MainActor private final class FileURLControl: NSView, NSDraggingSource {
        let file: URL
        private var down: NSEvent?
        init(file: URL, frame: CGRect) { self.file = file; super.init(frame: frame) }
        required init?(coder: NSCoder) { nil }
        override func mouseDown(with event: NSEvent) { down = event }
        override func mouseUp(with event: NSEvent) { down = nil }
        override func mouseDragged(with event: NSEvent) {
            guard let down else { return }
            self.down = nil
            let item = NSDraggingItem(pasteboardWriter: file as NSURL)
            item.setDraggingFrame(bounds, contents: NSImage(systemSymbolName: "doc", accessibilityDescription: nil))
            beginDraggingSession(with: [item], event: down, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    }

    /// The existing drop fixture publishes its own PID, window, visit and byte
    /// receipts. These reads never synthesize a destination callback.
    private struct DropEvidence: Sendable {
        let directory: URL, run: String
        let pid: Int32, windowNumber: Int

        nonisolated static func json(_ url: URL) -> [String: Any]? {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        nonisolated var state: [String: Any]? {
            guard let value = Self.json(directory.appendingPathComponent("state.json")),
                  value["run"] as? String == run, value["pid"] as? Int32 == pid,
                  value["windowNumber"] as? Int == windowNumber else { return nil }
            return value
        }
        nonisolated var round: Int? { state?["rounds"] as? Int }
        nonisolated var area: CGRect? {
            guard let state, state["acceptingDrops"] as? Bool == true,
                  let view = state["receiver"] as? [String: Any],
                  let frame = view["appKit"] as? [String: NSNumber],
                  let x = frame["x"], let y = frame["y"], let w = frame["width"], let h = frame["height"] else { return nil }
            return CGRect(x: x.doubleValue, y: y.doubleValue, width: w.doubleValue, height: h.doubleValue)
        }
        nonisolated func receipt(_ round: Int) -> [String: Any]? {
            let name = String(format: "drop-%@-%04d.json", run, round)
            guard let value = Self.json(directory.appendingPathComponent(name)),
                  value["run"] as? String == run, value["round"] as? Int == round else { return nil }
            return value
        }
        nonisolated func events(_ round: Int) -> [[String: Any]] {
            guard let data = try? Data(contentsOf: directory.appendingPathComponent("events-" + run + ".jsonl")) else { return [] }
            return data.split(separator: 0x0a).compactMap {
                try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any]
            }.filter { $0["run"] as? String == run && $0["round"] as? Int == round }
        }
        nonisolated func entered(_ round: Int) -> Bool {
            events(round).contains {
                $0["event"] as? String == "receiverEntered" && $0["accepting"] as? Bool == true &&
                ($0["offeredTypes"] as? [String])?.contains(NSPasteboard.PasteboardType.fileURL.rawValue) == true
            }
        }
        nonisolated func endedVisit(_ round: Int) -> Bool {
            events(round).contains { ["receiverExited", "drop"].contains($0["event"] as? String ?? "") }
        }
    }

    /// Opt in only on the same isolated macOS desktop used for native drag
    /// fixtures. An explicit opt-in must fail visibly if its prerequisites are
    /// missing, rather than silently passing a run with this scenario skipped.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_FILE_BOARD_POINTER_FIXTURE"] == "1",
                   "Posts real system input on an isolated macOS desktop"))
    func systemDragReceiverCancellationAndContextClicksKeepTheOriginalFile() async throws {
        _ = NSApplication.shared
        try #require(CGPreflightPostEventAccess(), "Grant event posting to the actual nearpane-native-test-host before this opt-in run")
        try #require(NSScreen.screens.count == 1 && NSEvent.pressedMouseButtons == 0,
                     "This pointer fixture requires one isolated, idle display")
        let screen = try #require(NSScreen.screens.first)
        let environment = ProcessInfo.processInfo.environment
        let binary = try #require(environment["NEARPANE_ARCHIVE_DRAG_FIXTURE"],
            "Build scripts/acceptance/stable-maturity/drop-fixture.swift and provide its executable path")
        try #require(binary.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: binary))
        let savedPointer = CGEvent(source: nil)?.location
        defer { if let savedPointer { CGWarpMouseCursorPosition(savedPointer) } }
        let policy = NSApp.activationPolicy()
        if policy == .prohibited { NSApp.setActivationPolicy(.accessory) }
        defer { if policy == .prohibited { NSApp.setActivationPolicy(policy) } }
        let parent = environment["NEARPANE_FILE_BOARD_EVIDENCE_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory
        let output = parent.appendingPathComponent("Nearpane-file-board-drag-" + UUID().uuidString, isDirectory: true)
        defer { if environment["NEARPANE_FILE_BOARD_EVIDENCE_DIR"] == nil { try? FileManager.default.removeItem(at: output) } }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = [output.path]
        process.environment = environment.merging(["NEARPANE_ARCHIVE_TEST_RECEIVER": "1"]) { _, value in value }
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let state = output.appendingPathComponent("state.json")
        try await until("independent receiver publishes its real window") { DropEvidence.json(state) != nil }
        let initial = try #require(DropEvidence.json(state))
        let receiver = DropEvidence(directory: output, run: try #require(initial["run"] as? String),
            pid: try #require(initial["pid"] as? Int32), windowNumber: try #require(initial["windowNumber"] as? Int))
        try #require(receiver.pid == process.processIdentifier && receiver.pid != getpid())
        print("FILE_BOARD_NATIVE_RECEIVER pid=\(receiver.pid) run=\(receiver.run) evidence=\(output.path)")

        @MainActor func transfer(from point: CGPoint, in window: NSWindow, cancel: Bool,
            whileHeld: (@MainActor @Sendable () async throws -> Void)? = nil) async throws -> Int {
            var target: CGPoint?
            try await until("both native endpoints are exposed before this one gesture") {
                guard process.isRunning, let area = receiver.area?.insetBy(dx: 18, dy: 18),
                      !area.isEmpty, screen.visibleFrame.contains(area),
                      NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == window.windowNumber else { return false }
                let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]]
                guard windows?.contains(where: {
                    $0[kCGWindowNumber as String] as? Int == receiver.windowNumber &&
                    $0[kCGWindowOwnerPID as String] as? Int32 == receiver.pid
                }) == true else { return false }
                for x: CGFloat in [0.5, 0.1, 0.9] {
                    let probe = CGPoint(x: area.minX + area.width * x, y: area.midY)
                    if !window.frame.contains(probe),
                       NSWindow.windowNumber(at: probe, belowWindowWithWindowNumber: 0) == receiver.windowNumber {
                        target = probe; return true
                    }
                }
                return false
            }
            let destination = try #require(target)
            let round = try #require(receiver.round) + 1
            try #require(NSEvent.pressedMouseButtons == 0)
            try await Self.systemDrag(from: CGPoint(x: point.x, y: screen.frame.maxY - point.y),
                to: CGPoint(x: destination.x, y: screen.frame.maxY - destination.y), cancel: cancel,
                entered: { receiver.entered(round) }, whileHeld: whileHeld)
            return round
        }
        @MainActor func verifyDelivery(_ round: Int, file: SavedTrayFile) async throws {
            try await until("independent receiver finishes reading the actual file URL") {
                guard let status = receiver.receipt(round)?["verification"] as? String else { return false }
                return status != "pending"
            }
            let result = try #require(receiver.receipt(round))
            let facts = try #require(result["files"] as? [[String: Any]])
            try #require(result["accepted"] as? Bool == true && result["verification"] as? String == "complete" && facts.count == 1)
            let bytes = try Data(contentsOf: file.url)
            let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            #expect(facts[0]["receivedType"] as? String == NSPasteboard.PasteboardType.fileURL.rawValue)
            let receivedURL = try #require(facts[0]["url"] as? String)
            #expect(URL(string: receivedURL) == file.url)
            #expect(facts[0]["sha256"] as? String == hash)
            #expect((facts[0]["byteCount"] as? NSNumber)?.int64Value == Int64(bytes.count))
            #expect(facts[0]["readError"] is NSNull)
            print("FILE_BOARD_NATIVE_DELIVERY round=\(round) savedURL=\(file.url.absoluteString) sha256=\(hash)")
        }

        for cancel in [false, true] {
            let board = try await Board()
            defer { board.close() }
            board.window.level = .floating
            board.window.setFrameOrigin(CGPoint(x: screen.visibleFrame.minX + 12,
                y: screen.visibleFrame.midY - board.window.frame.height / 2))
            try #require(screen.visibleFrame.contains(board.window.frame))
            board.window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            let file = try #require(board.module.archivedFiles.last)
            if !cancel {
                // A plain AppKit file-URL source must reach this exact external
                // receiver before any production-source result is interpreted.
                let control = FileURLControl(file: file.url, frame: board.hosting.frame)
                board.window.contentView = control
                try await until("positive control is key") { board.window.isKeyWindow }
                let point = board.window.convertPoint(toScreen: board.point(control))
                let round = try await transfer(from: point, in: board.window, cancel: false)
                try await verifyDelivery(round, file: file)
                board.window.contentView = board.hosting; board.mount()
            }
            try await until("the fourth production tile is visible") { (board.input(file.id)?.visibleRect.height ?? 0) > 40 }
            let input = try #require(board.input(file.id))
            let local = board.point(input)
            try board.requireTarget(input, at: local)
            let point = board.window.convertPoint(toScreen: local)
            let heldFrame = input.convert(input.bounds, to: nil)
            let round = try await transfer(from: point, in: board.window, cancel: cancel) {
                try await until("physical press reaches the production tile") { input.isHoldingPointer }
                for index in 4...5 {
                    await board.module.importFiles([board.sources[index]])
                    board.hosting.layoutSubtreeIfNeeded()
                    try #require(board.module.archivedFiles.count == index + 1)
                    try #require(board.session.interaction?.projection.files.count == 4)
                    try #require(input.convert(input.bounds, to: nil) == heldFrame)
                    try board.requireTarget(input, at: local)
                }
            }
            try await until("native source completion retires its projection") {
                !input.isHoldingPointer && !input.isDragging && board.session.interaction == nil
            }
            if cancel {
                try await until("cancelled drag leaves the external receiver") { receiver.endedVisit(round) }
                #expect(receiver.entered(round) && receiver.round == round)
                #expect(receiver.receipt(round)?["accepted"] as? Bool != true)
                #expect(receiver.events(round).allSatisfy { $0["accepted"] as? Bool != true })
                #expect((receiver.state?["pendingHashes"] as? Int) == 0)
                print("FILE_BOARD_NATIVE_CANCEL round=\(round) entered=true sourceEnded=true accepted=false")
            } else { try await verifyDelivery(round, file: file) }
            #expect(board.receiver.ids.isEmpty && board.module.archivedFiles.count == 6)
            #expect(FileManager.default.fileExists(atPath: file.url.path))

            guard cancel else { continue }
            let observation = MenuObservation()
            NotificationCenter.default.addObserver(observation, selector: #selector(MenuObservation.began),
                name: NSMenu.didBeginTrackingNotification, object: nil)
            defer { NotificationCenter.default.removeObserver(observation) }
            board.window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            let latest = try #require(board.module.archivedFiles.first)
            try await until("latest file is ready for both context-click routes") {
                board.window.isKeyWindow && (board.input(latest.id)?.visibleRect.height ?? 0) > 40
            }
            let latestInput = try #require(board.input(latest.id))
            let contextScreen = board.window.convertPoint(toScreen: board.point(latestInput))
            let contextPoint = CGPoint(x: contextScreen.x, y: screen.frame.maxY - contextScreen.y)
            for control in [false, true] {
                let count = observation.titles.count
                try #require(NSWindow.windowNumber(at: contextScreen, belowWindowWithWindowNumber: 0) == board.window.windowNumber)
                try await Self.systemContextClick(at: contextPoint, control: control)
                try await until("right-click / Control-click reaches an actual native menu") { observation.titles.count == count + 1 }
                #expect(board.session.interaction == nil && !latestInput.isHoldingPointer)
                #expect(board.receiver.ids.isEmpty)
            }
            #expect(board.receiver.ids.isEmpty)
        }
    }

    private nonisolated static func systemDrag(from start: CGPoint, to finish: CGPoint,
        cancel: Bool, entered: @Sendable () -> Bool,
        whileHeld: (@MainActor @Sendable () async throws -> Void)?) async throws {
        let source = CGEventSource(stateID: .hidSystemState)
        func post(_ type: CGEventType, _ point: CGPoint) {
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            event?.post(tap: .cghidEventTap)
        }
        var release = start
        var finished = false
        post(.mouseMoved, start)
        try await Task.sleep(for: .milliseconds(60))
        post(.leftMouseDown, start)
        defer {
            if !finished {
                CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)?.post(tap: .cghidEventTap)
                CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)?.post(tap: .cghidEventTap)
                release = finish // Never turn a failed setup into a click.
            }
            post(.leftMouseUp, release)
        }
        if let whileHeld { try await whileHeld() }
        else { try await Task.sleep(for: .milliseconds(100)) }
        for index in 1...16 {
            let t = CGFloat(index) / 16
            release = CGPoint(x: start.x + (finish.x - start.x) * t, y: start.y + (finish.y - start.y) * t)
            post(.leftMouseDragged, release)
            try await Task.sleep(for: .milliseconds(20))
        }
        // Read the independent process's visit while CoreDrag is tracking.
        // Do not await a main-actor callback inside that native tracking loop.
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while !entered(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(entered(), "The actual receiver must advertise acceptance before drop or Escape")
        if cancel {
            CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)?.post(tap: .cghidEventTap)
            CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)?.post(tap: .cghidEventTap)
            try await Task.sleep(for: .milliseconds(100))
        }
        finished = true
    }

    private nonisolated static func systemContextClick(at point: CGPoint, control: Bool) async throws {
        let source = CGEventSource(stateID: .hidSystemState)
        func post(_ down: Bool) {
            let type: CGEventType = control ? (down ? .leftMouseDown : .leftMouseUp)
                : (down ? .rightMouseDown : .rightMouseUp)
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point,
                mouseButton: control ? .left : .right)
            event?.flags = control ? .maskControl : []
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            event?.post(tap: .cghidEventTap)
        }
        post(true)
        var held = true
        defer { if held { post(false) } }
        try await Task.sleep(for: .milliseconds(100))
        post(false)
        held = false
        try await Task.sleep(for: .milliseconds(100))
        CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)?.post(tap: .cghidEventTap)
        try await Task.sleep(for: .milliseconds(100))
    }
}
