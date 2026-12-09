// A disposable AppKit mechanism probe. It does not load Nearpane or user data,
// and its output is observation evidence, not a product acceptance result.
import AppKit
import Foundation

enum Mechanism: String {
    case stock, controlGlyphOnly = "control-glyph-only", controlZero = "control-zero"
    case controlOriginal = "control-original", controlReserved = "control-reserved"
    case paragraphRanges = "paragraph-ranges", containerWidth = "container-width"
    var generatesControl: Bool {
        switch self {
        case .controlGlyphOnly, .controlZero, .controlOriginal, .controlReserved: true
        default: false
        }
    }
}

private func rangeValue(_ range: NSRange) -> [Int] { [range.location, range.length] }
private func rectValue(_ rect: NSRect) -> [Double] {
    [Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height)]
}

@MainActor final class Observer: NSObject, @MainActor NSLayoutManagerDelegate {
    let mechanism: Mechanism
    var offsets: [Int] = []
    var events: [[String: Any]] = []
    init(_ mechanism: Mechanism) { self.mechanism = mechanism }

    func boundary(_ offset: Int, text: NSString) -> Bool {
        guard offset > 0, offset < text.length, offsets.contains(offset) else { return false }
        return ![0x000A, 0x000D, 0x2028, 0x2029].contains(Int(text.character(at: offset - 1)))
    }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties props: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes indexes: UnsafePointer<Int>,
        font: NSFont, forGlyphRange range: NSRange) -> Int {
        guard mechanism.generatesControl, !offsets.isEmpty, range.length > 0,
              let text = layoutManager.textStorage?.string as NSString? else { return 0 }
        let last = indexes[range.length - 1]
        guard last < text.length else { return 0 }
        let end = NSMaxRange(text.rangeOfComposedCharacterSequence(at: last))
        var output: [CGGlyph] = [], properties: [NSLayoutManager.GlyphProperty] = [], characters: [Int] = []
        for i in 0..<range.length {
            output.append(glyphs[i]); properties.append(props[i]); characters.append(indexes[i])
            let next = i + 1 < range.length ? indexes[i + 1] : end
            guard next > indexes[i], boundary(next, text: text), !props[i].contains(.controlCharacter) else { continue }
            let control: CGGlyph
            switch mechanism {
            case .controlOriginal: control = glyphs[i]
            case .controlReserved: control = CGGlyph(truncatingIfNeeded: NSControlGlyph)
            default: control = 0
            }
            output.append(control); properties.append(.controlCharacter); characters.append(indexes[i])
        }
        events.append(["event": "generate", "inputRange": rangeValue(range),
            "inputGlyphs": Array(UnsafeBufferPointer(start: glyphs, count: range.length)).map(Int.init),
            "inputCharacters": Array(UnsafeBufferPointer(start: indexes, count: range.length)),
            "outputGlyphs": output.map(Int.init), "outputCharacters": characters])
        guard output.count != range.length else { return 0 }
        layoutManager.setGlyphs(output, properties: properties, characterIndexes: characters,
            font: font, forGlyphRange: NSRange(location: range.location, length: output.count))
        return output.count
    }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldUse action: NSLayoutManager.ControlCharacterAction,
                       forControlCharacterAt index: Int) -> NSLayoutManager.ControlCharacterAction {
        guard let text = layoutManager.textStorage?.string as NSString?, index < text.length else { return action }
        let end = NSMaxRange(text.rangeOfComposedCharacterSequence(at: index))
        let result: NSLayoutManager.ControlCharacterAction = mechanism.generatesControl && boundary(end, text: text) ? .lineBreak : action
        events.append(["event": "controlAction", "character": index, "proposed": action.rawValue, "returned": result.rawValue])
        return result
    }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldSetLineFragmentRect line: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect used: UnsafeMutablePointer<NSRect>, baselineOffset baseline: UnsafeMutablePointer<CGFloat>,
        in container: NSTextContainer, forGlyphRange range: NSRange) -> Bool {
        let characters = layoutManager.characterRange(forGlyphRange: range, actualGlyphRange: nil)
        let count = offsets.filter { NSLocationInRange($0, characters) }.count
        guard count > 0 else { return false }
        let height = CGFloat(count) * 27
        line.pointee.size.height += height; used.pointee.origin.y += height; baseline.pointee += height
        return true
    }
}

// This candidate only changes the ranges handed to the system typesetter. It
// does not replace shaping, generate glyphs, or change the attributed string.
final class ParagraphTypesetter: NSATSTypesetter {
    var offsets: [Int] = []
    var observations: [[String: Any]] = []
    override func layoutParagraph(at origin: UnsafeMutablePointer<NSPoint>) -> Int {
        let paragraph = paragraphGlyphRange, separator = paragraphSeparatorGlyphRange
        guard let manager = layoutManager, paragraph.length > 0 else { return super.layoutParagraph(at: origin) }
        let characters = manager.characterRange(forGlyphRange: paragraph, actualGlyphRange: nil)
        let cuts = offsets.filter { $0 > characters.location && $0 < NSMaxRange(characters) }
            .map { manager.glyphIndexForCharacter(at: $0) }
            .filter { $0 > paragraph.location && $0 < NSMaxRange(paragraph) }
        guard !cuts.isEmpty else { return super.layoutParagraph(at: origin) }
        defer { setParagraphGlyphRange(paragraph, separatorGlyphRange: separator) }
        var start = paragraph.location
        for end in cuts {
            guard end > start else { continue }
            setParagraphGlyphRange(NSRange(location: start, length: end - start),
                separatorGlyphRange: NSRange(location: end, length: 0))
            let next = super.layoutParagraph(at: origin)
            observations.append(["range": [start, end - start], "returned": next, "nextY": Double(origin.pointee.y)])
            guard next >= end else { return next }
            start = end
        }
        setParagraphGlyphRange(NSRange(location: start, length: NSMaxRange(paragraph) - start), separatorGlyphRange: separator)
        return super.layoutParagraph(at: origin)
    }
}

final class BoundaryContainer: NSTextContainer {
    var offsets: [Int] = []
    var observations: [[String: Any]] = []
    override func lineFragmentRect(forProposedRect proposed: NSRect, at index: Int,
        writingDirection direction: NSWritingDirection, remaining: UnsafeMutablePointer<NSRect>?) -> NSRect {
        var rect = super.lineFragmentRect(forProposedRect: proposed, at: index, writingDirection: direction, remaining: remaining)
        guard let storage = layoutManager?.textStorage, let end = offsets.first(where: { $0 > index }),
              end <= storage.length else { return rect }
        let range = NSRange(location: index, length: end - index)
        guard (storage.string as NSString).rangeOfCharacter(from: .newlines, range: range).location == NSNotFound else { return rect }
        let width = storage.attributedSubstring(from: range).size().width + 0.1
        if width < rect.width {
            observations.append(["start": index, "end": end, "width": Double(width)])
            rect.size.width = max(0.1, width)
            remaining?.pointee = .zero
        }
        return rect
    }
}

@MainActor final class Paper: NSTextView {
    var offsets: [Int] = []
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let manager = layoutManager else { return }
        var counts: [Int: Int] = [:]
        for (ordinal, offset) in offsets.enumerated() where offset < (string as NSString).length {
            let glyph = manager.glyphIndexForCharacter(at: offset)
            var range = NSRange()
            let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &range)
            let row = counts[range.location, default: 0]
            counts[range.location] = row + 1
            let point = manager.location(forGlyphAt: glyph)
            let title = "2026-12-0\(ordinal + 1)" as NSString
            title.draw(at: NSPoint(x: textContainerOrigin.x + line.minX + point.x,
                y: textContainerOrigin.y + line.minY + CGFloat(row) * 27 + 5),
                withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        }
    }
}

@main struct NotebookLayoutObservation {
    @MainActor static func main() throws {
        guard CommandLine.arguments.count == 3, let mechanism = Mechanism(rawValue: CommandLine.arguments[2]) else { return }
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let cases: [(String, String, [Int])] = [("short", "ABCDEF", [0, 2, 4]),
            ("newline", "AB\nCD\nEF", [0, 3, 6]), ("ligature", "fi", [0, 1]),
            ("reading", "昨日正文 Yesterday今日正文 Today次日正文 Tomorrow", [0, 14, 24])]
        var results: [[String: Any]] = []
        for (name, text, offsets) in cases {
            let observer = Observer(mechanism)
            let storage = NSTextStorage(string: text, attributes: [.font: NSFont(name: "Times-Roman", size: 18)!, .ligature: 1])
            let manager = NSLayoutManager()
            let typesetter = ParagraphTypesetter()
            if mechanism == .paragraphRanges { manager.typesetter = typesetter }
            let container: NSTextContainer = mechanism == .containerWidth ? BoundaryContainer(size: NSSize(width: 520, height: 10_000))
                : NSTextContainer(size: NSSize(width: 520, height: 10_000))
            container.lineFragmentPadding = 0; container.widthTracksTextView = false
            manager.addTextContainer(container); storage.addLayoutManager(manager)
            manager.delegate = observer
            let editor = Paper(frame: NSRect(x: 0, y: 0, width: 560, height: 380), textContainer: container)
            editor.isRichText = false; editor.isEditable = true; editor.isSelectable = true
            editor.textContainerInset = NSSize(width: 20, height: 16)
            editor.drawsBackground = true; editor.backgroundColor = .textBackgroundColor
            let window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.title = mechanism.rawValue + " / " + name
            window.contentView = editor; window.makeKeyAndOrderFront(nil)
            manager.ensureLayout(for: container)
            observer.offsets = offsets; editor.offsets = offsets; typesetter.offsets = offsets
            (container as? BoundaryContainer)?.offsets = offsets
            let full = NSRange(location: 0, length: storage.length)
            manager.invalidateGlyphs(forCharacterRange: full, changeInLength: 0, actualCharacterRange: nil)
            if mechanism != .controlGlyphOnly { manager.invalidateLayout(forCharacterRange: full, actualCharacterRange: nil) }
            manager.ensureLayout(for: container)
            var lines: [[String: Any]] = [], glyphs: [[String: Any]] = []
            var cursor = 0
            while cursor < manager.numberOfGlyphs {
                var range = NSRange()
                let rect = manager.lineFragmentRect(forGlyphAt: cursor, effectiveRange: &range)
                guard NSMaxRange(range) > cursor else { break }
                lines.append(["glyphs": rangeValue(range), "characters": rangeValue(manager.characterRange(forGlyphRange: range, actualGlyphRange: nil)), "rect": rectValue(rect)])
                cursor = NSMaxRange(range)
            }
            for index in 0..<manager.numberOfGlyphs {
                glyphs.append(["index": index, "glyph": Int(manager.cgGlyph(at: index)),
                    "character": manager.characterIndexForGlyph(at: index), "properties": manager.propertyForGlyph(at: index).rawValue,
                    "bounds": rectValue(manager.boundingRect(forGlyphRange: NSRange(location: index, length: 1), in: container))])
            }
            editor.setSelectedRange(full)
            let pasteboard = NSPasteboard.withUniqueName()
            let copied = editor.writeSelection(to: pasteboard, types: editor.writablePasteboardTypes)
            let copy = pasteboard.string(forType: .string) ?? ""
            pasteboard.releaseGlobally()
            editor.setSelectedRange(NSRange(location: storage.length, length: 0))
            editor.layoutSubtreeIfNeeded(); editor.displayIfNeeded()
            if let bitmap = editor.bitmapImageRepForCachingDisplay(in: editor.bounds) {
                editor.cacheDisplay(in: editor.bounds, to: bitmap)
                if let bytes = bitmap.representation(using: .png, properties: [:]) {
                    try bytes.write(to: output.appendingPathComponent(mechanism.rawValue + "-" + name + ".png"))
                }
            }
            let result: [String: Any] = ["case": name, "text": text, "offsets": offsets, "lines": lines, "glyphs": glyphs,
                "textUnchanged": editor.string == text, "copyUnchanged": copied && copy == text,
                "delegateEvents": observer.events, "typesetterEvents": typesetter.observations,
                "containerEvents": (container as? BoundaryContainer)?.observations ?? []]
            results.append(result)
            print("\(mechanism.rawValue) \(name): \(lines.count) lines, \(manager.numberOfGlyphs) glyphs, text/copy unchanged=\(editor.string == text && copied && copy == text)")
            window.close()
        }
        let report: [String: Any] = ["observationOnly": true, "mechanism": mechanism.rawValue,
            "platform": ProcessInfo.processInfo.operatingSystemVersionString, "cases": results]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent(mechanism.rawValue + ".json"))
    }
}
