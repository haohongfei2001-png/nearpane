import AppKit
import AVFoundation
import SwiftUI
import SaytileKit
import SaytileVoiceUI
import NearpaneCore

// Use the public property wrapper on CLT installations without SwiftUIMacros.
private typealias ViewState<T> = State<T>

/// A disconnected input can still be armed for automatic reconnection.
/// The existing button must offer a way to stop that intent first.
enum VoiceCaptureAction: Equatable {
    case start, pause, stopReconnect, noDevice, restricted, settings

    static func resolve(running: Bool, armed: Bool, route: VoiceInputRoute,
                        microphone: AVAuthorizationStatus) -> Self {
        if running { return .pause }
        if armed { return .stopReconnect }
        if route.action != nil { return .noDevice }
        if microphone == .restricted { return .restricted }
        if microphone == .denied { return .settings }
        return .start
    }

    var blocked: Bool { self == .noDevice || self == .restricted }
}

/// The voice board stays directly usable in its sidebar slot. Space pressure
/// reduces the scrollable reading area without creating a preview surface.
public struct VoiceSurface: View {
    let module: VoiceModule
    @ViewState private var surfaceID = UUID()
    @ViewState private var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    @ViewState private var route: VoiceInputRoute = .unknown
    @ViewState private var editing: BoardEntry?
    @ViewState private var loadingEdit: Task<Void, Never>?
    @ViewState private var draft = ""
    @ViewState private var draftSelection: TextSelection?
    @ViewState private var editBase: VoiceModule.BoardEditBase?
    @ViewState private var reviewing: VoiceModule.BoardEditConflict?
    @ViewState private var copyNotice: String?
    @ViewState private var textSelection = TranscriptSelection()
    @ViewState private var selectedParagraph: Int64?
    @ViewState private var followsTail = true
    @ViewState private var returnToLatest = 0
    @ViewState private var settling = false
    @ViewState private var releaseEditorFocus: (() -> Void)?
    @FocusState private var captureFocused: Bool
    private let pasteboard: NSPasteboard
    private let settings: DisplaySettings
    private let microphoneSettings: VoiceMicrophoneSettings
    @ViewState private var openingIssue: String?

    public init(_ module: VoiceModule, pasteboard: NSPasteboard = .general) {
        self.init(module, pasteboard: pasteboard, settings: .init())
    }

    public init(_ module: VoiceModule, pasteboard: NSPasteboard, settings: DisplaySettings,
                microphoneSettings: VoiceMicrophoneSettings = .init()) {
        self.settings = settings
        self.microphoneSettings = microphoneSettings
        self.module = module
        self.pasteboard = pasteboard
    }

    public var body: some View {
        GeometryReader { geometry in
            content(size: geometry.size)
        }
        .modifier(VoiceRouteObserver(route: $route))
        .modifier(VoiceGrantObserver(microphone: $microphone))
        .onChange(of: microphone) { _, grant in if grant != .denied { openingIssue = nil } }
        .onChange(of: module.busy) { _, busy in
            if !busy { microphone = AVCaptureDevice.authorizationStatus(for: .audio) }
        }
        .onAppear { module.setBoardEditing(editing != nil, surface: surfaceID) }
        .onChange(of: editing?.id) { _, value in module.setBoardEditing(value != nil, surface: surfaceID) }
        .onDisappear {
            loadingEdit?.cancel()
            loadingEdit = nil
            module.setBoardEditing(false, surface: surfaceID)
        }
    }

    static func captureButtonSize(in size: CGSize, settings: DisplaySettings) -> CGSize {
        // Old per-element point/percentage overrides are retired. Reflow the
        // transcript within its board; never stretch or shrink a capture target.
        VoiceControlMetrics.captureSize
    }

    private func content(size: CGSize) -> some View {
        // Nil deliberately preserves Saytile's PingFang face at the default.
        let fontSize = settings.readableFontSize(.textSize, in: size.height)
        let lineSpacing = settings.measures[.lineGap]?.points(in: size.height)
        return VStack(alignment: .leading, spacing: DisplaySettings.voiceFooterGap) {
            VStack(alignment: .leading, spacing: DisplaySettings.voiceFooterGap) {
                if let id = editing?.id {
                    if let reviewing, reviewing.id == module.boardEditConflicts[id]?.id {
                        ScrollView {
                            TranscriptLine(text: reviewing.saved.text, fontSize: fontSize,
                                           lineSpacing: lineSpacing, selection: textSelection, edit: { _ in self.reviewing = nil })
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .scrollIndicators(.never)
                        .contextMenu { editActions(id) }
                    } else {
                        TranscriptEditor(text: Binding(get: { draft }, set: {
                            draft = $0
                            module.stageDraft(id, text: $0, base: editBase)
                        }), fontSize: fontSize, lineSpacing: lineSpacing, selection: $draftSelection)
                            .contextMenu { editActions(id) }
                            .accessibilityHint(module.boardEditFailures[id] ?? "")
                            .disabled(settling)
                            .onDisappear {
                                releaseEditorFocus?()
                                releaseEditorFocus = nil
                            }
                    }
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(module.boardParagraphs) { paragraph in
                                    if !paragraph.text.isEmpty {
                                        TranscriptLine(text: paragraph.text, fontSize: fontSize,
                                            lineSpacing: lineSpacing,
                                            showsLiveEnd: module.isListening && paragraph.id == module.boardParagraphs.last?.id,
                                            followsTail: followsTail, selection: textSelection,
                                            select: {
                                                selectedParagraph = paragraph.id
                                                if paragraph.id != module.boardParagraphs.last?.id { followsTail = false }
                                            },
                                            onTextSelection: {
                                                selectedParagraph = paragraph.id
                                                followsTail = false
                                            },
                                            resolveEdit: { offset, window in
                                                beginEdit(paragraph, offset: offset, window: window)
                                            }) { window in
                                                beginEdit(paragraph, offset: 0, window: window)
                                            }
                                            .background {
                                                GeometryReader { proxy in
                                                    Color.clear.preference(key: TranscriptHeights.self, value: [proxy.size.height])
                                                }
                                                if selectedParagraph == paragraph.id && paragraph.id != module.boardParagraphs.last?.id {
                                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                        .fill(Color.accentColor.opacity(0.10))
                                                        .padding(.horizontal, -5)
                                                        .allowsHitTesting(false)
                                                }
                                            }
                                            .padding(.bottom, paragraph.id == module.boardParagraphs.last?.id ? 0 : TranscriptViewport.paragraphGap)
                                            .id(paragraph.id)
                                    }
                                }
                                Color.clear.frame(height: TranscriptViewport.tail).id("voice-tail")
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        // A resize or a new wrap can move the last line without
                        // publishing a new paragraph. Leave manual reading alone.
                        .defaultScrollAnchor(.bottom, for: .initialOffset)
                        .defaultScrollAnchor(.top, for: .alignment)
                        .onScrollGeometryChange(for: CGSize.self) { geometry in
                            geometry.containerSize
                        } action: { _, _ in
                            if followsTail && textSelection.text == nil {
                                proxy.scrollTo("voice-tail", anchor: .bottom)
                            }
                        }
                        .modifier(TranscriptViewport(fontSize: fontSize, lineSpacing: lineSpacing))
                        .scrollIndicators(.never)
                        .accessibilityActions {
                            if module.hasEarlier {
                                Button("较早文字") { loadPreviousPage(proxy) }
                            }
                        }
                        .onScrollPhaseChange { previous, phase, context in
                            if phase == .interacting { followsTail = false }
                            if phase == .idle {
                                let geometry = context.geometry
                                followsTail = textSelection.text == nil && geometry.visibleRect.maxY >= geometry.contentSize.height - 6
                                if followsTail { selectedParagraph = nil }
                                if (previous == .interacting || previous == .decelerating),
                                   geometry.visibleRect.minY <= 1, !followsTail, module.hasEarlier {
                                    loadPreviousPage(proxy)
                                }
                            }
                        }
                        .onChange(of: returnToLatest) {
                            followsTail = true
                            selectedParagraph = nil
                            textSelection.owner = nil
                            proxy.scrollTo("voice-tail", anchor: .bottom)
                        }
                        .onChange(of: module.boardParagraphs.last, initial: true) { _, _ in
                            if followsTail && textSelection.text == nil {
                                if editing == nil { selectedParagraph = nil }
                                proxy.scrollTo("voice-tail", anchor: .bottom)
                            }
                            if let selectedParagraph, !module.boardParagraphs.contains(where: { $0.id == selectedParagraph }) {
                                self.selectedParagraph = nil
                            }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .padding(.leading, VoiceControlMetrics.transcriptLeading)
            .padding(.trailing, VoiceControlMetrics.transcriptTrailing)
            .frame(maxHeight: .infinity, alignment: .topLeading)

            HStack(spacing: 8) {
                copyControl
                Spacer(minLength: 0)
                captureControl
            }
            // Resizing changes the reading viewport, never the button anchors.
            .padding(.leading, VoiceControlMetrics.leading)
            .padding(.trailing, VoiceControlMetrics.trailing)
        }
        .padding(.top, VoiceControlMetrics.transcriptTop)
        .padding(.bottom, VoiceControlMetrics.bottom)
    }

    private func loadPreviousPage(_ proxy: ScrollViewProxy) {
        guard let anchor = module.boardParagraphs.first?.id, module.hasEarlier else { return }
        followsTail = false
        Task {
            await module.loadEarlier()
            guard !followsTail, editing == nil, module.boardParagraphs.first?.id != anchor else { return }
            proxy.scrollTo(anchor, anchor: .top)
        }
    }

    private func beginEdit(_ paragraph: BoardParagraph, offset: Int, window: NSWindow?) {
        guard let owner = paragraph.member(at: offset) else { return }
        selectedParagraph = paragraph.id
        loadingEdit?.cancel()
        loadingEdit = Task { [weak window] in
            guard let edit = await module.boardEdit(owner.id), !Task.isCancelled else { return }
            releaseEditorFocus = { [weak window] in
                guard let window, window.isKeyWindow, window.styleMask.contains(.nonactivatingPanel) else { return }
                window.makeFirstResponder(nil)
                NSApp.deactivate()
            }
            textSelection.owner = nil
            reviewing = nil
            draftSelection = nil
            editBase = edit.base
            draft = edit.text
            editing = owner
        }
    }

    // The same commands are available from the editor, the copy button and
    // VoiceOver. A stale revision stays a draft until the user compares it.
    @ViewBuilder private func editActions(_ id: UUID) -> some View {
        if !settling {
            if let conflict = module.boardEditConflicts[id] {
                if reviewing?.id == conflict.id {
                    Button("返回本次修改") { reviewing = nil }
                    Button("采用已保存版本") { discardEdit(id, reviewed: conflict) }
                    Button("保存本次修改") { submitEdit(id, reviewed: conflict) }
                } else {
                    Button("查看已保存版本") { reviewing = conflict }
                }
            } else {
                Button("保存修改") { submitEdit(id) }
                Button("取消修改") { discardEdit(id) }
            }
        }
    }

    private func discardEdit(_ id: UUID, reviewed: VoiceModule.BoardEditConflict? = nil) {
        guard editing?.id == id, !settling else { return }
        reviewing = nil
        settling = true
        Task {
            if await module.discardDraft(id, base: editBase, reviewed: reviewed) {
                editing = nil
            }
            settling = false
        }
    }

    private func submitEdit(_ id: UUID, reviewed: VoiceModule.BoardEditConflict? = nil) {
        guard editing?.id == id, !settling else { return }
        reviewing = nil
        settling = true
        Task {
            if await module.saveEdit(id, text: draft, base: editBase, reviewed: reviewed) {
                editing = nil
            }
            settling = false
        }
    }

    private var copyControl: some View {
        Button {
            guard module.active else { return }
            let token = module.beginVoiceCopyIntent(pasteboard)
            copyNotice = nil
            if let reviewing, let id = editing?.id, reviewing.id == module.boardEditConflicts[id]?.id {
                guard token.intent.finish(changeCount: pasteboard.changeCount) else { return }
                _ = copy(textSelection.text ?? reviewing.saved.text, to: pasteboard)
                return
            }
            let selected = editing == nil ? textSelection.text : TranscriptEditor.selectedText(draft, draftSelection)
            if let selected {
                guard token.intent.finish(changeCount: pasteboard.changeCount) else { return }
                if !copy(selected, to: pasteboard) { copyNotice = "未能复制选区，请重新选择。" }
                return
            }
            guard let request = module.prepareBoardCopy(selectedParagraph, editing: editing, draft: draft,
                                                        intent: token) else {
                token.intent.finish(changeCount: pasteboard.changeCount)
                return
            }
            Task { @MainActor in
                let result = await module.copiedParagraph(request)
                let current = module.active && module.isCurrentVoiceCopy(token)
                let allowed = token.intent.finish(changeCount: pasteboard.changeCount)
                guard current, !Task.isCancelled else { return }
                guard allowed else {
                    copyNotice = "剪贴板已有新内容，未覆盖。"
                    return
                }
                guard let result, !result.isEmpty else {
                    copyNotice = "未能复制完整段落，剪贴板未更改。"
                    return
                }
                if !copy(result, to: pasteboard) { copyNotice = "复制未完成，请重试。" }
            }
        } label: {
            VoiceCopyMark()
                .stroke(ReferencePanelStyle.copyInk, style: StrokeStyle(
                    lineWidth: VoiceControlMetrics.copyStroke, lineCap: .round, lineJoin: .round))
                .frame(width: VoiceControlMetrics.copyMarkSize, height: VoiceControlMetrics.copyMarkSize)
                .frame(width: VoiceControlMetrics.copySize.width, height: VoiceControlMetrics.copySize.height)
                .background { VoiceControlBackground(copy: true) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(editing == nil && selectedParagraph == nil && (module.boardParagraphs.last?.text.isEmpty ?? true))
        .accessibilityIdentifier("voice-copy")
        .accessibilityLabel("复制选中文字或当前自然段")
        .accessibilityActions {
            if let id = editing?.id { editActions(id) }
        }
        .contextMenu {
            if let id = editing?.id { editActions(id) }
            if editing == nil && !followsTail {
                Button("回到最新") { returnToLatest &+= 1 }
            }
            if editing == nil && !module.boardParagraphs.isEmpty {
                Button("清空语音板，保留档案") {
                    selectedParagraph = nil
                    textSelection.owner = nil
                    followsTail = true
                    module.clearReadingSurface()
                }
            }
        }
        .accessibilityHint(copyNotice ?? module.draftSaveIssue ?? module.insertionNotice ?? "")
    }

    private var captureAction: VoiceCaptureAction {
        .resolve(running: module.capture.isRunning, armed: module.canPauseFromButtonBoard,
                 route: route, microphone: microphone)
    }

    private var captureControl: some View {
        let size = Self.captureButtonSize(in: .zero, settings: settings)
        let action = captureAction
        let bound = module.draftBinding != nil && !module.bindingDraft
        let title = switch action {
        case .noDevice: route.label
        case .restricted: "系统已限制麦克风访问"
        case .settings: "打开麦克风权限设置"
        case .stopReconnect: "停止自动恢复收音"
        case .pause: "暂停收音"
        case .start: module.needsLocalSetup ? "请在「设置 → 语音板」准备本机识别" : "开始或恢复收音"
        }
        let hint = switch action {
        case .start where !module.needsLocalSetup, .pause:
            bound ? title + "，正在直接输入" : (module.insertionNotice ?? title)
        default: title
        }
        return Button {
            switch action {
            case .pause, .stopReconnect:
                Task { await module.pauseFromButtonBoard() }
            case .settings:
                let grant = AVCaptureDevice.authorizationStatus(for: .audio)
                microphone = grant
                openingIssue = microphoneSettings.openingIssue(for: grant)
            case .start:
                Task {
                    microphone = AVCaptureDevice.authorizationStatus(for: .audio)
                    guard captureAction == .start else { return }
                    await module.toggle()
                }
            case .noDevice, .restricted: break
            }
        } label: {
            VoiceCaptureGlyph(presentation: module.control)
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(VoiceCaptureStyle())
        .focused($captureFocused)
        .disabled(action.blocked || module.busy || module.changingRecognition || !module.active)
        .accessibilityIdentifier("voice-capture-toggle")
        .accessibilityLabel(title)
        .contextMenu {
            if module.offersManualInput && editing == nil {
                if module.draftBinding != nil {
                    Button("停止直接输入") { module.unbindDraft() }
                } else {
                    Button("绑定当前草稿并直接输入") { module.bindCurrentDraft() }
                        .disabled(module.bindingDraft || module.inserting || !module.canBindDraft)
                }
            }
        }
        .accessibilityValue(module.captureStatus + (bound ? "，已绑定输入框" : ""))
        .accessibilityHint(openingIssue ?? module.issue ?? hint)
    }

    func copy(_ text: String, to pasteboard: NSPasteboard) -> Bool {
        guard !text.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}

/// Both surfaces adopt Saytile's reading face at the factory setting. Existing
/// custom font sizes keep their system metrics and line breaks.
@MainActor
private func transcriptFont(_ explicitSize: Double?) -> NSFont {
    if let explicitSize { return .systemFont(ofSize: max(1, explicitSize)) }
    let size = PanelTextSizePreset.standard.pointSize
    return NSFont(name: "PingFangSC-Regular", size: size) ?? .systemFont(ofSize: size)
}

private struct TranscriptHeights: PreferenceKey {
    static let defaultValue: [CGFloat] = []
    static func reduce(value: inout [CGFloat], nextValue: () -> [CGFloat]) {
        value += nextValue()
    }
}

/// Count back from the newest text. A paragraph break is wider than a line
/// break, so subtract whole measured paragraphs before fitting the first row.
private struct TranscriptViewport: ViewModifier {
    static let tail: CGFloat = 1
    static let paragraphGap: CGFloat = 6
    private static let metrics = NSLayoutManager()
    let fontSize: Double?
    let lineSpacing: Double?
    @ViewState private var heights: [CGFloat] = []
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            content.frame(height: fittedHeight(in: height))
                .frame(height: height, alignment: .center)
        }
        .onPreferenceChange(TranscriptHeights.self) { [rows = $heights] in rows.wrappedValue = $0 }
    }

    private func fittedHeight(in available: CGFloat) -> CGFloat {
        var used = Self.tail
        for (index, height) in heights.reversed().enumerated() {
            let gap = index == 0 ? 0 : Self.paragraphGap
            let remaining = available - used - gap
            if height > remaining {
                let reference = fontSize == nil && lineSpacing == nil
                let line = reference
                    ? VoiceControlMetrics.transcriptLineHeight
                    : Self.metrics.defaultLineHeight(for: transcriptFont(fontSize))
                let spacing = lineSpacing ?? 0
                let count = floor((remaining + spacing) / (line + spacing))
                if count < 1 { return index == 0 ? available : used }
                if reference {
                    // Align the first visible line once, to the nearest pixel.
                    // Always rounding up turns 262.08 into 263 at 1×. The reader
                    // would then mask a whole line as a clipped predecessor.
                    let skipped = max(0, (height / line).rounded() - count)
                    let top = (skipped * line * scale).rounded() / scale
                    return min(available, used + gap + height - top)
                }
                return used + gap + count * (line + spacing) - spacing
            }
            used += gap + height
        }
        // When everything fits, keep the original top inset.
        return available
    }
}

struct TranscriptEditor: View {
    @Binding var text: String
    let fontSize: Double?
    let lineSpacing: Double?

    var selection: Binding<TextSelection?> = .constant(nil)

    // Only an insertion point or an absent selection permits a whole-paragraph
    // copy. An unusable selection must never expand into other recordings.
    static func selectedText(_ text: String, _ selection: TextSelection?) -> String? {
        guard let selection else { return nil }
        let ranges: [Range<String.Index>]
        switch selection.indices {
        case .selection(let range): ranges = range.isEmpty ? [] : [range]
        case .multiSelection(let set): ranges = Array(set.ranges)
        @unknown default: return ""
        }
        guard !ranges.isEmpty else { return nil }
        var pieces = [String]()
        for range in ranges {
            guard range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex,
                  let start = range.lowerBound.samePosition(in: text),
                  let end = range.upperBound.samePosition(in: text) else { return "" }
            pieces.append(String(text[start..<end]))
        }
        return pieces.joined(separator: "\n")
    }

    var body: some View {
        TextEditor(text: $text, selection: selection)
            .font(Font(transcriptFont(fontSize)))
            .lineSpacing(lineSpacing ?? 0)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
    }
}

/// Snapshot all nonempty AppKit selections in document order, using the
/// same UTF-16 ranges for the pasteboard and any subsequent removal.
struct TranscriptRanges {
    let source: String
    let ranges: [NSRange]
    let text: String

    @MainActor init?(_ view: NSTextView) {
        let value = view.string
        let selected = view.selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
            .sorted { $0.location < $1.location }
        guard !selected.isEmpty else { return nil }
        var end = 0
        var pieces = [String]()
        let length = value.utf16.count
        for range in selected {
            guard range.location != NSNotFound, range.location >= end, range.location <= length,
                  range.length <= length - range.location,
                  let indices = Range(range, in: value) else { return nil }
            pieces.append(String(value[indices]))
            end = NSMaxRange(range)
        }
        source = value
        ranges = selected
        text = pieces.joined(separator: "\n")
    }
}

@MainActor final class TranscriptSelection {
    weak var owner: NSTextView?
    var text: String? {
        guard let owner, owner.window != nil else { return nil }
        if let selection = TranscriptRanges(owner) { return selection.text }
        // Invalid native ranges must never expand to a whole paragraph.
        return owner.selectedRanges.contains { $0.rangeValue.length > 0 } ? "" : nil
    }
}

struct TranscriptLine: NSViewRepresentable {
    let text: String
    var fontSize: Double? = nil
    var lineSpacing: Double? = nil
    var showsLiveEnd = false
    var followsTail = false
    var selection: TranscriptSelection? = nil
    var select: (() -> Void)? = nil
    var onTextSelection: (() -> Void)? = nil
    var resolveEdit: ((Int, NSWindow?) -> Void)? = nil
    let edit: (NSWindow?) -> Void

    final class TextView: NSTextView {
        var showsLiveEnd = false {
            didSet { if oldValue != showsLiveEnd { needsDisplay = true } }
        }

        var followsTail = false {
            didSet { if oldValue != followsTail { needsDisplay = true } }
        }

        // While pinned to the end, the top edge can cross a prior line.
        // Use the laid-out glyphs, including custom fonts and paragraph spacing.
        private func drawTranscript(_ rect: NSRect) {
            let top = visibleRect.minY - textContainerOrigin.y
            guard followsTail, top > 0.5, let container = textContainer,
                  let layout = layoutManager, layout.numberOfGlyphs > 0 else {
                super.draw(rect)
                return
            }
            let glyph = layout.glyphIndex(for: NSPoint(x: 0, y: top), in: container)
            guard glyph < layout.numberOfGlyphs else { super.draw(rect); return }
            let line = layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            guard line.minY < top - 0.5, top < line.maxY else { super.draw(rect); return }
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let start = line.maxY + textContainerOrigin.y
            NSRect(x: 0, y: start, width: bounds.width, height: max(0, bounds.height - start)).clip()
            super.draw(rect)
        }

        // Draw outside the text storage. The live end is never selected, saved or copied.
        override func draw(_ dirtyRect: NSRect) {
            drawTranscript(dirtyRect)
            guard showsLiveEnd, selectedRange().length == 0,
                  let container = textContainer, let layout = layoutManager,
                  let font, layout.numberOfGlyphs > 0 else { return }
            let glyph = layout.numberOfGlyphs - 1
            let line = layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            let height = ceil(font.pointSize)
            let rect = NSRect(x: min(bounds.maxX - 2, ceil(line.maxX + textContainerOrigin.x) + 1),
                              y: round(line.minY + textContainerOrigin.y + (font.ascender - font.descender - height) / 2),
                              width: 2, height: height)
            guard !line.isEmpty, layout.textContainer(forGlyphAt: glyph, effectiveRange: nil) === container,
                  rect.intersects(dirtyRect) else { return }
            insertionPointColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
        }

        var editLine: (() -> Void)?
        var editAtOffset: ((Int, NSWindow?) -> Void)?
        var onTextSelection: (() -> Void)?
        weak var selection: TranscriptSelection?
        private var updatingTranscript = false

        /// Recognition can append or replace text while a passage is selected.
        /// Keep the exact native selection when all preceding UTF-16 units are
        /// unchanged; otherwise retire it rather than copy a different passage.
        func updateTranscript(_ text: String) {
            guard string != text else { return }
            let old = string as NSString
            let next = text as NSString
            let range = selectedRange()
            let affinity = selectionAffinity
            let isOwner = selection?.owner === self
            let preserve = isOwner && range.location != NSNotFound && range.length > 0
                && range.location <= old.length && range.length <= old.length - range.location
                && NSMaxRange(range) <= next.length
                && old.substring(to: NSMaxRange(range)).utf16.elementsEqual(next.substring(to: NSMaxRange(range)).utf16)
            updatingTranscript = true
            defer { updatingTranscript = false }
            string = text
            if preserve {
                super.setSelectedRange(range, affinity: affinity, stillSelecting: false)
            } else if isOwner {
                super.setSelectedRange(NSRange(location: 0, length: 0), affinity: .downstream, stillSelecting: false)
                selection?.owner = nil
            }
        }

        override func setSelectedRange(_ range: NSRange, affinity: NSSelectionAffinity, stillSelecting flag: Bool) {
            super.setSelectedRange(range, affinity: affinity, stillSelecting: flag)
            if range.length > 0 && !updatingTranscript {
                selection?.owner = self
                onTextSelection?()
            }
        }
        var selectParagraph: (() -> Void)?
        override func mouseDown(with event: NSEvent) {
            selection?.owner = self
            selectParagraph?()
            super.mouseDown(with: event)
        }
        override var needsPanelToBecomeKey: Bool { false }
        override func accessibilityPerformPress() -> Bool {
            guard let editLine else { return false }
            editLine()
            return true
        }
        override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
            if selector == #selector(accessibilityPerformPress) { return editLine != nil }
            return super.isAccessibilitySelectorAllowed(selector)
        }
        override func menu(for event: NSEvent) -> NSMenu? {
            // A context click can target another recording in the same natural
            // paragraph, while AppKit preserves the previous selected word.
            // Capture the clicked offset and its current paragraph resolver now.
            let offset = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
            let resolve = editAtOffset
            let fallback = editLine
            let action = MenuEdit { [weak window = self.window] in
                if let resolve { resolve(offset, window) } else { fallback?() }
            }
            let menu = (super.menu(for: event)?.copy() as? NSMenu) ?? NSMenu()
            if !menu.items.isEmpty { menu.insertItem(.separator(), at: 0) }
            let item = NSMenuItem(title: "修改这段文字…", action: #selector(editThisLine(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action
            menu.insertItem(item, at: 0)
            return menu
        }
        @MainActor private final class MenuEdit: NSObject {
            let perform: () -> Void
            init(_ perform: @escaping () -> Void) { self.perform = perform }
        }
        @objc private func editThisLine(_ sender: NSMenuItem) {
            (sender.representedObject as? MenuEdit)?.perform()
        }
    }

    func makeNSView(context: Context) -> TextView {
        let view = TextView(frame: .zero)
        view.setAccessibilityHelp("修改这段文字…")
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.font = transcriptFont(fontSize)
        view.textColor = SidebarTextColor.primary
        return view
    }

    func updateNSView(_ view: TextView, context: Context) {
        if let ink = NSColor(cgColor: Color.accentColor.resolve(in: context.environment).cgColor) {
            if view.insertionPointColor != ink { view.insertionPointColor = ink; view.needsDisplay = true }
            let highContrast = context.environment.colorSchemeContrast == .increased
            view.selectedTextAttributes[.backgroundColor] = highContrast
                ? NSColor.selectedTextBackgroundColor : ink.withAlphaComponent(0.28)
        }
        let font = transcriptFont(fontSize)
        if view.font != font { view.font = font }
        view.showsLiveEnd = showsLiveEnd
        view.followsTail = followsTail
        view.selection = selection
        view.selectParagraph = select
        view.onTextSelection = onTextSelection
        view.editAtOffset = resolveEdit
        view.editLine = { [weak view] in
            if let resolveEdit { resolveEdit(view?.selectedRange().location ?? 0, view?.window) }
            else { edit(view?.window) }
        }
        let textChanged = view.string != text
        if textChanged { view.updateTranscript(text) }
        let referenceHeight = fontSize == nil && lineSpacing == nil ? VoiceControlMetrics.transcriptLineHeight : 0
        if referenceHeight > 0 || lineSpacing != nil {
            guard textChanged || view.defaultParagraphStyle?.lineSpacing != (lineSpacing ?? 0) ||
                    view.defaultParagraphStyle?.maximumLineHeight != referenceHeight else { return }
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = referenceHeight
            paragraph.maximumLineHeight = referenceHeight
            paragraph.lineSpacing = lineSpacing ?? 0
            view.defaultParagraphStyle = paragraph
            view.textStorage?.addAttribute(.paragraphStyle, value: paragraph,
                                          range: NSRange(location: 0, length: view.string.utf16.count))
        } else if lineSpacing == nil, view.defaultParagraphStyle != nil {
            view.defaultParagraphStyle = nil
            view.textStorage?.removeAttribute(.paragraphStyle,
                                             range: NSRange(location: 0, length: view.string.utf16.count))
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: TextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0,
              let container = view.textContainer, let layout = view.layoutManager else { return nil }
        container.containerSize = CGSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(layout.usedRect(for: container).height))
    }
}
