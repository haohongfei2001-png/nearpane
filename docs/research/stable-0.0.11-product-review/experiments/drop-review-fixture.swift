// Compile on macOS: swiftc -parse-as-library drop-review-fixture.swift -o drop-review-fixture
// Run: ./drop-review-fixture /absolute/fresh/fixture-dir /absolute/fresh/output-dir
// Standalone, synthetic test data only. No product APIs, networking, or user-profile reads.
import AppKit
import CryptoKit
import Foundation

private enum ReviewFixture {
    static let names = ["review-alpha.txt", "review-beta.txt", "review-gamma.txt"]
    static func payload(_ index: Int) -> Data {
        Data("Nearpane independent review fixture\nitem=\(index + 1)\nname=\(names[index])\nThis is synthetic material for an explicitly initiated drag.\n".utf8)
    }
}

@MainActor
private final class DropReviewView: NSView, NSDraggingSource {
    let files: [URL]
    let output: URL
    private var pendingFiles: [URL] = []
    private var mouseOrigin = NSPoint.zero
    private var dragHasStarted = false
    private var receiving = false
    private var receiptNumber = 0
    private var status = "将 Nearpane 选中的文件拖到这里"

    override var isFlipped: Bool { true }
    private var allRect: NSRect { NSRect(x: 16, y: 12, width: bounds.width - 32, height: 28) }
    private func rowRect(_ index: Int) -> NSRect {
        NSRect(x: 16, y: 48 + CGFloat(index) * 27, width: bounds.width - 32, height: 23)
    }
    private var receiverRect: NSRect {
        NSRect(x: 16, y: 140, width: bounds.width - 32, height: max(58, bounds.height - 154))
    }

    init(files: [URL], output: URL) {
        self.files = files
        self.output = output
        super.init(frame: NSRect(x: 0, y: 0, width: 420, height: 220))
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityLabel("Nearpane 独立拖放验证。顶部拖出三份资料，中间每行可单独拖出，底部接收资料。")
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
        NSBezierPath(roundedRect: allRect, xRadius: 6, yRadius: 6).fill()
        text("拖出三份资料（3）", in: allRect.insetBy(dx: 9, dy: 4), bold: true)
        for (index, file) in files.enumerated() {
            text("\(index + 1). \(file.lastPathComponent)", in: rowRect(index).insetBy(dx: 9, dy: 3))
        }
        (receiving ? NSColor.controlAccentColor.withAlphaComponent(0.14) : NSColor.controlBackgroundColor).setFill()
        let box = NSBezierPath(roundedRect: receiverRect, xRadius: 7, yRadius: 7)
        box.fill()
        (receiving ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        box.lineWidth = receiving ? 2 : 1
        box.stroke()
        text("接收区", in: NSRect(x: receiverRect.minX + 10, y: receiverRect.minY + 8,
            width: receiverRect.width - 20, height: 20), bold: true)
        text(status, in: NSRect(x: receiverRect.minX + 10, y: receiverRect.minY + 31,
            width: receiverRect.width - 20, height: 22))
    }

    private func text(_ value: String, in rect: NSRect, bold: Bool = false) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        NSAttributedString(string: value, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: bold ? .semibold : .regular),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style
        ]).draw(in: rect)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        mouseOrigin = point
        dragHasStarted = false
        pendingFiles = []
        if allRect.contains(point) { pendingFiles = files }
        else if let index = files.indices.first(where: { rowRect($0).contains(point) }) {
            pendingFiles = [files[index]]
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragHasStarted, !pendingFiles.isEmpty else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - mouseOrigin.x, point.y - mouseOrigin.y) >= 4 else { return }
        dragHasStarted = true
        let selected = pendingFiles
        pendingFiles = []
        let items: [NSDraggingItem] = selected.enumerated().map { offset, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let preview = NSImage(size: NSSize(width: 280, height: 24))
            preview.lockFocus()
            NSColor.controlBackgroundColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 280, height: 24), xRadius: 5, yRadius: 5).fill()
            NSAttributedString(string: url.lastPathComponent, attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor
            ]).draw(at: NSPoint(x: 8, y: 5))
            preview.unlockFocus()
            item.setDraggingFrame(NSRect(x: point.x - 20 + CGFloat(offset) * 3,
                y: point.y - 10 + CGFloat(offset) * 3, width: 280, height: 24), contents: preview)
            return item
        }
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = .stack
        session.animatesToStartingPositionsOnCancelOrFail = true
        emit(["event": "source-drag-started", "count": selected.count,
              "filenames": selected.map(\.lastPathComponent)])
    }

    override func mouseUp(with event: NSEvent) { pendingFiles = [] }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        emit(["event": "source-drag-ended", "operation": operation.rawValue])
    }

    private func isReceivable(_ sender: NSDraggingInfo) -> Bool {
        receiverRect.contains(convert(sender.draggingLocation, from: nil)) &&
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        receiving = isReceivable(sender)
        needsDisplay = true
        return receiving ? .copy : []
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingEntered(sender)
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        receiving = false
        needsDisplay = true
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { isReceivable(sender) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        receiving = false
        defer { needsDisplay = true }
        guard isReceivable(sender) else { return false }
        let objects = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) ?? []
        let urls = objects.compactMap { ($0 as? NSURL).map { $0 as URL } }
        receiptNumber += 1
        let directory = output.appendingPathComponent("drop-" + UUID().uuidString.lowercased(), isDirectory: true)
        var rows: [[String: Any]] = []
        var errors: [String] = []
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            for (index, url) in urls.enumerated() {
                // Only the three synthetic fixture names are admitted. An unrelated
                // user file accidentally dropped here is not opened or copied.
                guard url.isFileURL, ReviewFixture.names.contains(url.lastPathComponent) else {
                    errors.append("unexpected-file-name")
                    continue
                }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true,
                      let size = values.fileSize, size <= 1_048_576 else {
                    errors.append("unsupported-or-oversized-file")
                    continue
                }
                let bytes = try Data(contentsOf: url)
                let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                let copyName = String(format: "%02d-", index + 1) + url.lastPathComponent
                try bytes.write(to: directory.appendingPathComponent(copyName), options: .withoutOverwriting)
                rows.append(["filename": url.lastPathComponent, "bytes": bytes.count,
                             "sha256": digest, "copy": directory.lastPathComponent + "/" + copyName])
            }
        } catch { errors.append("read-or-copy-failed") }
        let accepted = !rows.isEmpty && errors.isEmpty
        let receipt: [String: Any] = [
            "fixtureVersion": 1, "event": "received-drop", "round": receiptNumber,
            "accepted": accepted, "offeredCount": urls.count, "count": rows.count,
            "filenames": rows.compactMap { $0["filename"] as? String },
            "items": rows, "errors": errors
        ]
        do {
            let data = try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: output.appendingPathComponent("receipt-last.json"), options: .atomic)
            try data.write(to: output.appendingPathComponent(String(format: "receipt-%03d.json", receiptNumber)),
                           options: .withoutOverwriting)
        } catch {
            status = "收到 \(rows.count) 份；回执写入失败"
            emit(receipt)
            return false
        }
        status = accepted ? "最近收到 \(rows.count) 份资料（第 \(receiptNumber) 次）" : "收到 \(rows.count) 份；部分资料被拒绝"
        emit(receipt)
        return accepted
    }

    private func emit(_ value: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else { return }
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }
}

@MainActor
private final class ReviewDelegate: NSObject, NSApplicationDelegate {
    let files: [URL]
    let output: URL
    private var window: NSWindow?
    init(files: [URL], output: URL) { self.files = files; self.output = output }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let frame = NSRect(x: 950, y: 30, width: 420, height: 220)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Nearpane 独立拖放验证"
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isReleasedWhenClosed = false
        window.contentView = DropReviewView(files: files, output: output)
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
@MainActor
private struct DropReviewMain {
    static func main() {
        let args = CommandLine.arguments
        guard args.count == 3, args[1].hasPrefix("/"), args[2].hasPrefix("/"), args[1] != args[2] else {
            FileHandle.standardError.write(Data("Usage: drop-review-fixture absolute-fixture-directory absolute-output-directory\n".utf8))
            exit(2)
        }
        let fixture = URL(fileURLWithPath: args[1], isDirectory: true).standardizedFileURL
        let output = URL(fileURLWithPath: args[2], isDirectory: true).standardizedFileURL
        var files: [URL] = []
        do {
            try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            for index in ReviewFixture.names.indices {
                let url = fixture.appendingPathComponent(ReviewFixture.names[index])
                let bytes = ReviewFixture.payload(index)
                if FileManager.default.fileExists(atPath: url.path) {
                    guard try Data(contentsOf: url) == bytes else {
                        throw CocoaError(.fileWriteFileExists)
                    }
                } else { try bytes.write(to: url, options: .withoutOverwriting) }
                files.append(url)
            }
        } catch {
            FileHandle.standardError.write(Data("Unable to prepare the synthetic fixture directories. No existing file was overwritten.\n".utf8))
            exit(3)
        }
        let app = NSApplication.shared
        let delegate = ReviewDelegate(files: files, output: output)
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
