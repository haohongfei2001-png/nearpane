#if canImport(NearpaneLyricsModule)
import AppKit
import Combine
import Foundation
import LyricPlayback
import LyricCore
import LyricUI
import NearpaneCore
import NearpaneLyricsModule
import Observation
import SwiftUI

private typealias ViewState<Value> = State<Value>

/// One resident lyric session per Host, not a separate app or NSPanel.
@Observable @MainActor
final class HostLyrics: HostModule {
    let module: NearpaneLyricsModule
    private(set) var height: Double = 0
    private(set) var hasRenderableTrack = false
    private(set) var status = "等待播放音乐"
    private(set) var requested = false
    var openingFailed: (() -> Void)?
    @ObservationIgnored var requestManagementPage: ((String) -> Void)?
    private let verificationOnly: Bool
    @ObservationIgnored var heightDidChange: (() -> Void)?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var subscriptions = Set<AnyCancellable>()
    @ObservationIgnored private var pendingRefresh = false
    @ObservationIgnored private var mountedSurfaces = Set<UUID>()
    private var mounted: Bool { !mountedSurfaces.isEmpty }
    @ObservationIgnored private var hostHidden = true

    init(directory: URL, verificationOnly: Bool = false, helperDirectory: URL? = nil) {
        #if DEBUG
        self.verificationOnly = verificationOnly
        #else
        self.verificationOnly = false
        #endif
        module = NearpaneLyricsModule(storageURL: directory, helperDirectory: helperDirectory)
        module.openManagementPage = { [weak self] page in self?.requestManagementPage?(page.rawValue) }
        module.model.objectWillChange.sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &subscriptions)
        module.$isPresented.sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &subscriptions)
    }

    func start() throws {
        requested = true; status = "正在连接播放器"
        if verificationOnly { refresh() } else { reconcile() }
    }
    func stop() {
        requested = false
        status = "已停用"
        hasRenderableTrack = false
        let changed = height != 0
        height = 0
        updateVisibility()
        if changed { heightDidChange?() }
        if !verificationOnly { reconcile() }
    }
    func suspend() { stop() }
    func resume() throws { try start() }
    func perform(_ action: ModuleAction) throws {}
    func snapshot() throws -> ModuleProjection { .init(message: status) }
    func finishStopping() async { stop(); await worker?.value }

    private func reconcile() {
        guard worker == nil else { return }
        worker = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { worker = nil }
            while true {
                if requested {
                    let acquired = await module.activate(takingOverStandalone: true)
                    if !requested { continue }
                    if !acquired {
                        status = module.model.ownershipMessage ?? "无法启动歌词模块"
                        openingFailed?()
                        return
                    }
                    refresh()
                    return
                }
                _ = await module.deactivate()
                refresh()
                if !requested { return }
            }
        }
    }

    func setMounted(_ mounted: Bool, surface: UUID) {
        if mounted {
            mountedSurfaces.insert(surface)
        } else if mountedSurfaces.remove(surface) != nil && mountedSurfaces.isEmpty {
            // The last view may already be gone when isVisible changes.
            clearPanelInteraction()
        }
        updateVisibility()
        scheduleRefresh()
    }
    func setHostHidden(_ hidden: Bool) {
        hostHidden = hidden
        if hidden { clearPanelInteraction() }
        updateVisibility()
        scheduleRefresh()
    }
    private func clearPanelInteraction() {
        // A disappearing SwiftUI slider need not send an editing-ended event.
        // Retire the preview and the seek's track identity together.
        module.model.cancelSeek()
        if module.model.panelInteractionActive { module.model.panelInteractionActive = false }
        module.model.setControlsVisible(false)
    }
    private func scheduleRefresh() {
        guard !pendingRefresh else { return }
        pendingRefresh = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            pendingRefresh = false
            refresh()
        }
    }
    private func refresh() {
        let model = module.model
        let interacting = !hostHidden && mounted &&
            (model.panelInteractionActive || model.songMenuIsOpen || model.seekPreviewMS != nil)
        let sessionReady = requested && module.isPresented && (model.ownsSession || verificationOnly)
        let hasTrack = sessionReady && model.snapshot.player != nil && model.snapshot.selection != nil
        if hasRenderableTrack != hasTrack { hasRenderableTrack = hasTrack }
        // The player session survives pause. The sidebar only yields its
        // otherwise unoccupied workspace to actual, current playback.
        let visible = hasTrack && model.snapshot.state == .playing
        let natural = Double(model.panelContent == .lyrics ? LyricPanelLayout.lyricsHeight : LyricPanelLayout.compactHeight)
        // During an active menu, hover or seek, settle the new track's data
        // immediately but don't move transport controls under the pointer.
        let next = visible ? (interacting && height > 0 ? height : natural) : 0
        let changed = height != next
        if changed { height = next }
        let nextStatus: String
        if !requested { nextStatus = "已停用" }
        else if !module.isPresented { nextStatus = model.ownershipMessage ?? "等待歌词会话" }
        else if model.snapshot.requiresAuthorization { nextStatus = "需要允许播放器自动化权限" }
        else if model.snapshot.state == .paused && hasTrack { nextStatus = "已暂停 · 恢复播放后自动显示" }
        else { nextStatus = model.snapshot.statusMessage ?? (visible ? "正在跟随播放器" : "播放音乐时自动显示") }
        if status != nextStatus { status = nextStatus }
        updateVisibility()
        if changed { heightDidChange?() }
        if requested && !module.isPresented && worker == nil && !verificationOnly {
            // Another client explicitly took the shared session. Do not ping-pong.
            openingFailed?()
        }
    }
    #if DEBUG
    func installVerificationSnapshot(_ snapshot: PlaybackSnapshot, document: LyricDomain.Document? = nil) -> Bool {
        guard verificationOnly else { return false }
        module.installVerificationSnapshot(snapshot, document: document)
        refresh()
        return true
    }

    func clearVerificationControls() -> Bool {
        guard verificationOnly, !module.model.ownsSession else { return false }
        module.model.setControlsVisible(false)
        return true
    }

    func showVerificationControls() -> Bool {
        guard verificationOnly, !module.model.ownsSession else { return false }
        module.model.setControlsVisible(true)
        return true
    }
    #endif

    @ObservationIgnored private var readerVisible = false
    func showReader(_ visible: Bool) {
        readerVisible = visible
        updateVisibility()
    }

    private func updateVisibility() {
        let visible = requested && (readerVisible || (height > 0 && mounted)) && !hostHidden && module.isPresented
        guard module.model.isVisible != visible else { return }
        // A pause or stop can withdraw a visible card before SwiftUI unmounts
        // it. A rapid resume must not revive its interrupted gesture.
        if !visible { clearPanelInteraction() }
        module.model.isVisible = visible
    }
}

struct HostLyricsCard: View {
    let lyrics: HostLyrics
    var presented = true
    var onContentUse: () -> Void = {}
    @ViewState private var surfaceID = UUID()
    var body: some View {
        GeometryReader { geometry in
            // Size controls to the visible board first. Only exceptionally
            // short workspaces need the outer scroller as a fallback.
            let minimumHeight = min(LyricPanelLayout.minimumReadingHeight, CGFloat(lyrics.height))
            ScrollView(.vertical) {
                Group {
                    if lyrics.hasRenderableTrack {
                        NearpaneLyricsView(module: lyrics.module, onContentUse: onContentUse)
                    } else {
                        // The user explicitly opened this workspace. Normal idle,
                        // a pending session and missing Automation permission
                        // must be usable states rather than an empty card.
                        HostLyricsIdleCard(lyrics: lyrics, model: lyrics.module.model, onContentUse: onContentUse)
                    }
                }
                    .frame(height: max(geometry.size.height, minimumHeight))
                    .background {
                        HostLyricsScrollSemantics()
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
            }
            .scrollDisabled(geometry.size.height >= minimumHeight)
            .scrollIndicators(.never)
        }
            .onAppear { lyrics.setMounted(presented, surface: surfaceID) }
            .onChange(of: presented) { _, visible in lyrics.setMounted(visible, surface: surfaceID) }
            .onDisappear { lyrics.setMounted(false, surface: surfaceID) }
    }
}

/// Only the idle surface observes action/permission state; it must not make
/// the ordinary playing card redraw on every playback position update.
private struct HostLyricsIdleCard: View {
    let lyrics: HostLyrics
    @ObservedObject var model: LyricAppModel
    let onContentUse: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            IdlePlayerStatus(message: model.actionMessage ?? lyrics.status)
            if model.snapshot.requiresAuthorization, let player = model.snapshot.player,
               player == .appleMusic || player == .spotify {
                Button(model.requestingPlayerAuthorization ? "正在连接…" : "允许访问") {
                    onContentUse()
                    model.requestPlayerAuthorization(player)
                }
                .disabled(!model.ownsSession || model.requestingPlayerAuthorization)
                .buttonStyle(.borderless)
                .accessibilityIdentifier("nearpane-lyrics-authorize-player")
            } else {
                IdlePlayerPicker(selection: model.settings.player) { player in
                    onContentUse()
                    model.selectPlayer(player)
                }
                .frame(maxWidth: 158)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Keep the visible status and its spoken value on the same native element.
/// SwiftUI can omit static text inside the two nested music scroll areas.
private struct IdlePlayerStatus: NSViewRepresentable {
    let message: String

    func makeNSView(context: Context) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: message)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.maximumNumberOfLines = 3
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setAccessibilityElement(true)
        label.setAccessibilityRole(.staticText)
        label.setAccessibilityIdentifier("nearpane-lyrics-idle-status")
        return label
    }

    func updateNSView(_ label: NSTextField, context: Context) {
        if label.stringValue != message { label.stringValue = message }
        label.setAccessibilityValue(message)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0, let cell = nsView.cell else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: CGFloat.greatestFiniteMagnitude)
        return CGSize(width: width, height: ceil(cell.cellSize(forBounds: bounds).height))
    }
}

/// SwiftUI's nested popup adaptor can discard the label and identifier of
/// a hidden-label Picker. Assign them to the actual selectable AppKit control.
private struct IdlePlayerPicker: NSViewRepresentable {
    let selection: PlayerID?
    let select: (PlayerID?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(select: select) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.controlSize = .small
        popup.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        popup.addItem(withTitle: "自动")
        for player in PlayerID.allCases {
            popup.addItem(withTitle: player.displayName)
            popup.lastItem?.representedObject = player.rawValue
        }
        popup.target = context.coordinator
        popup.action = #selector(Coordinator.choose(_:))
        popup.setAccessibilityLabel("跟随播放器")
        popup.setAccessibilityIdentifier("nearpane-lyrics-idle-player")
        // AppKit can publish the menu action on the cell instead of the view.
        // Give that existing action the same accessible name.
        (popup.cell as? NSPopUpButtonCell)?.setAccessibilityLabel("跟随播放器")
        popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return popup
    }

    func updateNSView(_ popup: NSPopUpButton, context: Context) {
        context.coordinator.select = select
        let index = selection.flatMap { PlayerID.allCases.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        if popup.indexOfSelectedItem != index { popup.selectItem(at: index) }
    }

    @MainActor final class Coordinator: NSObject {
        var select: (PlayerID?) -> Void
        init(select: @escaping (PlayerID?) -> Void) { self.select = select }
        @objc func choose(_ sender: NSPopUpButton) {
            let raw = sender.selectedItem?.representedObject as? String
            select(raw.flatMap(PlayerID.init(rawValue:)))
        }
    }
}

/// SwiftUI may omit the semantic ScrollView wrapper inside nested scroll areas.
/// Identify the existing native container without replacing it or its children.
private struct HostLyricsScrollSemantics: NSViewRepresentable {
    func makeNSView(context: Context) -> ProbeView { ProbeView() }
    func updateNSView(_ view: ProbeView, context: Context) { view.configureAfterAttachment() }
    static func dismantleNSView(_ view: ProbeView, coordinator: ()) { view.dismantle() }

    final class ProbeView: NSView {
        private weak var identifiedScrollView: NSScrollView?
        private var previousIdentifier: String?
        private var previousLabel: String?
        private var dismantled = false
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            configureAfterAttachment()
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configureAfterAttachment()
        }
        override func layout() {
            super.layout()
            configure()
        }
        func configureAfterAttachment() {
            configure()
            DispatchQueue.main.async { [weak self] in self?.configure() }
        }
        func dismantle() {
            dismantled = true
            restoreIdentity()
        }
        private func restoreIdentity() {
            guard let scroll = identifiedScrollView else { return }
            if scroll.accessibilityIdentifier() == "nearpane-lyrics-card" {
                scroll.setAccessibilityIdentifier(previousIdentifier)
            }
            if scroll.accessibilityLabel() == "音乐板" { scroll.setAccessibilityLabel(previousLabel) }
            identifiedScrollView = nil
        }
        private func configure() {
            guard !dismantled, let window, let scroll = enclosingScrollView,
                  scroll.window === window else { return }
            if identifiedScrollView !== scroll {
                restoreIdentity()
                identifiedScrollView = scroll
                previousIdentifier = scroll.accessibilityIdentifier()
                previousLabel = scroll.accessibilityLabel()
            }
            if scroll.accessibilityIdentifier() != "nearpane-lyrics-card" {
                scroll.setAccessibilityIdentifier("nearpane-lyrics-card")
            }
            if scroll.accessibilityLabel() != "音乐板" { scroll.setAccessibilityLabel("音乐板") }
        }
    }
}

/// Host settings only: no independent startup, update, position or panel settings.
struct HostLyricsSettings: View {
    let lyrics: HostLyrics
    @ObservedObject var model: LyricAppModel
    var openPermissions: (() -> Void)? = nil

    var body: some View {
        Form {
            Section("播放") {
                if model.settings.sessionOnly {
                    Text("原音乐设置无法安全改写，已保留原件。本次修改仅在当前会话有效。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if model.settings.requiresPlayerChoice {
                    Text("无法确认原播放器选择，已暂停跟随。请重新选择播放器。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Picker("跟随播放器", selection: Binding(get: {
                    model.settings.requiresPlayerChoice ? "unselected" : model.settings.preferredPlayer
                }, set: {
                    model.selectPlayer($0.flatMap(PlayerID.init(rawValue:)))
                })) {
                    if model.settings.requiresPlayerChoice {
                        Text("请选择").tag(Optional("unselected")).disabled(true)
                    }
                    Text("自动").tag(String?.none)
                    ForEach(PlayerID.allCases, id: \.self) { player in
                        Text(player.displayName).tag(Optional(player.rawValue))
                    }
                }
                .accessibilityIdentifier("nearpane-lyrics-player")
                if model.snapshot.requiresAuthorization {
                    LabeledContent("播放器访问", value: "尚未允许")
                    Button("查看权限…") {
                        if let openPermissions { openPermissions() }
                        else { model.openAutomationSettings() }
                    }
                    .accessibilityIdentifier("nearpane-lyrics-open-permissions")
                } else if model.ownsSession, model.snapshot.selection == nil, model.snapshot.statusMessage != nil {
                    LabeledContent("播放器", value: "暂时无法连接")
                    Button("重新连接") { model.reconnect() }
                        .disabled(model.isPerformingCommand)
                        .accessibilityIdentifier("nearpane-lyrics-reconnect")
                }
            }
            Section("歌词") {
                Picker("文字大小", selection: $model.settings.largeText) {
                    Text("标准").tag(false)
                    Text("大").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("nearpane-lyrics-text-size")
                Picker("中文歌词字形",
                       selection: Binding(get: { model.settings.chineseScript }, set: { model.settings.chineseScript = $0 })) {
                    Text("简体优先").tag(LyricChineseScript.simplified)
                    Text("保留原文").tag(LyricChineseScript.original)
                }
                .accessibilityIdentifier("nearpane-lyrics-chinese-script")
                Toggle("显示翻译", isOn: $model.settings.showTranslation)
                    .accessibilityIdentifier("nearpane-lyrics-translation")
                Toggle("在线查找歌词", isOn: $model.settings.onlineLyrics)
                    .accessibilityIdentifier("nearpane-lyrics-online")
                if model.settings.onlineLyrics {
                    Text("在线查找会向 LRCLIB、网易云音乐发送歌曲名和歌手等信息，用于匹配歌词。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let selection = model.snapshot.selection {
                Section("当前歌曲") {
                    if let title = selection.recording.title, !title.isEmpty {
                        LabeledContent("歌曲", value: title)
                    }
                    managementLink("完整歌词", page: .fullLyrics, identifier: "nearpane-lyrics-full")
                    if model.document != nil {
                        managementLink("歌词来源", page: .source, identifier: "nearpane-lyrics-source")
                        if model.canAdjustTiming {
                            managementLink("时间校准", page: .adjustment, identifier: "nearpane-lyrics-adjustment")
                        }
                    }
                    if model.ownsSession {
                        if model.settings.onlineLyrics {
                            managementLink("选择歌词版本", page: .candidates, identifier: "nearpane-lyrics-candidates")
                        }
                        Button("导入歌词…") { model.importLyrics() }
                            .accessibilityIdentifier("nearpane-lyrics-import")
                    }
                }
            }
            if let message = actionMessage {
                Section {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("nearpane-lyrics-action-status")
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .controlSize(.small)
        .scrollContentBackground(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nearpane-lyrics-settings")
    }

    private var actionMessage: String? {
        guard let message = model.actionMessage, !message.isEmpty else { return nil }
        // These results already have a single owner on the permissions page.
        // Keep song/import failures here without repeating authorization output.
        if message == "已允许访问播放器。播放一首歌后，音乐板会自动出现。"
            || message == "请先打开这个播放器，再点击允许访问。"
            || message.hasPrefix("播放器访问未获允许。")
            || message.hasPrefix("暂时无法连接播放器（") { return nil }
        return message
    }

    private func managementLink(_ title: String, page: LyricAuxiliaryPage, identifier: String) -> some View {
        Button { model.show(page) } label: {
            HStack {
                Text(title)
                Spacer(minLength: 12)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

/// All lyric management content stays inside the Host's existing main window.
private struct SongTransport: View {
    @ObservedObject var model: LyricAppModel
    var body: some View {
        Button { model.togglePlayback() } label: {
            Image(systemName: model.snapshot.state == .playing ? "pause.fill" : "play.fill")
                .frame(width: 30, height: 30).background(.primary.opacity(0.065), in: Circle())
        }.buttonStyle(.plain).disabled(!model.ownsSession || model.isPerformingCommand)
            .accessibilityLabel(model.snapshot.state == .playing ? "暂停" : "播放")
    }
}

struct ModuleSongPreview: View {
    @ObservedObject var model: LyricAppModel
    var body: some View {
        if model.snapshot.selection != nil {
            HStack(spacing: 12) {
                if let artwork = model.artwork {
                    Image(nsImage: artwork).resizable().scaledToFill().frame(width: 74, height: 74)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    WorkbenchGlyph(.music, size: 26).frame(width: 52, height: 52)
                        .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.title).font(.headline).lineLimit(1)
                    Text(model.artist).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                SongTransport(model: model)
            }
        } else { Text("当前没有歌曲").foregroundStyle(.secondary) }
    }
}

/// A bookmark outlives the reader, but never stores a second copy of the lyrics.
@Observable @MainActor final class LyricReadingPosition {
    var query = ""
    var index = 0
    var top: String?
    var beforeSearch: String?
    var following = true
    var song: String?

    func update(query next: String) {
        guard query != next else { return }
        if query.isEmpty && !next.isEmpty { beforeSearch = top }
        if next.isEmpty { top = beforeSearch; beforeSearch = nil }
        query = next
        index = 0
    }

    func switchSong(_ id: String?) {
        guard song != id else { return }
        top = nil
        beforeSearch = nil
        following = true
        song = id
        index = 0
    }
}

struct LyricHit: Equatable {
    let id: String
    let range: NSRange
    static func matches(_ lines: [(String, String)], query: String) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        return lines.flatMap { id, text -> [Self] in
            var result = [Self]()
            var start = text.startIndex
            while start < text.endIndex, let match = text.range(of: term,
                options: [.caseInsensitive, .diacriticInsensitive], range: start..<text.endIndex),
                match.upperBound > start {
                result.append(Self(id: id, range: NSRange(match, in: text)))
                start = match.upperBound
            }
            return result
        }
    }
}

struct WorkbenchLyricsReader: View {
    let lyrics: HostLyrics
    @ObservedObject var model: LyricAppModel
    @Bindable var position: LyricReadingPosition
    @Environment(\.workbenchCompact) private var compact
    @Environment(\.isEnabled) private var enabled
    @ViewState private var matches = [LyricHit]()
    @ViewState private var reveal = 0
    private var currentID: String? {
        let ids = Set(model.frame.presentedCues.map(\.cueID))
        return model.leadCues.first(where: { ids.contains($0.id) })?.id
    }
    private var hit: LyricHit? { matches.indices.contains(position.index) ? matches[position.index] : nil }
    private func search() {
        guard !position.query.isEmpty else { matches.removeAll(); return }
        matches = LyricHit.matches(model.leadCues.map { ($0.id, $0.text) }, query: position.query)
        if !matches.indices.contains(position.index) { position.index = 0 }
        if !matches.isEmpty { reveal &+= 1 }
    }
    private func step(_ increment: Int) {
        guard !matches.isEmpty else { return }
        position.index = (position.index + increment + matches.count) % matches.count
        reveal &+= 1
    }
    private func line(_ text: String, id: String) -> AttributedString {
        var styled = AttributedString(text)
        if let hit, hit.id == id, let range = Range(hit.range, in: text),
           let start = AttributedString.Index(range.lowerBound, within: styled),
           let end = AttributedString.Index(range.upperBound, within: styled) {
            styled[start..<end].backgroundColor = Color.accentColor.opacity(0.32)
        }
        return styled
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("歌词").font(.system(size: 23, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if !position.query.isEmpty {
                    Text("\(hit == nil ? 0 : position.index + 1) / \(matches.count)")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    Button { step(-1) } label: { Image(systemName: "chevron.up").frame(width: 30, height: 30)
                            .background(.primary.opacity(0.045), in: Circle()).contentShape(Rectangle()) }
                        .accessibilityLabel("上一处").disabled(matches.isEmpty)
                    Button { step(1) } label: { Image(systemName: "chevron.down").frame(width: 30, height: 30)
                            .background(.primary.opacity(0.045), in: Circle()).contentShape(Rectangle()) }
                        .accessibilityLabel("下一处").disabled(matches.isEmpty)
                }
                HStack(spacing: 7) {
                    LibrarySearchGlyph()
                    TextField("搜索歌词", text: Binding(get: { position.query }, set: { position.update(query: $0) }))
                        .textFieldStyle(.plain).onSubmit { step(1) }.accessibilityIdentifier("lyrics-search")
                    if !position.query.isEmpty {
                        Button { position.update(query: "") } label: { Image(systemName: "xmark.circle.fill") }
                            .foregroundStyle(.secondary).accessibilityLabel("清除歌词搜索")
                    }
                }.padding(.horizontal, 12).frame(width: compact ? 164 : 205, height: 32).modifier(LibrarySearchChrome())
            }.buttonStyle(.plain).frame(height: compact ? 56 : 88)
            if model.snapshot.selection == nil {
                HostLyricsIdleCard(lyrics: lyrics, model: model, onContentUse: {})
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: compact ? 20 : 32) {
                    song
                    if model.leadCues.isEmpty {
                        VStack(spacing: 10) {
                            if model.isResolving { ProgressView("正在查找歌词…") }
                            else if model.frame.phase == .instrumental { Text("纯音乐") }
                            else {
                                Text(model.lyricFailure ?? "还没有歌词").foregroundStyle(.secondary)
                                Button("重新查找") { model.retryLyrics() }.disabled(!model.ownsSession)
                            }
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else { lines }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }.padding(.horizontal, compact ? 22 : 34).padding(.bottom, 20)
            .onAppear { lyrics.showReader(enabled) }
            .onDisappear { lyrics.showReader(false) }
            .onChange(of: enabled) { _, value in lyrics.showReader(value) }
            .onChange(of: model.document?.id, initial: true) { _, document in
                position.switchSong(document.map { String(describing: $0) })
                search()
            }
            .onChange(of: model.settings.chineseScript) { _, _ in search() }
            .onChange(of: position.query) { _, _ in search() }
    }

    private var song: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let image = model.artwork {
                Image(nsImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 14))
            } else {
                RoundedRectangle(cornerRadius: 14).fill(.primary.opacity(0.04))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { WorkbenchGlyph(.music, size: 44).foregroundStyle(.secondary) }
            }
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.title).font(.headline).lineLimit(2)
                    Text(model.artist).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                SongTransport(model: model)
            }
            if let current = currentID, !position.following || !position.query.isEmpty {
                Button("回到当前句") {
                    position.update(query: "")
                    position.top = current
                    position.following = true
                    reveal &+= 1
                }.accessibilityIdentifier("lyrics-current-line")
            }
        }.frame(width: compact ? 150 : 212).padding(13)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.68), in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.primary.opacity(0.055), lineWidth: 0.7))
    }

    private var lines: some View {
        let playing = currentID
        let document = model.document?.id
        let selection = model.snapshot.selection
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: compact ? 18 : 24) {
                    ForEach(model.leadCues, id: \.id) { cue in
                        let active = cue.id == playing
                        Text(line(cue.text, id: cue.id))
                            .font(.system(size: (compact ? 17 : 20) + (model.settings.largeText ? 3 : 0), weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.66))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                guard model.canSeek, model.snapshot.selection == selection,
                                      model.document?.id == document, cue.sourceStartMS != nil else { return }
                                model.seek(to: cue)
                            }
                            .accessibilityActions {
                                if model.canSeek, cue.sourceStartMS != nil {
                                    Button("跳到这一句") {
                                        guard model.snapshot.selection == selection, model.document?.id == document else { return }
                                        model.seek(to: cue)
                                    }
                                }
                            }.id(cue.id)
                    }
                }.scrollTargetLayout().padding(.vertical, 16)
            }.scrollPosition(id: $position.top, anchor: .top)
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { position.following = false }
                }
                .onChange(of: playing, initial: true) { _, next in
                    guard enabled, position.following, position.query.isEmpty, let next else { return }
                    proxy.scrollTo(next, anchor: .center)
                }
                .onChange(of: reveal, initial: true) { _, _ in
                    if let id = hit?.id ?? (position.following ? playing : nil) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
        }
    }
}

struct HostLyricsManagementView: View {
    let lyrics: HostLyrics
    let page: String
    var openPermissions: (() -> Void)? = nil
    var body: some View {
        let destination = LyricAuxiliaryPage(rawValue: page) ?? .settings
        if destination == .settings || destination == .welcome {
            HostLyricsSettings(lyrics: lyrics, model: lyrics.module.model, openPermissions: openPermissions)
        } else {
            // Match the current Host interface, without changing the standalone
            // module's language defaults or the process-wide macOS preferences.
            lyrics.module.managementView(for: destination, language: .chinese).id(destination)
        }
    }
}

#endif
