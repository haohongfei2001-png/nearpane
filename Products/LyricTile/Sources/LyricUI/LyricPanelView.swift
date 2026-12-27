import AppKit
import LyricCore
import LyricPlayback
import SwiftUI

private typealias ViewState<Value> = State<Value>

public struct LyricPanelView: View {
    @ObservedObject private var model: LyricAppModel
    private let inheritsHostAppearance: Bool
    private let onContentUse: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewState private var surfaceID = UUID()
    @ViewState private var pointerInside = false
    @ViewState private var hoverTask: Task<Void, Never>?
    @ViewState private var isSeeking = false
    @ViewState private var wheelSession = LyricWheelSession()
    @ViewState private var previousMotionPosition: MotionPosition?
    @FocusState private var controlsFocused: Bool

    public init(model: LyricAppModel, inheritsHostAppearance: Bool = false, onContentUse: @escaping () -> Void = {}) {
        self.model = model; self.inheritsHostAppearance = inheritsHostAppearance
        self.onContentUse = onContentUse
    }
    private var dark: Bool { (forcedScheme ?? colorScheme) == .dark }
    private var primary: Color { Color(nsColor: LyricPalette.primary(dark: dark)) }
    private var secondary: Color { Color(nsColor: LyricPalette.secondary(dark: dark)) }
    private var compact: Bool { model.panelContent == .compact }
    private let cornerRadius: CGFloat = 18
    private struct MotionPosition: Equatable {
        let selection: LyricDomain.Selection?
        let index: Int?
    }
    private var motionPosition: MotionPosition {
        .init(selection: model.snapshot.selection, index: model.currentCueIndex)
    }
    // A small upward hand-off only for adjacent, automatic playing cues.
    // Seeking, manual browsing, a new song, hover and Reduce Motion stay still.
    private var flowsUpward: Bool {
        guard !reduceMotion, !model.controlsVisible, model.browsedCueIndex == nil,
              model.seekPreviewMS == nil, !model.isPerformingCommand,
              model.snapshot.state == .playing, let previousMotionPosition,
              previousMotionPosition.selection == motionPosition.selection,
              let before = previousMotionPosition.index, let now = motionPosition.index
        else { return false }
        return now == before + 1
    }
    private var cueTransition: AnyTransition {
        guard flowsUpward else { return .identity }
        return .asymmetric(insertion: .offset(y: 8).combined(with: .opacity),
                           removal: .offset(y: -8).combined(with: .opacity))
    }
    private var forcedScheme: ColorScheme? {
        if inheritsHostAppearance { return nil }
        switch model.settings.appearance {
        case .automatic: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var body: some View {
        GeometryReader { geometry in
            if model.snapshot.selection != nil {
                ZStack {
                    surface
                    // A new song may be resolving while the Host holds the old
                    // height for a gesture. Keep the actual controls in place.
                    if geometry.size.height < LyricPanelLayout.minimumReadingHeight
                        || (compact && (!model.controlsVisible || model.rejectedSaveFailed)) {
                        compactPanel
                    } else {
                        if compact {
                            Text(compactCaption).font(.system(size: 11)).foregroundStyle(secondary)
                                .lineLimit(1).padding(.horizontal, 14)
                        } else {
                            lyrics(width: geometry.size.width, height: geometry.size.height)
                        }
                        if model.controlsVisible {
                            lyricControls(height: geometry.size.height).transition(.opacity)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    if !inheritsHostAppearance {
                      RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(contrast == .increased ? secondary.opacity(0.6)
                                      : dark ? Color.white.opacity(0.20) : Color.white.opacity(0.76), lineWidth: 1)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
                .onHover(perform: pointerChanged)
                .onChange(of: motionPosition, initial: true) { _, position in
                    previousMotionPosition = position
                }
                .onChange(of: voiceOverEnabled, initial: true) { wasEnabled, enabled in
                    // Mounting with VoiceOver off is not an interaction ending.
                    if enabled { revealControls() }
                    else if wasEnabled && !pointerInside { scheduleHide() }
                }
                .onChange(of: controlsFocused) { _, focused in
                    updateInteraction()
                    if focused { revealControls() } else if !pointerInside { scheduleHide() }
                }
                .onChange(of: model.presentation) { _, _ in
                    // Management navigation must not keep hover controls pinned.
                    if !pointerInside { releasePointerFocus(); scheduleHide() }
                }
                .onChange(of: model.songMenuIsOpen) { _, open in
                    updateInteraction()
                    if open { revealControls() }
                    else if !pointerInside { releasePointerFocus(); scheduleHide() }
                }
                .onChange(of: model.seekPreviewMS) { _, position in
                    if position == nil {
                        isSeeking = false
                        updateInteraction()
                        if !pointerInside { releasePointerFocus(); scheduleHide() }
                    }
                }
                .onChange(of: model.isVisible) { _, visible in
                    if !visible {
                        hoverTask?.cancel(); pointerInside = false; controlsFocused = false; isSeeking = false
                        model.trackInteraction(false, on: surfaceID)
                        if !model.panelInteractionActive { model.setControlsVisible(false) }
                    } else if voiceOverEnabled { revealControls() }
                }
                .onDisappear {
                    hoverTask?.cancel(); pointerInside = false; controlsFocused = false; isSeeking = false
                    model.trackInteraction(false, on: surfaceID)
                }
            } else {
                // The window is withdrawn by the controller. Its unloaded state is
                // transparent too, including first launch and native view-load checks.
                Color.clear.accessibilityHidden(true)
            }
        }
        .environment(\.colorScheme, forcedScheme ?? colorScheme)
    }

    @ViewBuilder private var surface: some View {
        if inheritsHostAppearance {
            // The host supplies the same neutral material/transparency as its
            // other modules; lyrics and all established controls stay untouched.
            Color.clear
        } else if reduceTransparency || contrast == .increased {
            dark ? Color(red: 0.157, green: 0.173, blue: 0.204)
                 : Color(red: 0.965, green: 0.965, blue: 0.961)
        } else {
            LyricMaterial()
                .overlay(dark ? Color(red: 0.125, green: 0.137, blue: 0.161).opacity(0.66)
                         : Color(red: 0.99, green: 0.99, blue: 0.986).opacity(0.56))
                .overlay {
                    LinearGradient(colors: [.white.opacity(dark ? 0.035 : 0.14), .clear],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
        }
    }

    private func lyrics(width: CGFloat, height: CGFloat) -> some View {
        let feedback = model.playbackFeedback
        let supplement = feedback?.summary ?? model.translationText ?? model.backgroundText
            ?? (model.document?.timingLevel == .some(.none) ? LyricLocalization.text("未同步歌词", "Unsynced lyrics") : nil)
        let hasSupplement = supplement != nil
        let font = LyricPanelLayout.currentLineFontSize(width: width, largeText: model.settings.largeText)
        let layout = LyricPanelLayout.readingLayout(for: model.currentCue?.text,
            fontSize: font, availableWidth: width - 28, hasSupplement: hasSupplement,
            controlsVisible: model.controlsVisible, height: height)
        let quiet = inheritsHostAppearance && layout.contextRadius == 2
        return VStack(alignment: .center, spacing: layout.spacing) {
            if !quiet && layout.contextRadius == 2 { contextLine(at: -2) }
            if layout.contextRadius >= 1 { contextLine(at: -1) }
            VStack(alignment: .center, spacing: 3) {
                ZStack {
                    currentLine(fontSize: font)
                }
                .frame(maxWidth: .infinity)
                .frame(height: layout.viewportHeight)
                .clipped()
                .lyricLayoutProbe("lyric-current-viewport")
                if let supplement, !model.controlsVisible {
                    Text(supplement).font(.system(size: 11)).foregroundStyle(secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .center)
                        .frame(height: 13).help(feedback?.detail ?? supplement)
                        .accessibilityLabel(feedback?.detail ?? supplement)
                        .accessibilityIdentifier(feedback == nil ? "lyric-reading-supplement" : "lyric-playback-feedback")
                        .background {
                            if feedback != nil { LyricAuxiliaryLayoutMarker(id: "lyric-playback-feedback") }
                        }
                }
            }
            if layout.contextRadius >= 1 { contextLine(at: 1) }
            if !quiet && layout.contextRadius == 2 { contextLine(at: 2) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, LyricPanelLayout.verticalInset(for: height))
        .overlay(alignment: .bottom) {
            if quiet, let position = model.playbackPositionMS, let duration = model.durationMS, duration > 0 {
                GeometryReader { bounds in
                    Capsule().fill(primary.opacity(0.10))
                        .overlay(alignment: .leading) {
                            Capsule().fill(primary.opacity(0.66))
                                .frame(width: bounds.size.width * min(1, max(0, CGFloat(position) / CGFloat(duration))))
                        }
                }
                .frame(height: 2).padding(.horizontal, 17)
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .offset(y: layout.centerOffset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .animation(flowsUpward ? .easeOut(duration: 0.18) : nil, value: motionPosition)
    }

    private func contextLine(at distance: Int) -> some View {
        let near = abs(distance) == 1
        let text = model.contextText(at: distance)
        return ZStack {
            Text(text ?? " ")
                .font(.system(size: near ? 14 : 12, weight: .regular))
                .foregroundStyle(contrast == .increased ? secondary : primary.opacity(near ? 0.76 : 0.60))
                .multilineTextAlignment(.center)
                .lineLimit(1).truncationMode(.tail)
                .padding(.leading, inheritsHostAppearance ? 3 : 0)
                .frame(maxWidth: .infinity, alignment: inheritsHostAppearance ? .leading : .center)
                .id(text)
                .transition(cueTransition)
        }
        .frame(height: near ? 20 : 16)
        .clipped()
        .opacity(model.controlsVisible || text == nil ? 0 : 1)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    @ViewBuilder private func currentLine(fontSize: CGFloat) -> some View {
        if let cue = model.currentCue {
            let documentID = model.displayDocumentID
            LyricGlyphText(cue: cue, anchor: model.snapshot.anchor,
                           sourceAdvanceMS: model.sourceAdvanceMS, userAdvanceMS: model.advanceMS,
                           tokenHighlight: model.frame.phase == .syncedToken && model.browsedCueIndex == nil,
                           animate: model.canAnimateTokens, fontSize: fontSize, dark: dark,
                           browse: { delta in
                               guard model.displayDocumentID == documentID else { return }
                               model.browse(by: delta)
                           })
                .panelAlignment(inheritsHostAppearance)
                .sharingWheel(wheelSession)
                .readingInteraction(documentID: documentID, revision: model.readingFollowRevision,
                    onScroll: { model.readWithinCue($0, documentID: documentID) })
                .id((documentID?.uuidString ?? "") + ":" + cue.id).transition(cueTransition)
        } else {
            let placeholder = model.snapshot.state == .paused ? LyricLocalization.text("已暂停", "Paused")
                : model.frame.phase == .interlude ? LyricLocalization.text("间奏", "Interlude")
                : LyricLocalization.text("歌词暂不可用", "Lyrics unavailable")
            Text(placeholder)
                .font(.system(size: 16, weight: .medium)).foregroundStyle(secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    /// The quiet compact state uses its full reading width. Artwork belongs to
    /// the existing hover/accessible control state, including songs without lyrics.
    private var compactPanel: some View {
        VStack(spacing: 4) {
            trackSummary(interactive: model.controlsVisible, artworkSize: 36)
            if model.rejectedSaveFailed {
                Button(LyricLocalization.text("仅本次隐藏，重试停用", "Hidden for now. Retry dismissal")) {
                    model.rejectCurrentLyrics()
                }.font(.system(size: 11)).buttonStyle(.plain)
                    .accessibilityIdentifier("lyrics-dismiss-retry")
            } else if model.controlsVisible {
                transport(compact: true)
                progress
            } else {
                Text(compactCaption).font(.system(size: 11)).foregroundStyle(secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var compactCaption: String {
        if model.snapshot.state == .paused { return LyricLocalization.text("已暂停", "Paused") }
        if model.savingRejection { return LyricLocalization.text("正在保存停用设置", "Saving dismissal") }
        if model.hasCandidateChoices { return LyricLocalization.text("请选择歌词版本", "Choose a version") }
        if model.hasRejectedLyrics && !model.isResolving { return LyricLocalization.text("已停用这份歌词", "Lyric version dismissed") }
        return switch model.frame.phase {
        case .resolving: LyricLocalization.text("正在查找歌词", "Finding lyrics…")
        case .instrumental: LyricLocalization.text("纯音乐", "Instrumental")
        case .sourceUnavailable: LyricLocalization.text("暂时无法取得歌词", "Lyrics unavailable")
        case .positionUnavailable:
            model.document == nil ? (model.lyricFailure == nil ? LyricLocalization.text("暂无歌词", "No lyrics") : LyricLocalization.text("暂时无法取得歌词", "Lyrics unavailable")) : LyricLocalization.text("歌词暂未同步", "Lyrics are not synced")
        case .notFound: LyricLocalization.text("暂无歌词", "No lyrics")
        case .noPlayback: ""
        case .interlude: LyricLocalization.text("间奏", "Interlude")
        case .syncedLine, .syncedToken, .plainText: LyricLocalization.text("暂无歌词", "No lyrics")
        }
    }

    private func lyricControls(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            trackSummary(interactive: true, artworkSize: LyricPanelLayout.headerHeight)
            Spacer(minLength: 0)
            transport(compact: false)
            progress.padding(.top, LyricPanelLayout.progressGap)
        }
        .padding(.horizontal, 14).padding(.vertical, LyricPanelLayout.verticalInset(for: height))
    }

    private func trackSummary(interactive: Bool, artworkSize: CGFloat) -> some View {
        HStack(spacing: 8) {
            if interactive, model.snapshot.player != nil {
                Button { onContentUse(); model.openPlayer() } label: { artwork(size: artworkSize) }
                    .buttonStyle(.plain)
                    .help(LyricLocalization.text("打开\(model.snapshot.player?.displayName ?? "播放器")", "Open \(model.snapshot.player?.displayName ?? "player")"))
                    .accessibilityLabel(LyricLocalization.text("打开\(model.snapshot.player?.displayName ?? "播放器")", "Open \(model.snapshot.player?.displayName ?? "player")"))
                    .focused($controlsFocused)
            }
            VStack(alignment: .leading, spacing: 2) {
                if interactive {
                    LyricSongMenu(model: model, dark: dark, allowsManagement: !inheritsHostAppearance, onContentUse: onContentUse)
                        .frame(height: 16)
                        .accessibilityIdentifier("lyric-track-title")
                        .lyricLayoutProbe("lyric-track-title")
                }
                else {
                    Text(model.title).font(.system(size: 12, weight: .medium)).foregroundStyle(primary)
                        .lineLimit(1).help(model.title)
                }
                if let feedback = model.playbackFeedback {
                    Text(feedback.summary).font(.system(size: 11)).foregroundStyle(primary)
                        .lineLimit(1).help(feedback.detail)
                        .accessibilityLabel(feedback.detail)
                        .accessibilityIdentifier("lyric-playback-feedback")
                        .background(LyricAuxiliaryLayoutMarker(id: "lyric-playback-feedback"))
                // The sidebar owns import. Keep its failure readable in the
                // existing secondary row even when no artist was supplied.
                } else if inheritsHostAppearance, let message = model.actionMessage, message == model.lyricFailure {
                    Text(message).font(.system(size: 11)).foregroundStyle(primary)
                        .lineLimit(1).help(message)
                        .accessibilityIdentifier("lyric-action-feedback")
                } else if !model.artist.isEmpty {
                    Text(model.artist).font(.system(size: 11)).foregroundStyle(secondary)
                        .lineLimit(1).help(model.artist)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if interactive, !compact, model.browsedCueIndex != nil {
                Button { onContentUse(); model.returnToCurrent() } label: {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 11, weight: .medium))
                        .frame(width: 22, height: 26)
                }
                .buttonStyle(.plain).foregroundStyle(secondary)
                .help(LyricLocalization.text("回到当前句", "Return to current line")).accessibilityLabel(LyricLocalization.text("回到当前句", "Return to current line"))
                .accessibilityIdentifier("lyric-return-to-current")
                .focused($controlsFocused)
            }
        }
        .frame(height: artworkSize)
        .lyricLayoutProbe("lyric-track-summary")
    }

    private func artwork(size: CGFloat) -> some View {
        Group {
            if let artwork = model.artwork { Image(nsImage: artwork).resizable().scaledToFill() }
            else {
                RoundedRectangle(cornerRadius: 7).fill(secondary.opacity(0.09))
                    .overlay(Image(systemName: "music.note").font(.system(size: 14)).foregroundStyle(secondary))
            }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: 7))
        .background(LyricAuxiliaryLayoutMarker(id: "lyric-artwork"))
        .accessibilityHidden(true)
    }

    private func transport(compact: Bool) -> some View {
        HStack(spacing: compact ? 14 : 18) {
            transportButton("backward.end.fill", compact: compact, label: LyricLocalization.text("上一首", "Previous track"), enabled: model.snapshot.capabilities.canPrevious) { model.perform(.previous) }
                .accessibilityIdentifier("lyric-previous-track")
            transportButton(model.snapshot.state == .playing ? "pause.fill" : "play.fill", compact: compact,
                            label: model.snapshot.state == .playing ? LyricLocalization.text("暂停", "Pause") : LyricLocalization.text("播放", "Play"),
                            enabled: model.canTogglePlayback,
                            primaryButton: true) { model.togglePlayback() }
                .accessibilityIdentifier("lyric-playback-toggle")
            transportButton("forward.end.fill", compact: compact, label: LyricLocalization.text("下一首", "Next track"), enabled: model.snapshot.capabilities.canNext) { model.perform(.next) }
                .accessibilityIdentifier("lyric-next-track")
        }
        .frame(maxWidth: .infinity)
        .lyricLayoutProbe("lyric-transport-row")
        .help(model.actionMessage ?? LyricLocalization.text("控制\(model.snapshot.player?.displayName ?? "当前播放器")", "Control \(model.snapshot.player?.displayName ?? "current player")"))
    }
    private func transportButton(_ symbol: String, compact: Bool, label: String, enabled: Bool,
                                 primaryButton: Bool = false, action: @escaping () -> Void) -> some View {
        Button { onContentUse(); action() } label: {
            Image(systemName: symbol).font(.system(size: compact ? 14 : 16, weight: .medium))
                .frame(width: compact ? 26 : LyricPanelLayout.transportHeight,
                       height: compact ? 26 : LyricPanelLayout.transportHeight)
                .contentShape(Rectangle())
                .background(primaryButton ? (dark ? Color.white.opacity(0.08) : Color.white.opacity(0.6)) : .clear, in: Circle())
        }
        .buttonStyle(.plain).foregroundStyle(primary)
        .disabled(!enabled || model.isPerformingCommand || !model.ownsSession)
        .accessibilityLabel(label).help(model.actionMessage ?? label).focused($controlsFocused)
        .lyricLayoutProbe("lyric-transport-" + symbol)
    }

    private var progress: some View {
        HStack(spacing: 5) {
            Text(Self.time(model.seekPreviewMS ?? model.playbackPositionMS))
                .accessibilityIdentifier("lyric-progress-elapsed")
                .lyricLayoutProbe("lyric-progress-elapsed")
            Group {
                if model.snapshot.capabilities.canSeek, let duration = model.durationMS, model.playbackPositionMS != nil {
                    Slider(value: Binding(get: { Double(model.seekPreviewMS ?? model.playbackPositionMS ?? 0) },
                                          set: { onContentUse(); model.previewSeek(to: $0) }),
                           in: 0...Double(duration), onEditingChanged: { editing in
                        isSeeking = editing
                        updateInteraction()
                        if editing { onContentUse(); model.beginSeek() }
                        else {
                            model.finishSeek()
                            if !pointerInside { releasePointerFocus(); scheduleHide() }
                        }
                    })
                    .controlSize(.mini).tint(primary).disabled(!model.canSeek)
                    .accessibilityIdentifier("lyric-track-position")
                    .accessibilityLabel(LyricLocalization.text("歌曲进度", "Track position")).focused($controlsFocused)
                } else {
                    GeometryReader { geometry in
                        Capsule().fill(secondary.opacity(0.18)).overlay(alignment: .leading) {
                            if let position = model.playbackPositionMS, let duration = model.durationMS {
                                Capsule().fill(primary).frame(width: geometry.size.width * min(1, max(0, Double(position) / Double(duration))))
                            }
                        }
                    }
                    .frame(height: 3)
                    .accessibilityLabel(model.playbackPositionMS == nil ? LyricLocalization.text("当前播放器未提供进度", "This player does not report playback position") : LyricLocalization.text("当前播放器不支持拖动进度", "This player does not support seeking"))
                }
            }.frame(maxWidth: .infinity)
                .lyricLayoutProbe("lyric-progress-track")
            Text(Self.time(model.durationMS))
                .accessibilityIdentifier("lyric-progress-duration")
                .lyricLayoutProbe("lyric-progress-duration")
        }
        .font(.system(size: 10, design: .monospaced)).foregroundStyle(secondary)
        .frame(height: LyricPanelLayout.progressHeight)
        .lyricLayoutProbe("lyric-progress-row")
    }
    public static func time(_ milliseconds: Int64?) -> String {
        guard let milliseconds, milliseconds >= 0 else { return "—:—" }
        let seconds = milliseconds / 1000
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
    private func pointerChanged(_ inside: Bool) {
        guard inside != pointerInside else { return }
        pointerInside = inside
        updateInteraction()
        if inside { revealControls() }
        else { releasePointerFocus(); scheduleHide() }
    }
    private func releasePointerFocus() {
        if !voiceOverEnabled, !isSeeking, !model.songMenuIsOpen { controlsFocused = false }
        updateInteraction()
    }
    private func updateInteraction() {
        model.trackInteraction(pointerInside || controlsFocused || isSeeking || model.songMenuIsOpen, on: surfaceID)
    }
    private func revealControls() {
        hoverTask?.cancel()
        hoverTask = nil
        withAnimation(.easeOut(duration: reduceMotion ? 0 : 0.14)) { model.setControlsVisible(true) }
    }
    private func scheduleHide() {
        hoverTask?.cancel()
        // An idle panel must not arm a timer against a future reveal.
        guard model.controlsVisible else { hoverTask = nil; return }
        let generation = model.controlsRevealGeneration
        hoverTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
            guard !Task.isCancelled, generation == model.controlsRevealGeneration,
                  !voiceOverEnabled, !pointerInside, !isSeeking, !controlsFocused,
                  !model.songMenuIsOpen, !model.panelInteractionActive, model.seekPreviewMS == nil else { return }
            withAnimation(.easeOut(duration: reduceMotion ? 0 : 0.16)) { model.setControlsVisible(false) }
        }
    }
}

// Native layout verification uses the existing noninteractive marker only
// in development builds. Release controls carry no extra probe views.
private extension View {
    @ViewBuilder func lyricLayoutProbe(_ id: String) -> some View {
        #if DEBUG
        background(LyricAuxiliaryLayoutMarker(id: id))
        #else
        self
        #endif
    }
}

private struct LyricMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover; view.blendingMode = .behindWindow; view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
