import AppKit
import CoreText
import Foundation
import PDFKit
import QuickLookUI
import ScreenCaptureKit
import SwiftUI

private typealias QuickLookTestState<Value> = State<Value>
import Testing
@testable import NearpaneTray

@MainActor @Suite(.serialized)
struct FileQuickLookTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("Nearpane-preview-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func previewUsesTheSavedCopyAndNeverFallsBackToTheImportSource() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("notes.txt")
        try Data("original notes".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let file = try await store.save(source)
        let session = FileQuickLookSession(file: file, root: store.root)
        session.start()
        defer { session.stop() }
        #expect(session.previewURL == file.url && session.previewURL != source)
        try Data("new source content".utf8).write(to: source)
        let previewURL = try #require(session.currentURL())
        #expect(try Data(contentsOf: previewURL) == Data("original notes".utf8))

        let outside = SavedTrayFile(id: file.id, url: source, savedAt: file.savedAt, importedFrom: source)
        #expect(FileQuickLookSession(file: outside, root: store.root).previewURL == nil)
        let wrongIdentity = SavedTrayFile(id: UUID(), url: file.url, savedAt: file.savedAt)
        #expect(FileQuickLookSession(file: wrongIdentity, root: store.root).previewURL == nil)

        // Even a link placed at the saved path cannot redirect preview back to
        // the original. The original stays intact and is never a fallback.
        try FileManager.default.removeItem(at: file.url)
        try FileManager.default.createSymbolicLink(at: file.url, withDestinationURL: source)
        #expect(session.currentURL() == nil)
        #expect(try Data(contentsOf: source) == Data("new source content".utf8))
    }

    @Test func deletingTheCopyWithdrawsAnOpenPreviewAndItsSessionReleases() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("document.txt")
        try Data("preview this copy".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let file = try await store.save(source)
        var session: FileQuickLookSession? = FileQuickLookSession(file: file, root: store.root)
        weak var released = session
        session?.start()
        #expect(session?.previewURL == file.url)
        try FileManager.default.removeItem(at: file.url)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while session?.previewURL != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(session?.previewURL == nil)
        #expect(FileManager.default.fileExists(atPath: source.path))
        session?.stop()
        session = nil
        #expect(released == nil)
    }

    @Test func removingTheNativePreviewClosesItWithoutReusingAClosedView() async throws {
        _ = NSApplication.shared
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("preview.txt")
        try Data("native Quick Look".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let file = try await store.save(source)
        let host = FileQuickLookHostView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        host.present(url: file.url, title: "preview.txt", revision: 0)
        let first = try #require(host.preview)
        #expect(first.previewItem?.previewItemURL == file.url)
        #expect(!first.autostarts && !first.shouldCloseWithWindow)
        FileQuickLookPreview.dismantleNSView(host, coordinator: ())
        #expect(host.preview == nil && host.subviews.isEmpty)
        #expect(first.previewItem == nil)
        host.closePreview() // SwiftUI cleanup may coincide with window removal.
        host.present(url: file.url, title: "preview.txt", revision: 1)
        let second = try #require(host.preview)
        #expect(first !== second)
        host.closePreview()
    }

    @Test func foregroundAndOpenKeepTheRendererUntilTheCopyActuallyChanges() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("stable.txt")
        try Data("first".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let file = try await store.save(source)
        let session = FileQuickLookSession(file: file, root: store.root)
        defer { session.stop() }
        let initial = session.revision
        session.start()
        for _ in 0..<5 {
            session.refresh()
            #expect(session.currentURL() == file.url)
        }
        #expect(session.revision == initial)
        try Data("other".utf8).write(to: file.url, options: .atomic)
        session.refresh()
        #expect(session.revision == initial + 1)
        #expect(session.fingerprint == (try? TrayFileFingerprint.read(file.url)))
        session.refresh()
        #expect(session.revision == initial + 1)
        try FileManager.default.removeItem(at: file.url)
        #expect(session.currentURL() == nil && session.fingerprint == nil)
        try Data("back".utf8).write(to: file.url)
        #expect(session.currentURL() == file.url && session.fingerprint != nil)
    }

    @Test func movingAwayAndRestoringAFileOrItsRecordIsObservedWhileOpen() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("watched.txt")
        try Data("owned".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let file = try await store.save(source)
        let session = FileQuickLookSession(file: file, root: store.root)
        session.start()
        defer { session.stop() }
        func waitForURL(_ expected: URL?) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while session.previewURL != expected, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(session.previewURL == expected)
        }
        let elsewhere = root.appendingPathComponent("holding")
        for item in [file.url, file.url.deletingLastPathComponent()] {
            try FileManager.default.moveItem(at: item, to: elsewhere)
            try await waitForURL(nil)
            try FileManager.default.moveItem(at: elsewhere, to: item)
            try await waitForURL(file.url)
        }
        #expect(session.fingerprint == (try? TrayFileFingerprint.read(file.url)))
    }

    @Test func outdatedPDFReadRechecksOwnershipBeforeInstallingAnyRenderer() async throws {
        _ = NSApplication.shared
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("replace.pdf")
        try writePDF(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let file = try await store.save(source)
        let session = FileQuickLookSession(file: file, root: store.root)
        session.start()
        let host = FileQuickLookHostView(frame: .zero)
        defer { host.closePreview(); session.stop() }
        let snapshot = try #require(session.fingerprint)
        let revision = session.revision
        try writePDF(to: source, marker: "NEW BODY")
        try Data(contentsOf: source).write(to: file.url, options: .atomic)
        var checked = false
        host.present(url: file.url, title: "replace.pdf", revision: revision, fingerprint: snapshot) { old in
            checked = true
            return session.stillOwns(old)
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !checked, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(checked && session.revision > revision)
        #expect(host.subviews.isEmpty && host.preview == nil && host.pdf == nil)
        #expect(session.fingerprint == (try? TrayFileFingerprint.read(file.url)))
    }

    @Test func pdfSwitchReturnAndReopenRenderTheCurrentSavedBody() async throws {
        _ = NSApplication.shared
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let host = FileQuickLookHostView(frame: NSRect(x: 0, y: 0, width: 560, height: 380))
        defer { host.closePreview() }
        var files: [SavedTrayFile] = []
        for title in ["Alpha", "Beta"] {
            let source = root.appendingPathComponent(title + ".PDF")
            try writePDF(to: source, marker: title)
            files.append(try await store.save(source))
            try writePDF(to: source, marker: "REPLACEMENT")
        }
        func present(_ file: SavedTrayFile) throws {
            host.present(url: file.url, title: file.url.lastPathComponent, revision: 0,
                         fingerprint: try TrayFileFingerprint.read(file.url))
        }
        for index in [1, 0, 1, 0, 1] {
            // Change direction before the previous document can finish opening.
            try present(files[1 - index])
            try present(files[index])
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while host.pdf == nil, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            let reader = try #require(host.pdf)
            let body = try #require(reader.document?.page(at: 0)?.string)
            #expect(body.contains(index == 0 ? "Alpha" : "Beta"))
            #expect(!body.contains("REPLACEMENT"))
            try present(files[index])
            #expect(host.pdf === reader && host.preview == nil && host.subviews.count == 1)
            if index == 0 { host.closePreview() }
        }
        try present(files[0])
        host.closePreview()
        try await Task.sleep(for: .milliseconds(100))
        #expect(host.subviews.isEmpty && host.pdf == nil && host.preview == nil)
    }

    /// This produces real compositor pixels for review; neither assigning
    /// previewItem nor exporting the SwiftUI backing store proves QL rendered.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V2_SAMPLE_DIR"] != nil))
    func savedTextAndPDFProduceWindowServerSamples() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V2_SAMPLE_DIR"])
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let receipt = output.appendingPathComponent("file-quick-look-receipt.json")
        var evidence: [String: Any] = ["status": "NOT_RUN", "method": "WindowServer SCScreenshotManager",
            "contentVerdict": "Requires human inspection of text and PDF body pixels"]
        func saveReceipt() throws {
            try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys])
                .write(to: receipt, options: .atomic)
        }
        try saveReceipt()
        do {
            _ = NSApplication.shared
            guard !NSScreen.screens.isEmpty else { throw VisualFailure("NOT_RUN: no active desktop") }
            guard CGPreflightScreenCaptureAccess() else {
                throw VisualFailure("NOT_RUN: screen capture access unavailable; no rendered fallback")
            }
            let root = try directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let text = root.appendingPathComponent("review-text.txt")
            try Data("SAVED TEXT CONTENT 010\n\nThis is the saved copy in Nearpane.\nQuick Look displays these lines without launching an editor.\n".utf8)
                .write(to: text)
            let pdf = root.appendingPathComponent("review-page.pdf")
            try writePDF(to: pdf)
            let store = TrayFileStore(root: root.appendingPathComponent("saved"))
            var samples: [[String: Any]] = []
            for (source, kind, expected) in [(text, "text", "SAVED TEXT CONTENT 010"), (pdf, "pdf", "SAVED PDF CONTENT 010")] {
                let file = try await store.save(source)
                try FileManager.default.removeItem(at: source)
                let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600),
                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.title = "Nearpane saved-copy preview"
                window.contentView = NSHostingView(rootView: VisualSheet(file: file, root: store.root))
                window.center()
                window.makeKeyAndOrderFront(nil)
                defer {
                    if let sheet = window.attachedSheet { window.endSheet(sheet); sheet.orderOut(nil) }
                    window.orderOut(nil)
                    window.close()
                }
                let deadline = ContinuousClock.now.advanced(by: .seconds(3))
                while window.attachedSheet == nil, ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(20))
                }
                guard let sheet = window.attachedSheet else { throw VisualFailure("Quick Look sheet did not appear") }
                // QL loads out-of-process asynchronously. Keep a bounded sample
                // delay, then preserve what actually appeared, including errors.
                try await Task.sleep(for: .seconds(2))
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let visible = content.windows.first(where: { $0.windowID == UInt32(sheet.windowNumber) }) else {
                    throw VisualFailure("Quick Look sheet is not an on-screen shareable window")
                }
                let configuration = SCStreamConfiguration()
                configuration.width = Int((sheet.frame.width * sheet.backingScaleFactor).rounded())
                configuration.height = Int((sheet.frame.height * sheet.backingScaleFactor).rounded())
                configuration.showsCursor = false
                configuration.ignoreShadowsSingleWindow = true
                configuration.scalesToFit = true
                let image = try await SCScreenshotManager.captureImage(
                    contentFilter: SCContentFilter(desktopIndependentWindow: visible), configuration: configuration)
                let bytes = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                let name = "file-quick-look-" + kind + ".png"
                try bytes.write(to: output.appendingPathComponent(name), options: .atomic)
                samples.append(["file": name, "expectedBodyText": expected, "width": image.width, "height": image.height,
                    "status": "CAPTURED_REQUIRES_VISUAL_REVIEW", "sourceRemovedBeforePreview": true])
                evidence["samples"] = samples
                try saveReceipt()
            }
            evidence["status"] = "CAPTURED_REQUIRES_VISUAL_REVIEW"
            try saveReceipt()
        } catch {
            let reason = String(describing: error)
            evidence["status"] = reason.hasPrefix("NOT_RUN:") ? "NOT_RUN" : "CAPTURE_FAILED"
            evidence["error"] = reason
            try? saveReceipt()
            throw error
        }
    }

    private struct VisualFailure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    @MainActor private struct VisualSheet: View {
        let file: SavedTrayFile
        let root: URL
        @QuickLookTestState private var presented = false
        var body: some View {
            Text("File archive preview sample").frame(width: 800, height: 600)
                .sheet(isPresented: $presented) { FileQuickLookSheet(file: file, savedFilesDirectory: root) }
                .onAppear { presented = true }
        }
    }

    private func writePDF(to url: URL, marker: String = "SAVED PDF CONTENT 010") throws {
        var page = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let context = CGContext(consumer: consumer, mediaBox: &page, nil) else {
            throw VisualFailure("Could not create the synthetic PDF source")
        }
        context.beginPDFPage(nil)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(page)
        let text = NSAttributedString(string: marker + "\n\nA real PDF page in the file archive.\n\nThe original source was removed before preview.",
            attributes: [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.black])
        let setter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        let path = CGPath(rect: page.insetBy(dx: 40, dy: 50), transform: nil)
        CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(location: 0, length: text.length), path, nil), context)
        context.endPDFPage()
        context.closePDF()
    }
}
