// Build: xcrun swiftc -parse-as-library -swift-version 6 drop-fixture.swift -o drop-fixture
// Run:   ./drop-fixture /absolute/output/directory
// No input automation or product paths. state.json publishes global AppKit and
// Quartz point rectangles; the checkbox switches acceptance. Each visit/drop
// and native source completion is recorded in events-<run>.jsonl. File URL and
// original PNG/TIFF data drops get drop-<run>-<round>.json, first pending and
// then independently hashed. Image data is saved without decoding/re-encoding.
import AppKit
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

private struct FileFact: Sendable {
    let url: String, name: String, receivedType: String
    let bytes: Int64?, sha256: String?, error: String?
    let pixelWidth: Int?, pixelHeight: Int?

    private static func dimensions(_ source: CGImageSource?) -> (Int?, Int?) {
        guard let source, let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return (nil, nil) }
        return ((properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue)
    }
    static func read(_ url: URL) -> FileFact {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            var hash = SHA256(), count: Int64 = 0
            while let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty {
                count += Int64(chunk.count); hash.update(data: chunk)
            }
            let size = dimensions(CGImageSourceCreateWithURL(url as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary))
            return .init(url: url.absoluteString, name: url.lastPathComponent, receivedType: NSPasteboard.PasteboardType.fileURL.rawValue,
                bytes: count, sha256: hash.finalize().map { String(format: "%02x", $0) }.joined(), error: nil,
                pixelWidth: size.0, pixelHeight: size.1)
        } catch {
            return .init(url: url.absoluteString, name: url.lastPathComponent, receivedType: NSPasteboard.PasteboardType.fileURL.rawValue,
                bytes: nil, sha256: nil, error: error.localizedDescription, pixelWidth: nil, pixelHeight: nil)
        }
    }

    static func save(_ data: Data, type: String, to url: URL) -> FileFact {
        let size = dimensions(CGImageSourceCreateWithData(data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary))
        var error = size.0 == nil || size.1 == nil ? "Received image has no readable pixel dimensions" : nil
        do { try data.write(to: url, options: .withoutOverwriting) }
        catch let failure { error = failure.localizedDescription }
        return .init(url: url.absoluteString, name: url.lastPathComponent, receivedType: type,
            bytes: Int64(data.count), sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            error: error, pixelWidth: size.0, pixelHeight: size.1)
    }
    var json: [String: Any] {
        ["url": url, "name": name, "byteCount": bytes as Any? ?? NSNull(),
         "sha256": sha256 as Any? ?? NSNull(), "readError": error as Any? ?? NSNull(),
         "receivedType": receivedType, "pixelWidth": pixelWidth as Any? ?? NSNull(),
         "pixelHeight": pixelHeight as Any? ?? NSNull()]
    }
}

private enum ReceivedPayload: Sendable {
    case file(URL)
    case image(Data, type: String)

    @MainActor static let supported: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff]

    @MainActor static func read(_ item: NSPasteboardItem) -> ReceivedPayload? {
        if let text = item.string(forType: .fileURL), let url = URL(string: text), url.isFileURL { return .file(url) }
        guard let type = [NSPasteboard.PasteboardType.png, .tiff].first(where: item.types.contains),
              let bytes = item.data(forType: type), !bytes.isEmpty else { return nil }
        // Obtain the provider's actual bytes before accepting the drop. Do not
        // convert through NSImage or replace the original with a drag preview.
        return .image(bytes, type: type.rawValue)
    }

    func verify(in directory: URL, name: String) -> FileFact {
        switch self {
        case let .file(url): return .read(url)
        case let .image(bytes, type):
            let suffix = type == UTType.png.identifier ? "png" : "tiff"
            return .save(bytes, type: type, to: directory.appendingPathComponent(name + "." + suffix))
        }
    }
}

@MainActor private final class Evidence {
    let directory: URL, run = UUID().uuidString
    private let log: FileHandle
    init(_ directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("events-\(run).jsonl")
        try Data().write(to: url, options: .withoutOverwriting)
        log = try FileHandle(forWritingTo: url)
    }
    func record(_ event: String, _ fields: [String: Any] = [:]) {
        var value = fields
        value["event"] = event; value["run"] = run
        value["time"] = ISO8601DateFormatter().string(from: Date())
        value["uptime"] = ProcessInfo.processInfo.systemUptime
        do {
            var data = try JSONSerialization.data(withJSONObject: value, options: .sortedKeys)
            data.append(0x0a); try log.write(contentsOf: data); try log.synchronize()
        } catch { Self.fail(error) }
    }
    func write(_ value: [String: Any], name: String) {
        do {
            try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
                .write(to: directory.appendingPathComponent(name), options: .atomic)
        } catch { Self.fail(error) }
    }
    static func fail(_ error: any Error) -> Never {
        FileHandle.standardError.write(Data(("drop-fixture: " + error.localizedDescription + "\n").utf8))
        exit(2)
    }
}

private func picture(_ index: Int) -> CGImage {
    let context = CGContext(data: nil, width: 320, height: 200, bitsPerComponent: 8,
        bytesPerRow: 320 * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let colors: [(CGFloat, CGFloat, CGFloat)] = [(0.16, 0.46, 0.82), (0.61, 0.28, 0.72), (0.12, 0.60, 0.43)]
    let c = colors[index % colors.count]
    context.setFillColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 320, height: 200))
    context.setFillColor(CGColor(gray: 1, alpha: 0.9))
    for row in 0...index + 1 { context.fill(CGRect(x: 28, y: 30 + row * 33, width: 264 - row * 34, height: 14)) }
    return context.makeImage()!
}

@MainActor private final class SourceView: NSView, NSDraggingSource {
    let id: String, file: URL, fact: FileFact
    private let preview: NSImage, evidence: Evidence
    private var down: NSEvent?, dragID: String?
    private var dragLifetime: SourceView?
    init(id: String, file: URL, index: Int, evidence: Evidence, frame: NSRect) {
        self.id = id; self.file = file; self.evidence = evidence; fact = .read(file)
        preview = NSImage(cgImage: picture(index), size: frame.size)
        super.init(frame: frame)
        setAccessibilityElement(true); setAccessibilityRole(.button)
        setAccessibilityIdentifier("fixture-source-" + id)
        setAccessibilityLabel("拖出合成文件 " + file.lastPathComponent)
    }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) {
        preview.draw(in: bounds)
        (file.lastPathComponent as NSString).draw(in: bounds.insetBy(dx: 14, dy: 25),
            withAttributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white])
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { if dragID == nil { down = event } }
    override func mouseUp(with event: NSEvent) { down = nil }
    override func mouseDragged(with event: NSEvent) {
        guard let down, dragID == nil,
              hypot(event.locationInWindow.x - down.locationInWindow.x,
                    event.locationInWindow.y - down.locationInWindow.y) >= 4 else { return }
        self.down = nil; dragID = UUID().uuidString; dragLifetime = self
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(bounds, contents: preview)
        beginDraggingSession(with: [item], event: down, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        evidence.record("sourceBegan", ["source": id, "dragID": dragID ?? "", "file": fact.json])
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        evidence.record("sourceEnded", ["source": id, "dragID": dragID ?? "", "operation": operation.rawValue,
            "copied": operation.contains(.copy), "endAppKit": ["x": screenPoint.x, "y": screenPoint.y]])
        dragID = nil; dragLifetime = nil
    }
}

@MainActor private final class ReceiverView: NSView {
    var accepting = true { didSet { needsDisplay = true } }
    var changed: (() -> Void)?
    private(set) var round = 0, pending = 0
    private(set) var enteredAt = 0.0
    private let evidence: Evidence
    private let hashing = DispatchQueue(label: "nearpane.acceptance.drop-hash", qos: .userInitiated)
    private var sequence: Int?, entered = false, performed = false, finished = false
    init(evidence: Evidence, frame: NSRect) {
        self.evidence = evidence
        super.init(frame: frame)
        registerForDraggedTypes(ReceivedPayload.supported)
        setAccessibilityElement(true); setAccessibilityRole(.group)
        setAccessibilityIdentifier("fixture-receiver"); setAccessibilityLabel("合成验收拖放接收区")
    }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) {
        (accepting ? NSColor.systemGreen : NSColor.systemRed).withAlphaComponent(entered ? 0.30 : 0.12).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 14, yRadius: 14).fill()
        let text = accepting ? "拖入截图或文件\n接收原图数据或文件 URL" : "拒收模式\n本次拖放不会被接受"
        (text as NSString).draw(in: bounds.insetBy(dx: 25, dy: 82), withAttributes: [
            .font: NSFont.systemFont(ofSize: 17, weight: .medium), .foregroundColor: NSColor.labelColor])
    }
    private func offeredTypes(_ sender: any NSDraggingInfo) -> [String] {
        (sender.draggingPasteboard.types ?? []).map(\.rawValue)
    }
    private func canReceive(_ sender: any NSDraggingInfo) -> Bool {
        (sender.draggingPasteboard.pasteboardItems ?? []).contains { item in
            ReceivedPayload.supported.contains(where: item.types.contains)
        }
    }
    private func visit(_ sender: any NSDraggingInfo) {
        if sequence != sender.draggingSequenceNumber {
            enteredAt = ProcessInfo.processInfo.systemUptime
            sequence = sender.draggingSequenceNumber; round += 1; performed = false; finished = false
        }
        entered = true; needsDisplay = true
        // Publish the hover before negotiating pasteboard types and flushing
        // the diagnostic log. The sender is waiting for this exact round.
        changed?()
        evidence.record("receiverEntered", ["round": round, "sequence": sender.draggingSequenceNumber,
            "accepting": accepting, "offeredTypes": offeredTypes(sender)])
    }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        visit(sender); return draggingUpdated(sender)
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        accepting && sender.draggingSourceOperationMask.contains(.copy) && canReceive(sender) ? .copy : []
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        entered = false; needsDisplay = true
        evidence.record("receiverExited", ["round": round])
    }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { draggingUpdated(sender) == .copy }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard accepting, canReceive(sender), sender.draggingSourceOperationMask.contains(.copy) else { return false }
        let items = sender.draggingPasteboard.pasteboardItems ?? []
        let types = offeredTypes(sender)
        let payloads = items.compactMap(ReceivedPayload.read)
        guard !payloads.isEmpty, payloads.count == items.count else {
            finished = true
            publish(round: round, sequence: sender.draggingSequenceNumber, accepted: false,
                verification: "payloadUnavailable", types: types, files: [])
            return false
        }
        performed = true; finished = true; pending += 1
        let current = round, sequence = sender.draggingSequenceNumber
        let directory = evidence.directory, run = evidence.run
        publish(round: current, sequence: sequence, accepted: true, verification: "pending", types: types, files: [])
        changed?()
        hashing.async { [weak self] in
            let facts = payloads.enumerated().map { index, payload in
                payload.verify(in: directory, name: String(format: "received-%@-%04d-%02d", run, current, index + 1))
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.pending -= 1
                self.publish(round: current, sequence: sequence, accepted: true,
                    verification: facts.allSatisfy { $0.error == nil } ? "complete" : "readFailed", types: types, files: facts)
                self.changed?()
            }
        }
        return true
    }
    override func draggingEnded(_ sender: any NSDraggingInfo) {
        entered = false; needsDisplay = true
        if !performed, !finished {
            finished = true
            publish(round: round, sequence: sender.draggingSequenceNumber, accepted: false,
                verification: accepting ? "notPerformed" : "receiverRejected", types: offeredTypes(sender), files: [])
        }
        changed?()
    }
    private func publish(round: Int, sequence: Int, accepted: Bool, verification: String, types: [String], files: [FileFact]) {
        let value: [String: Any] = ["run": evidence.run, "round": round, "sequence": sequence,
            "accepted": accepted, "verification": verification, "offeredTypes": types, "files": files.map(\.json)]
        evidence.record("drop", value)
        evidence.write(value, name: String(format: "drop-%@-%04d.json", evidence.run, round))
    }
}

@MainActor private final class Fixture: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let evidence: Evidence
    private let window: NSWindow, receiver: ReceiverView, toggle: NSButton
    private var sources = [SourceView]()
    init(output: URL) throws {
        evidence = try Evidence(output)
        window = NSWindow(contentRect: .init(x: 0, y: 0, width: 720, height: 420),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        receiver = ReceiverView(evidence: evidence, frame: .init(x: 308, y: 88, width: 388, height: 244))
        toggle = NSButton(checkboxWithTitle: "接收拖放", target: nil, action: nil)
        super.init()
        let sourceDirectory = output.appendingPathComponent("sources-" + evidence.run, isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: false)
        for (index, name) in ["fixture-a.txt", "fixture-b.txt", "fixture-image.png"].enumerated() {
            let file = sourceDirectory.appendingPathComponent(name)
            if index < 2 {
                let line = "Nearpane synthetic drop fixture \(evidence.run) \(name)\n"
                try Data(String(repeating: line, count: 64 + index).utf8).write(to: file, options: .withoutOverwriting)
            } else {
                guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
                else { throw CocoaError(.fileWriteUnknown) }
                CGImageDestinationAddImage(destination, picture(index), nil)
                guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
            }
            let view = SourceView(id: String(index + 1), file: file, index: index, evidence: evidence,
                frame: .init(x: 24, y: 268 - index * 90, width: 244, height: 74))
            sources.append(view); window.contentView?.addSubview(view)
        }
        window.title = "Nearpane 拖放验收夹具"; window.isReleasedWhenClosed = false
        window.identifier = .init("nearpane-drop-fixture"); window.delegate = self
        window.contentView?.addSubview(receiver)
        toggle.frame = .init(x: 308, y: 356, width: 220, height: 26)
        toggle.state = .on; toggle.target = self; toggle.action = #selector(changeMode)
        toggle.setAccessibilityIdentifier("fixture-accept-toggle")
        window.contentView?.addSubview(toggle)
        let title = NSTextField(labelWithString: "可重复拖出的合成原件")
        title.frame = .init(x: 24, y: 358, width: 244, height: 24); window.contentView?.addSubview(title)
        let note = NSTextField(wrappingLabelWithString: "左侧原件不会被移走。右侧读取文件或接收原图数据；数据原样保存，每轮类型、哈希及尺寸写入输出目录。")
        note.frame = .init(x: 24, y: 24, width: 672, height: 42); window.contentView?.addSubview(note)
        receiver.changed = { [weak self] in self?.writeState() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        window.center()
        if ProcessInfo.processInfo.environment["NEARPANE_ARCHIVE_TEST_RECEIVER"] == "1",
           let screen = NSScreen.screens.first {
            // The regular 720 pt fixture covers the center of the 560 pt
            // archive on a 1024 pt desktop, even with the drop view clear.
            // In this receiver-only process remove the unused drag sources.
            // Preserve the exact 388 x 244 drop view, registration and toggle.
            for view in window.contentView?.subviews ?? [] where view !== receiver && view !== toggle {
                view.removeFromSuperview()
            }
            window.setContentSize(NSSize(width: 412, height: 308))
            receiver.setFrameOrigin(NSPoint(x: 12, y: 12))
            toggle.setFrameOrigin(NSPoint(x: 12, y: 268))
            window.level = .floating
            window.hidesOnDeactivate = false
            window.setFrameOrigin(NSPoint(x: screen.visibleFrame.maxX - window.frame.width - 12,
                                          y: screen.visibleFrame.midY - window.frame.height / 2))
            // This process only receives drops. Activating it races the
            // source for key status and can switch Stage Manager groups.
            window.orderFrontRegardless()
        } else {
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
        evidence.record("started", ["pid": ProcessInfo.processInfo.processIdentifier,
            "bundlePath": Bundle.main.bundleURL.path, "bundleIdentifier": Bundle.main.bundleIdentifier ?? ""])
        writeState()
    }
    @objc private func changeMode() {
        receiver.accepting = toggle.state == .on
        evidence.record("acceptanceChanged", ["accepting": receiver.accepting]); writeState()
    }
    func windowDidMove(_ notification: Notification) { writeState() }
    func windowDidResize(_ notification: Notification) { writeState() }
    func windowDidChangeScreen(_ notification: Notification) { writeState() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { evidence.record("stopped", ["pendingHashes": receiver.pending]) }
    private func writeState() {
        guard window.isVisible, let first = NSScreen.screens.first else { return }
        func rect(_ value: NSRect) -> [String: CGFloat] {
            ["x": value.minX, "y": value.minY, "width": value.width, "height": value.height,
             "centerX": value.midX, "centerY": value.midY]
        }
        func location(_ view: NSView) -> [String: Any] {
            let appKit = window.convertToScreen(view.convert(view.bounds, to: nil))
            let quartz = NSRect(x: appKit.minX, y: first.frame.maxY - appKit.maxY, width: appKit.width, height: appKit.height)
            return ["appKit": rect(appKit), "quartz": rect(quartz)]
        }
        evidence.write(["schemaVersion": 2, "run": evidence.run, "pid": ProcessInfo.processInfo.processIdentifier,
            "bundlePath": Bundle.main.bundleURL.path, "bundleIdentifier": Bundle.main.bundleIdentifier ?? "",
            "windowNumber": window.windowNumber, "windowAppKit": rect(window.frame),
            "coordinateUnits": "global logical points; quartz uses top-left origin of menu-bar display",
            "acceptingDrops": receiver.accepting, "rounds": receiver.round, "enteredAt": receiver.enteredAt, "pendingHashes": receiver.pending,
            "receiver": location(receiver), "toggle": location(toggle),
            "sources": sources.filter { $0.window === window }.map { ["id": $0.id, "file": $0.fact.json, "location": location($0)] }], name: "state.json")
    }
}

@main private enum Entry {
    @MainActor static func main() {
        guard CommandLine.arguments.count == 2 else {
            FileHandle.standardError.write(Data("usage: drop-fixture /absolute/output/directory\n".utf8)); exit(2)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(ProcessInfo.processInfo.environment["NEARPANE_ARCHIVE_TEST_RECEIVER"] == "1" ? .accessory : .regular)
        do {
            let fixture = try Fixture(output: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
            app.delegate = fixture
            withExtendedLifetime(fixture) { app.run() }
        } catch { Evidence.fail(error) }
    }
}
