import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import NearpaneTray

@MainActor struct ArchiveCopyFormatTests {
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
