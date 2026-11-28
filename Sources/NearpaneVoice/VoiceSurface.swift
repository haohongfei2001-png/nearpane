import AppKit
import SwiftUI
import SaytileKit
import SaytileVoiceUI
import NearpaneCore

// Use the public property wrapper on CLT installations without SwiftUIMacros.
private typealias ViewState<T> = State<T>

/// Presentation changes never create or stop a voice session. The host may
/// stow the same domain in a narrow row and open its original transcript nearby.
public enum VoiceSurfacePresentation: Equatable, Sendable {
    case automatic, expanded, compact
}

public struct VoiceSurface: View {
    let module: VoiceModule
    @ViewState private var editing: UUID?
    @ViewState private var draft = ""
    @ViewState private var copied = false
    @ViewState private var settling = false
    @ViewState private var releaseEditorFocus: (() -> Void)?
    @FocusState private var copyFocused: Bool
    @FocusState private var captureFocused: Bool
    private let pasteboard: NSPasteboard
    private let settings: DisplaySettings
    private let presentation: VoiceSurfacePresentation
    private let onExpand: (() -> Void)?

    public init(_ module: VoiceModule, pasteboard: NSPasteboard = .general) {
        self.init(module, pasteboard: pasteboard, settings: .init())
    }

    public init(_ module: VoiceModule, pasteboard: NSPasteboard, settings: DisplaySettings,
                presentation: VoiceSurfacePresentation = .automatic, onExpand: (() -> Void)? = nil) {
        self.settings = settings
        self.module = module
        self.pasteboard = pasteboard
        self.presentation = presentation
        self.onExpand = onExpand
    }

    public var body: some View {
        GeometryReader { geometry in
            if presentation == .compact || (presentation == .automatic && editing == nil && module.panelIsCompact) {
                compact(size: geometry.size)
            } else {
                content(size: geometry.size)
            }
        }
    }

    /// Keep the two familiar targets in their original left/right positions.
    /// The unmarked middle is an accessible expand action, not a third icon or
    /// a second capture button. Mouse input there cannot pause the recording.
    private func compact(size: CGSize) -> some View {
        Group {
            if size.height >= 96 {
                // Horizontal entries can be square or wider than their height.
                // Use the available reading height, not the aspect ratio, to
                // keep the original footer beneath the retained transcript.
                VStack(spacing: 8) {
                    compactMiddle(previewSize: size)
                    HStack(spacing: 8) {
                        copyControl
                        Spacer(minLength: 0)
                        captureControl
                    }
                }
                .padding(.top, VoiceControlMetrics.top)
                .padding(.bottom, VoiceControlMetrics.bottom)
            } else {
                HStack(spacing: 8) {
                    copyControl
                    compactMiddle()
                    captureControl
                }
            }
        }
        .padding(.leading, VoiceControlMetrics.leading)
        .padding(.trailing, VoiceControlMetrics.trailing)
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private func compactMiddle(previewSize: CGSize? = nil) -> some View {
        if let onExpand {
            Button(action: onExpand) {
                compactEntryLabel(previewSize: previewSize)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("展开语音板")
            .accessibilityIdentifier("voice-expand")
            .help(module.issue ?? module.insertionNotice ?? "展开语音板")
        } else if module.microphoneDenied {
            microphonePermissionButton.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let issue = module.issue ?? module.insertionNotice {
            Text(issue).font(.caption2).lineLimit(1).help(issue)
                .foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func compactEntryLabel(previewSize: CGSize?) -> some View {
        if let size = previewSize, !module.transcript.isEmpty {
            // The horizontal entry retains a small amount of the actual reading
            // surface. It does not fabricate a label when the transcript is empty.
            let inset = settings.points(.textPadding, in: size.width)
            Text(module.transcript)
                .font(Font(transcriptFont(settings.readableFontSize(.textSize, in: size.height))))
                .lineSpacing(settings.points(.lineGap, in: size.height))
                .lineLimit(6)
                .multilineTextAlignment(.leading)
                .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
                .padding(.leading, max(0, inset - VoiceControlMetrics.leading))
                .padding(.trailing, max(0, inset - VoiceControlMetrics.trailing))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if module.microphoneDenied {
            Text("麦克风不可用").font(.system(size: 11)).lineLimit(1)
                .foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
        } else { Color.clear }
    }

    private var microphonePermissionButton: some View {
        Button {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(url)
            }
        } label: {
            Text("麦克风不可用").font(.system(size: 11)).lineLimit(1)
                .foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开麦克风权限设置")
        .help("打开麦克风权限设置")
    }

    static func captureButtonSize(in size: CGSize, settings: DisplaySettings) -> CGSize {
        // Old per-element point/percentage overrides are retired. Reflow the
        // transcript or stow its panel; never stretch or shrink a capture target.
        VoiceControlMetrics.captureSize
    }

    private func content(size: CGSize) -> some View {
        // Nil deliberately preserves Saytile's PingFang face at the default.
        let fontSize = settings.readableFontSize(.textSize, in: size.height)
        let lineSpacing = settings.points(.lineGap, in: size.height)
        return VStack(alignment: .leading, spacing: DisplaySettings.voiceFooterGap) {
            VStack(alignment: .leading, spacing: DisplaySettings.voiceFooterGap) {
                if let id = editing {
                    TranscriptEditor(text: Binding(get: { draft }, set: { draft = $0; module.stageDraft(id, text: $0) }),
                                     fontSize: fontSize, lineSpacing: lineSpacing)
                        .disabled(settling)
                        .onDisappear {
                            releaseEditorFocus?()
                            releaseEditorFocus = nil
                        }
                    HStack {
                        Button("取消") {
                            settling = true
                            Task { if await module.discardDraft(id) { editing = nil }; settling = false }
                        }
                        Button("保存") {
                            settling = true
                            Task { if await module.saveEdit(id, text: draft) { editing = nil }; settling = false }
                        }
                    }.controlSize(.small).disabled(settling)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: lineSpacing) {
                            if module.rows.allSatisfy({ $0.text.isEmpty && $0.recognitionState != .failed }),
                               module.capture == .paused, module.issue == nil {
                                Text("点播放按钮开始收音")
                                    .font(.caption).foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if module.hasEarlier {
                                Button("较早文字") { Task { await module.loadEarlier() } }.font(.caption2)
                            }
                            ForEach(module.rows) { row in
                                if !row.text.isEmpty {
                                    TranscriptLine(text: row.text, fontSize: fontSize, lineSpacing: lineSpacing) { panel in
                                        Task { [weak panel] in
                                            guard let text = await module.editText(row.id) else { return }
                                            releaseEditorFocus = { [weak panel] in
                                                guard let panel, panel.isKeyWindow, panel.styleMask.contains(.nonactivatingPanel) else { return }
                                                panel.makeFirstResponder(nil)
                                                NSApp.deactivate()
                                            }
                                            draft = text
                                            editing = row.id
                                        }
                                    }
                                }
                                if row.recognitionState == .failed {
                                    Button("重试识别") { Task { await module.retry(row.id) } }
                                        .font(.caption).help(row.lastError ?? "保留原音和文字")
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if module.microphoneDenied {
                    // Keep the original permission action in the opened panel;
                    // the stowed entry must remain a way back to saved text.
                    microphonePermissionButton
                } else if let issue = module.issue ?? module.insertionNotice {
                    Text(issue).font(.caption2).foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
                        .lineLimit(2).help(issue)
                }
            }
            .padding(.horizontal, settings.points(.textPadding, in: size.width))
            .frame(maxHeight: .infinity, alignment: .topLeading)

            HStack(spacing: 8) {
                copyControl
                Spacer(minLength: 0)
                captureControl
            }
            .padding(.leading, VoiceControlMetrics.leading)
            .padding(.trailing, VoiceControlMetrics.trailing)
        }
        .padding(.top, VoiceControlMetrics.top)
        .padding(.bottom, VoiceControlMetrics.bottom)
    }

    private var copyControl: some View {
        Button {
            copied = copy(module.transcript, to: pasteboard)
        } label: {
            Group {
                if copied {
                    Image(systemName: "checkmark")
                        .font(.system(size: VoiceControlMetrics.copyMarkSize, weight: .medium))
                } else {
                    VoiceCopyMark()
                        .stroke(style: StrokeStyle(lineWidth: VoiceControlMetrics.copyStroke, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: VoiceControlMetrics.copyMarkSize, height: VoiceControlMetrics.copyMarkSize)
            .frame(width: VoiceControlMetrics.copySize.width, height: VoiceControlMetrics.copySize.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(VoiceGlassControlStyle(copy: true))
        .focused($copyFocused)
        .disabled(module.transcript.isEmpty)
        .accessibilityIdentifier("voice-copy")
        .accessibilityLabel("复制当前文字").help("复制当前文字")
        .onChange(of: module.transcript) { copied = false }
        .contextMenu {
            if module.offersManualInput {
                Button("插入当前文字") { module.insertDisplayedText() }
                    .disabled(module.inserting || editing != nil || module.transcript.isEmpty)
            }
        }
    }

    private var captureControl: some View {
        let size = Self.captureButtonSize(in: .zero, settings: settings)
        return Button { Task { await module.toggle() } } label: {
            VoiceCaptureGlyph(presentation: module.control)
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(VoiceGlassControlStyle(copy: false))
        .focused($captureFocused)
        .disabled(module.busy || !module.active)
        .help(module.capture.isRunning ? "暂停收音" : "开始或恢复收音")
        .accessibilityIdentifier("voice-capture-toggle")
        .accessibilityLabel(module.capture.isRunning ? "暂停收音" : "开始或恢复收音")
        .accessibilityValue(module.control.state == .standby ? "待命" : module.control.state == .recognizing ? "正在识别" : "暂停")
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
    let size = DisplayMetric.textSize.factory.value
    return NSFont(name: "PingFangSC-Regular", size: size) ?? .systemFont(ofSize: size)
}

struct TranscriptEditor: View {
    @Binding var text: String
    let fontSize: Double?
    let lineSpacing: Double?

    var body: some View {
        TextEditor(text: $text)
            .font(Font(transcriptFont(fontSize)))
            .lineSpacing(lineSpacing ?? 0)
            .scrollContentBackground(.hidden)
    }
}

/// AppKit supplies the selection menu for selectable text. Add the row's edit action to that same menu.
struct TranscriptLine: NSViewRepresentable {
    let text: String
    var fontSize: Double? = nil
    var lineSpacing: Double? = nil
    let edit: (NSWindow?) -> Void

    final class TextView: NSTextView {
        var editLine: (() -> Void)?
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
            let menu = (super.menu(for: event)?.copy() as? NSMenu) ?? NSMenu()
            if !menu.items.isEmpty { menu.insertItem(.separator(), at: 0) }
            let item = NSMenuItem(title: "修改这段文字…", action: #selector(editThisLine), keyEquivalent: "")
            item.target = self
            menu.insertItem(item, at: 0)
            return menu
        }
        @objc private func editThisLine() { editLine?() }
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
            view.insertionPointColor = ink
            let highContrast = context.environment.colorSchemeContrast == .increased
            view.selectedTextAttributes[.backgroundColor] = highContrast
                ? NSColor.selectedTextBackgroundColor : ink.withAlphaComponent(0.28)
        }
        let font = transcriptFont(fontSize)
        if view.font != font { view.font = font }
        view.editLine = { [weak view] in edit(view?.window) }
        let textChanged = view.string != text
        if textChanged { view.string = text }
        if let spacing = lineSpacing.map({ CGFloat($0) }), textChanged || view.defaultParagraphStyle?.lineSpacing != spacing {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = spacing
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
