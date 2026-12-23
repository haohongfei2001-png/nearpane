import Foundation
import SaytileKit
import SaytileVoiceUI
import SwiftUI

/// Stable positions survive draft/final replacement and pagination.
struct BoardEntry: VoiceTranscriptEntry {
    let value: TimelineEntry
    var id: UUID { value.id }
    var position: Int64 { value.position }
    var displayText: String { value.recording.text }
    var paragraphID: Int64 { value.paragraphID }
    var paragraphBreakHidden: Bool { value.paragraphBreakHidden }
}

extension Recording {
    // A failed transcription can also be a text-only import or a missing file.
    var canRetryTranscription: Bool {
        recognitionState == .failed && !isRecording && audioState == .available && duration > 0
    }
}

struct BoardParagraph: Identifiable, Equatable {
    let id: Int64
    let document: PanelTimelineDocument<BoardEntry>
    var text: String { document.text }
    var retries: [Recording] {
        document.entries.compactMap { entry in
            let row = entry.value.recording
            return row.canRetryTranscription ? row : nil
        }
    }
    var last: Int64? { document.lastPosition }
    func member(at offset: Int) -> BoardEntry? {
        document.spans.first(where: { NSMaxRange($0.range) > offset })?.entry
            ?? document.spans.last?.entry
    }
    static func group(_ entries: [TimelineEntry]) -> [Self] {
        var result = [Self]()
        var rest = entries[...]
        while let head = rest.first {
            let members = rest.prefix { $0.paragraphID == head.paragraphID }
            let doc = PanelTimelineDocument(entries: members.map(BoardEntry.init))
            let paragraph = Self(id: head.paragraphID, document: doc)
            if !doc.text.isEmpty || !paragraph.retries.isEmpty { result.append(paragraph) }
            rest = rest.dropFirst(members.count)
        }
        return result
    }
}

/// Same measured input as the footer, without a second capture controller.
public struct LiveVoiceMark: View {
    let module: VoiceModule
    public init(_ module: VoiceModule) { self.module = module }
    public var body: some View {
        VoiceCaptureGlyph(presentation: module.control, width: 24)
            .tint(Color.saytileInk)
            .accessibilityHidden(true)
    }
}

extension Color {
    static let saytileInk = Color(nsColor: NSColor(name: nil) { look in
        look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.76, green: 0.60, blue: 1, alpha: 1)
            : NSColor(srgbRed: 0.50, green: 0.25, blue: 0.91, alpha: 1)
    })
}
