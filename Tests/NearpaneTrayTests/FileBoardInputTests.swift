import AppKit
import SwiftUI
import Testing
@testable import NearpaneTray

/// The ordinary tests dispatch AppKit events through the installed production
/// board. The separately enabled desktop test also uses actual system pointer
/// state and CoreDrag; neither claims acceptance by an external application.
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
        let initial = input.convert(input.bounds, to: nil)
        let original = board.module.archivedFiles
        try board.send(.leftMouseDown, at: point)
        try #require(input.isHoldingPointer && board.session.interaction != nil)
        for index in 4...5 {
            await board.module.importFiles([board.sources[index]])
            board.hosting.layoutSubtreeIfNeeded()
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

    /// Opt in only on the same isolated macOS desktop used for native drag
    /// fixtures. It posts real system input; ordinary unit runs skip it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_FILE_BOARD_POINTER_FIXTURE"] == "1" &&
                   CGPreflightPostEventAccess(), "Requires an isolated desktop and event posting access"))
    func systemDragCancellationAndContextClicksKeepTheOriginalFile() async throws {
        _ = NSApplication.shared
        let policy = NSApp.activationPolicy()
        if policy == .prohibited { NSApp.setActivationPolicy(.accessory) }
        defer { if policy == .prohibited { NSApp.setActivationPolicy(policy) } }
        let board = try await Board()
        defer { board.close() }
        board.window.level = .floating
        board.window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        let file = try #require(board.module.archivedFiles.last)
        try await until("isolated source is active and visible") {
            board.window.isKeyWindow && (board.input(file.id)?.visibleRect.height ?? 0) > 40
        }
        let input = try #require(board.input(file.id))
        let local = board.point(input)
        let screen = board.window.convertPoint(toScreen: local)
        try #require(NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0) == board.window.windowNumber)
        let screenTop = try #require(NSScreen.screens.first).frame.maxY
        let start = CGPoint(x: screen.x, y: screenTop - screen.y)
        let finish = CGPoint(x: start.x + board.size.width, y: start.y + 12)
        let pasteboard = NSPasteboard(name: .drag)
        let before = pasteboard.changeCount
        let heldFrame = input.convert(input.bounds, to: nil)
        try await Self.systemDrag(from: start, to: finish) {
            try await until("physical fourth-file press reaches the native overlay") { input.isHoldingPointer }
            for index in 4...5 {
                await board.module.importFiles([board.sources[index]])
                board.hosting.layoutSubtreeIfNeeded()
                try #require(board.module.archivedFiles.count == index + 1)
                try #require(board.session.interaction?.projection.files.count == 4)
                try #require(input.convert(input.bounds, to: nil) == heldFrame)
            }
        }
        try await until("CoreDrag cancellation ends its retained gesture") {
            !input.isHoldingPointer && !input.isDragging && board.session.interaction == nil
        }
        #expect(pasteboard.changeCount != before)
        let advertised = try #require(pasteboard.string(forType: .fileURL))
        #expect(URL(string: advertised) == file.url)
        #expect(board.receiver.ids.isEmpty && board.module.archivedFiles.count == 6)

        let observation = MenuObservation()
        NotificationCenter.default.addObserver(observation, selector: #selector(MenuObservation.began),
            name: NSMenu.didBeginTrackingNotification, object: nil)
        defer { NotificationCenter.default.removeObserver(observation) }
        let latest = try #require(board.module.archivedFiles.first)
        try await until("latest file is visible for both context-click routes") {
            (board.input(latest.id)?.visibleRect.height ?? 0) > 40
        }
        let latestInput = try #require(board.input(latest.id))
        let contextScreen = board.window.convertPoint(toScreen: board.point(latestInput))
        let contextPoint = CGPoint(x: contextScreen.x, y: screenTop - contextScreen.y)
        for control in [false, true] {
            let count = observation.titles.count
            try await Self.systemContextClick(at: contextPoint, control: control)
            try await until("right-click / Control-click reaches an actual native menu") {
                observation.titles.count == count + 1
            }
            #expect(board.session.interaction == nil && !latestInput.isHoldingPointer)
            #expect(board.receiver.ids.isEmpty)
        }
    }

    private nonisolated static func systemDrag(from start: CGPoint, to finish: CGPoint,
        whileHeld: @MainActor @Sendable () async throws -> Void) async throws {
        let source = CGEventSource(stateID: .hidSystemState)
        func post(_ type: CGEventType, _ point: CGPoint) {
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            event?.post(tap: .cghidEventTap)
        }
        var release = start
        post(.mouseMoved, start)
        try await Task.sleep(for: .milliseconds(60))
        post(.leftMouseDown, start)
        defer { post(.leftMouseUp, release) }
        try await whileHeld()
        for index in 1...16 {
            let t = CGFloat(index) / 16
            release = CGPoint(x: start.x + (finish.x - start.x) * t, y: start.y + (finish.y - start.y) * t)
            post(.leftMouseDragged, release)
            try await Task.sleep(for: .milliseconds(20))
        }
        CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)?.post(tap: .cghidEventTap)
        try await Task.sleep(for: .milliseconds(100))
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
        defer { post(false) }
        try await Task.sleep(for: .milliseconds(100))
        post(false)
        try await Task.sleep(for: .milliseconds(100))
        CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)?.post(tap: .cghidEventTap)
        try await Task.sleep(for: .milliseconds(100))
    }
}
