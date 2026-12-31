import AppKit
import NearpaneCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import NearpaneTray

// Real NSPasteboardWriting can advertise a format without producing data.
private final class UnavailableClipboardRepresentation: NSObject, NSPasteboardWriting {
    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] { [.string] }
    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? { nil }
}

@MainActor struct ArchiveCopyFormatTests {
    @Test func unavailablePromisedRepresentationDoesNotClearTheBoardOrClaimSuccess() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try #require(ClipboardCopyIntent.writeText("原内容", to: board))
        let older = ArchiveCopyRequest(board)
        let original = board.changeCount
        let failing = ClipboardCopyIntent(board: board.name.rawValue, changeCount: original)
        #expect(failing.finish(writing: UnavailableClipboardRepresentation(), to: board) == .failed)
        #expect(board.changeCount == original && board.string(forType: .string) == "原内容")
        #expect(!older.commitText("迟到") && older.superseded)
        #expect(board.string(forType: .string) == "原内容")
    }

    @Test func invalidOrOutdatedRepresentationsNeverClaimTheBoard() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try #require(ClipboardCopyIntent.writeText("A", to: board))
        let original = board.changeCount
        let invalid = ClipboardCopyIntent(board: board.name.rawValue, changeCount: original)
        #expect(invalid.finish(writing: NSPasteboardItem(), to: board) == .failed)
        #expect(board.changeCount == original && board.string(forType: .string) == "A")
        let pending = ClipboardCopyIntent(board: board.name.rawValue, changeCount: original)
        board.clearContents()
        try #require(board.setString("B", forType: .string))
        let attempted = NSPasteboardItem()
        try #require(attempted.setString("C", forType: .string))
        #expect(pending.finish(writing: attempted, to: board) == .superseded)
        #expect(board.string(forType: .string) == "B")
    }

    @Test func failedImmediateCopyStillSupersedesAnOlderPendingRequest() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try #require(ClipboardCopyIntent.writeText("original", to: board))
        let pending = ArchiveCopyRequest(board)
        let original = board.changeCount
        #expect(!ClipboardCopyIntent.writeText("", to: board))
        #expect(!pending.commitText("late"))
        #expect(pending.superseded)
        #expect(board.changeCount == original && board.string(forType: .string) == "original")
    }

    @Test func textCopyPreservesExistingClipboardOnFailureAndSupersession() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        try #require(board.setString("existing", forType: .string))
        #expect(!ArchiveCopyRequest(board).commitText(nil))
        #expect(board.string(forType: .string) == "existing")
        let first = ArchiveCopyRequest(board)
        let second = ArchiveCopyRequest(board)
        #expect(!first.commitText("obsolete"))
        #expect(first.superseded)
        #expect(second.commitText("中文\nEnglish 4287"))
        #expect(board.string(forType: .string) == "中文\nEnglish 4287")
        let external = ArchiveCopyRequest(board)
        board.clearContents()
        try #require(board.setString("external", forType: .string))
        #expect(!external.commitText("late"))
        #expect(board.string(forType: .string) == "external")
    }

    @Test func pasteboardHasExactOriginalAndNativeImageFallback() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for type in [UTType.png, .jpeg] {
            let colorSpace = try #require(CGColorSpace(name: CGColorSpace.displayP3))
            let buffer = try #require(CGContext(data: nil, width: 41, height: 19, bitsPerComponent: 8,
                bytesPerRow: 0, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            buffer.setFillColor(red: 1, green: 0.2, blue: 0.3, alpha: 0.6)
            buffer.fill(CGRect(x: 1, y: 0, width: 39, height: 19))
            let data = NSMutableData()
            let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
            let image = try #require(buffer.makeImage())
            CGImageDestinationAddImage(destination, image, [kCGImagePropertyDPIWidth: 144,
                kCGImagePropertyDPIHeight: 144] as CFDictionary)
            try #require(CGImageDestinationFinalize(destination))
            try #require(ArchiveCopyRequest(board).commit(data as Data))
            #expect(board.pasteboardItems?.count == 1)
            #expect(board.data(forType: .init(type.identifier)) == data as Data)
            let tiff = try #require(board.data(forType: .tiff))
            let rep = try #require(NSBitmapImageRep(data: tiff))
            #expect(rep.pixelsWide == 41 && rep.pixelsHigh == 19)
            #expect(board.canReadObject(forClasses: [NSImage.self], options: nil))
        }
    }
}
