import AppKit
import Foundation

// A focused native offscreen check; it does not launch Nearpane or create an
// NSStatusItem. Compile with Sources/NearpaneUI/NearpaneMenuBarIcon.swift:
// swiftc <menu-source> scripts/acceptance/brand-icons.swift -o <review-tool>
// <review-tool> <output-directory>
@main
struct BrandIconReview {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    @MainActor
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            throw Failure(description: "Usage: brand-icons <output-directory>")
        }
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let image = NearpaneMenuBarIcon.image()
        try check(image.isTemplate, "The menu image must be a template")
        try check(image.size == NSSize(width: 18, height: 18), "The template must remain 18 pt")
        try check(image.accessibilityDescription == "Nearpane", "The accessible name must remain Nearpane")

        var samples: [[String: Any]] = []
        for scale in [1, 2] {
            let bitmap = try render(size: NSSize(width: 18, height: 18), scale: scale) {
                image.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
            }
            let metrics = try inspect(bitmap, scale: scale)
            let templateName = "menu-template-\(scale)x.png"
            try write(bitmap, to: output.appendingPathComponent(templateName))
            guard let mask = bitmap.cgImage else {
                throw Failure(description: "Could not obtain the rendered template mask")
            }

            for dark in [false, true] {
                let themed = try render(size: NSSize(width: 96, height: 28), scale: scale) {
                    let context = NSGraphicsContext.current!.cgContext
                    context.setFillColor(NSColor(calibratedWhite: dark ? 0.10 : 0.96, alpha: 1).cgColor)
                    context.fill(CGRect(x: 0, y: 0, width: 96, height: 28))
                    context.saveGState()
                    context.clip(to: CGRect(x: 39, y: 5, width: 18, height: 18), mask: mask)
                    context.setFillColor((dark ? NSColor.white : NSColor.black).cgColor)
                    context.fill(CGRect(x: 39, y: 5, width: 18, height: 18))
                    context.restoreGState()
                }
                let name = "menu-\(dark ? "dark" : "light")-\(scale)x.png"
                try write(themed, to: output.appendingPathComponent(name))
            }
            samples.append(metrics.merging(["template": templateName]) { _, new in new })
        }

        let receipt: [String: Any] = [
            "kind": "Native AppKit offscreen rendering; not a live menu-bar capture",
            "operatingSystem": ProcessInfo.processInfo.operatingSystemVersionString,
            "templatePointSize": [18, 18],
            "markWidthPoints": 16,
            "opticalSeamPoints": 1,
            "lightDarkMethod": "Tint the native rendered alpha mask on neutral 96x28 pt panels",
            "createsStatusItem": false,
            "launchesNearpane": false,
            "passed": true,
            "samples": samples
        ]
        let json = try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys])
        try json.write(to: output.appendingPathComponent("menu-review.json"))
        print(String(decoding: json, as: UTF8.self))
    }

    @MainActor
    private static func render(size: NSSize, scale: Int, drawing: () -> Void) throws -> NSBitmapImageRep {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            throw Failure(description: "Could not allocate the native bitmap context")
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.cgContext.clear(CGRect(origin: .zero, size: size))
        drawing()
        return bitmap
    }

    @MainActor
    private static func inspect(_ bitmap: NSBitmapImageRep, scale: Int) throws -> [String: Any] {
        let width = bitmap.pixelsWide, height = bitmap.pixelsHigh
        var filled = Set<Int>()
        for y in 0..<height {
            for x in 0..<width {
                let alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
                if alpha > 0.5 { filled.insert(y * width + x) }
                if x == 0 || y == 0 || x == width - 1 || y == height - 1 {
                    try check(alpha == 0, "The \(scale)x frame must be fully transparent")
                }
            }
        }
        try check(filled.count > 140 * scale * scale && filled.count < 200 * scale * scale,
                  "Unexpected \(scale)x mark coverage: \(filled.count)")
        let xs = filled.map { $0 % width }, ys = filled.map { $0 / width }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else {
            throw Failure(description: "The \(scale)x image is empty")
        }
        try check(abs(Double(minX + maxX + 1 - width) / 2) <= 0.5 * Double(scale),
                  "The \(scale)x mark must be horizontally centred")
        try check(abs(Double(minY + maxY + 1 - height) / 2) <= 0.5 * Double(scale),
                  "The \(scale)x mark must be vertically centred")
        try check(maxX - minX > maxY - minY, "The approved wider-than-tall proportion must remain")

        var remaining = filled
        var componentSizes: [Int] = []
        while let first = remaining.first {
            remaining.remove(first)
            var pending = [first]
            var count = 0
            while let pixel = pending.popLast() {
                count += 1
                let x = pixel % width, y = pixel / width
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                    let neighbour = ny * width + nx
                    if remaining.remove(neighbour) != nil { pending.append(neighbour) }
                }
            }
            componentSizes.append(count)
        }
        let substantial = componentSizes.filter { $0 > scale * scale }
        try check(substantial.count == 2 && substantial.allSatisfy { $0 > filled.count / 4 },
                  "The \(scale)x seam must separate two substantial panes: \(componentSizes)")
        try check(componentSizes.filter { $0 <= scale * scale }.reduce(0, +) <= scale * scale,
                  "The \(scale)x template has unexpected detached pixels")
        return [
            "backingScale": scale,
            "pixelSize": [width, height],
            "filledPixels": filled.count,
            "filledBounds": [minX, minY, maxX, maxY],
            "componentPixels": componentSizes.sorted(by: >),
            "transparentFrame": true,
            "centred": true,
            "passed": true
        ]
    }

    @MainActor
    private static func write(_ bitmap: NSBitmapImageRep, to url: URL) throws {
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw Failure(description: "Could not encode \(url.lastPathComponent)")
        }
        try png.write(to: url)
    }

    private static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(description: message) }
    }
}
