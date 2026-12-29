import AppKit
import NearpaneCore
import Observation
import RiftletCore
import SwiftUI

/// Undo records reference original IDs. Removing an original from the archive
/// must also invalidate a pending undo, without changing other attachments.
struct ScreenshotSelectionHistory {
    private enum Edit { case added(UUID), removed(UUID, Int) }
    private var edits: [Edit] = []
    private(set) var ids: [UUID] = []
    var canUndo: Bool { !edits.isEmpty }

    @discardableResult mutating func insert(_ id: UUID) -> Bool {
        guard !ids.contains(id) else { return false }
        edits.append(.added(id))
        ids.append(id)
        return true
    }

    mutating func remove(_ id: UUID) {
        guard let index = ids.firstIndex(of: id) else { return }
        edits.append(.removed(id, index))
        ids.remove(at: index)
    }

    mutating func undo() {
        switch edits.popLast() {
        case .added(let id): ids.removeAll { $0 == id }
        case .removed(let id, let index): ids.insert(id, at: min(index, ids.count))
        case nil: break
        }
    }

    mutating func invalidate(_ removed: Set<UUID>) {
        guard !removed.isEmpty else { return }
        // Replay the old sequence backwards to remap deleted predecessors.
        var prior = ids
        for i in edits.indices.reversed() {
            switch edits[i] {
            case .added(let id): prior.removeAll { $0 == id }
            case .removed(let id, let offset):
                edits[i] = .removed(id, prior.prefix(offset).filter { !removed.contains($0) }.count)
                prior.insert(id, at: offset)
            }
        }
        edits.removeAll {
            switch $0 {
            case .added(let id), .removed(let id, _): removed.contains(id)
            }
        }
        ids.removeAll { removed.contains($0) }
    }
}

private final class DraftWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

enum DraftPlacement {
    static func frame(in area: CGRect, beside source: CGRect, edge: SurfaceEdge) -> CGRect {
        let width = min(350, area.width), height = min(248, area.height)
        let sides: [SurfaceEdge] = switch edge {
        case .right: [.left, .right, .bottom, .top]
        case .left: [.right, .left, .bottom, .top]
        case .top: [.bottom, .top, .left, .right]
        case .bottom: [.top, .bottom, .left, .right]
        }
        // A compact rail can be dragged to the opposite end of the screen.
        // Prefer the requested side, then the first side clear of the source.
        var best = CGRect.zero
        var least = CGFloat.infinity
        for side in sides {
            var x = source.maxX - width, y = source.maxY - height
            switch side {
            case .left: x = source.minX - width - 10
            case .right: x = source.maxX + 10
            case .bottom: y = source.minY - height - 10
            case .top: y = source.maxY + 10
            }
            let candidate = CGRect(x: max(area.minX, min(x, area.maxX - width)),
                                   y: max(area.minY, min(y, area.maxY - height)), width: width, height: height)
            let overlap = candidate.intersection(source.insetBy(dx: -10, dy: -10))
            if overlap.isEmpty { return candidate }
            if overlap.width * overlap.height < least {
                best = candidate
                least = overlap.width * overlap.height
            }
        }
        return best
    }
}

/// Explicit local target, never a second dot client. No message or attachment
/// crosses a process boundary until the user copies text or drags an original.
@MainActor @Observable final class LocalScreenshotDraft {
    private(set) var route: UUID?
    private(set) var selection = ScreenshotSelectionHistory()
    private(set) var items: [UUID: ImportedAsset] = [:]
    private var library: URL?
    private(set) var warning: String?
    private(set) var checking = false
    private(set) var needsRetry = false
    @ObservationIgnored private var checkTask: Task<Void, Never>?
    var text = ""
    var feedback: String?
    @ObservationIgnored fileprivate private(set) var window: NSPanel?
    @ObservationIgnored private var reset: Task<Void, Never>?

    var acceptsClick: Bool {
        guard let window else { return false }
        return route != nil && window.isVisible && window.isOnActiveSpace && window.occlusionState.contains(.visible)
    }

    func show<Surface: View>(module: TrayModule, anchor: NSWindow?, edge: SurfaceEdge,
                            appearance: @escaping @MainActor () -> PaneAppearance,
                            surface: @escaping @MainActor (NSScreen) -> Surface) {
        guard let screen = anchor?.screen ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let frame = DraftPlacement.frame(in: area, beside: anchor?.frame ?? area, edge: edge)
        let panel = window ?? DraftWindow(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                          backing: .buffered, defer: false)
        panel.identifier = .init("nearpane-local-screenshot-draft")
        panel.title = "dot 本地草稿"
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.setFrame(frame, display: false)
        let view = NSHostingView(rootView: LocalDraftView(draft: self, module: module, appearance: appearance,
                                                        surface: surface, screen: panel.screen ?? screen))
        view.sizingOptions = []
        panel.contentView = view
        window = panel
        route = UUID()
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        guard let window else { return }
        route = nil
        reset?.cancel()
        feedback = nil
        window.orderOut(nil)
        window.contentView = nil
        window.close()
        self.window = nil
    }

    func disconnect() {
        hide()
        checkTask?.cancel()
        checkTask = nil
        checking = false
    }

    // Keep only references in memory, including references needed for Undo.
    // Never block the tray connection on reading or hashing originals.
    func bind(_ owner: TrayOwner) {
        checkTask?.cancel()
        checking = false
        needsRetry = false
        let root = owner.root.standardizedFileURL
        if let library, library != root {
            hide()
            clear()
        }
        library = root
        guard !items.isEmpty else { return }
        warning = nil
        checking = true
        let snapshot = items
        checkTask = Task { [weak self, weak owner] in
            guard let owner else { return }
            var missing = Set<UUID>()
            for (id, image) in snapshot {
                guard !Task.isCancelled else { return }
                do {
                    guard let record = try await owner.store.asset(id: id),
                          record.image == image, record.status != .missing,
                          try await !owner.store.isRetiredMedia(id),
                          try await ScreenshotArchiveMedia.shared.checkedOriginal(image, root: root) != nil
                    else { missing.insert(id); continue }
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.needsRetry = true
                    self?.checking = false
                    self?.warning = "暂时无法核对附件"
                    return
                }
            }
            guard !Task.isCancelled, let self else { return }
            let lost = missing.intersection(selection.ids)
            invalidate(missing)
            if !lost.isEmpty { warning = "有 "+String(lost.count)+" 张原图不可用，已移除" }
            checking = false
        }
    }

    func clear() {
        checkTask?.cancel()
        checking = false
        warning = nil
        needsRetry = false
        // A press begun before confirmation must not repopulate a cleared draft.
        if route != nil { route = UUID() }
        selection = .init()
        items = [:]
        text = ""
        feedback = nil
    }

    func attach(_ record: AssetRecord, route expected: UUID, module: TrayModule) {
        guard route == expected else { return }
        // A covered panel can never redirect an armed click to another app.
        guard acceptsClick else {
            window?.orderFrontRegardless()
            notify("已唤回草稿，请再点一次截图")
            return
        }
        guard record.status != .missing, module.archiveSession != nil, !module.archiveDeletionIsPending(record.id) else {
            notify("找不到原图，请重新选择")
            return
        }
        guard !needsRetry, !checking else { notify("请先完成原图核对"); return }
        insert(record)
    }

    func insert(_ record: AssetRecord) {
        items[record.id] = record.image
        notify(selection.insert(record.id) ? "已加入本地草稿" : "这张截图已在草稿中")
    }

    func remove(_ id: UUID) {
        selection.remove(id)
        notify("已从草稿移除，原图保留")
    }

    func undo() {
        guard selection.canUndo else { return }
        selection.undo()
        notify("已撤销附件操作")
    }

    func invalidate(_ removed: Set<UUID>) {
        guard !removed.isDisjoint(with: items.keys) else { return }
        selection.invalidate(removed)
        for id in removed { items[id] = nil }
    }

    func notify(_ message: String) {
        reset?.cancel()
        feedback = message
        reset = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(2400)) } catch { return }
            self?.feedback = nil
        }
    }
}

extension TrayModule {
    public func presentLocalDraft<Surface: View>(from window: NSWindow?, edge: SurfaceEdge,
                                                appearance: @escaping @MainActor () -> PaneAppearance,
                                                @ViewBuilder surface: @escaping @MainActor (NSScreen) -> Surface) {
        localDraft.show(module: self, anchor: window, edge: edge, appearance: appearance, surface: surface)
    }
    public func hideLocalDraft() { localDraft.hide() }
}

private typealias DraftState<Value> = State<Value>

// The host owns the native material and the per-display transparency.
private struct LocalDraftView<Surface: View>: View {
    @Bindable var draft: LocalScreenshotDraft
    let module: TrayModule
    let appearance: @MainActor () -> PaneAppearance
    let surface: @MainActor (NSScreen) -> Surface
    @DraftState var screen: NSScreen
    @DraftState private var confirm = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        let saved = appearance()
        let scheme: ColorScheme = switch saved.mode {
        case .system: systemScheme
        case .dark: .dark
        case .light: .light
        }
        let strong = saved.highContrast || contrast == .increased
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                WorkbenchGlyph(.dot, size: 21).accessibilityHidden(true)
                Text("dot").font(.system(size: 16, weight: .semibold))
                Text("本地草稿").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(strong ? Color.primary : .secondary)
                Spacer()
                action("draft-undo", "撤销附件操作", "arrow.uturn.backward", draft.undo).disabled(!draft.selection.canUndo)
                action("draft-clear", "清空本地草稿", "trash") { confirm = true }
                    .disabled(draft.selection.ids.isEmpty && !draft.selection.canUndo && draft.text.isEmpty)
                    .confirmationDialog("清空正文和附件？截图仓库中的原图会保留。", isPresented: $confirm) {
                        Button("清空草稿", role: .destructive) { draft.clear() }
                    }
                action("draft-close", "收起本地草稿", "xmark", draft.hide)
            }.padding(.horizontal, 5)
            VStack(spacing: 7) {
                if draft.needsRetry {
                    Button("重新核对附件") { module.retryLocalDraft() }
                        .frame(maxWidth: .infinity).frame(height: 68)
                } else if draft.checking {
                    Text("正在核对原图…").frame(maxWidth: .infinity).frame(height: 68)
                } else if draft.selection.ids.isEmpty {
                    Label("点按截图板里的图片添加", systemImage: "photo.badge.plus")
                        .foregroundStyle(strong ? Color.primary : .secondary).frame(maxWidth: .infinity).frame(height: 68)
                        .background(.primary.opacity(strong ? 0.08 : 0.035), in: .rect(cornerRadius: 12))
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 7) {
                                ForEach(draft.selection.ids, id: \.self) { id in
                                    if let image = draft.items[id], let session = module.archiveSession {
                                        LocalAttachment(image: image, module: module, session: session) {
                                            draft.remove(id)
                                        }.id(id)
                                    }
                                }
                            }
                        }
                        .frame(height: 68)
                        .onChange(of: draft.selection.ids.last) { _, next in
                            if let next { proxy.scrollTo(next, anchor: .trailing) }
                        }
                    }
                }
                Divider().opacity(strong ? 1 : 0.4)
                TextEditor(text: $draft.text).font(.system(size: 14)).scrollContentBackground(.hidden)
                    .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
                    .accessibilityIdentifier("nearpane-local-draft-editor")
                    .accessibilityLabel("本地草稿正文")
                    .overlay(alignment: .topLeading) {
                        if draft.text.isEmpty {
                            Text("写一条消息").font(.system(size: 14))
                                .foregroundStyle(strong ? Color.primary : .secondary).padding(.leading, 5)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            }
            .scrollIndicators(.never)
            .padding(.horizontal, 5)
            HStack {
                Text(draft.feedback ?? draft.warning ?? (draft.selection.ids.isEmpty ? "" : "\(draft.selection.ids.count) 张，可拖出原图"))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("未发送 · 退出清空").fixedSize()
                action("draft-copy", "复制正文", "doc.on.doc") {
                    let board = NSPasteboard.general
                    board.clearContents()
                    draft.notify(board.setString(draft.text, forType: .string) ? "正文已复制" : "复制失败")
                }.disabled(draft.text.isEmpty)
            }.font(.system(size: 12)).foregroundStyle(strong ? Color.primary : .secondary).padding(.horizontal, 6)
        }
        .padding(12)
        .background { surface(screen) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { event in
            guard let owner = event.object as? NSWindow, owner === draft.window, let next = owner.screen else { return }
            screen = next
        }
        .environment(\.paneAppearance, saved)
        // Keep the hosting window on the system scheme. A preferredColorScheme
        // override can feed its own last value back into "Follow System".
        .environment(\.colorScheme, scheme)
    }

    private func action(_ id: String, _ title: String, _ symbol: String,
                        _ perform: @escaping () -> Void) -> some View {
        DraftAction(id: id, title: title, symbol: symbol, perform: perform,
                    strong: contrast == .increased || appearance().highContrast)
    }
}

// A borderless, nonactivating panel may expose only SwiftUI focus-ring
// proxies. Give each action one real, keyboard and AX operable control.
private struct DraftAction: View {
    let id: String
    let title: String
    let symbol: String
    let perform: () -> Void
    let strong: Bool
    @Environment(\.isEnabled) private var enabled
    @DraftState private var hovering = false

    var body: some View {
        Control(owner: self)
            .frame(width: 29, height: 29)
            .background(Circle().fill(.primary.opacity(enabled && hovering ? 0.07 : 0)))
            .overlay {
                if strong && enabled {
                    Circle().strokeBorder(.primary.opacity(0.65)).allowsHitTesting(false)
                }
            }
            .onHover { hovering = $0 }
    }

    private struct Control: NSViewRepresentable {
        let owner: DraftAction

        func makeNSView(context: Context) -> ActionButton {
            let button = ActionButton(frame: .zero)
            button.setButtonType(.momentaryChange)
            button.isBordered = false
            button.title = ""
            button.target = button
            button.action = #selector(ActionButton.invoke(_:))
            button.setAccessibilityElement(true)
            button.setAccessibilityRole(.button)
            return button
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: ActionButton, context: Context) -> CGSize? {
            CGSize(width: 29, height: 29)
        }

        func updateNSView(_ button: ActionButton, context: Context) {
            button.operation = owner.perform
            button.isEnabled = context.environment.isEnabled
            button.setAccessibilityIdentifier(owner.id)
            button.setAccessibilityLabel(owner.title)
            button.contentTintColor = owner.strong || owner.id != "draft-copy" ? .labelColor : .secondaryLabelColor
            // Selecting .imageOnly first installs AppKit's 1 × 1 placeholder.
            // Always bind the actual symbol before setting the display mode.
            button.image = NSImage(systemSymbolName: owner.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
            button.imagePosition = .imageOnly
        }

        static func dismantleNSView(_ button: ActionButton, coordinator: ()) { button.operation = nil }
    }

    private final class ActionButton: NSButton {
        var operation: (() -> Void)?
        override var needsPanelToBecomeKey: Bool { false }

        @objc func invoke(_ sender: Any?) { _ = dispatchAction() }
        override func accessibilityPerformPress() -> Bool { dispatchAction() }

        private func dispatchAction() -> Bool {
            guard isEnabled, window?.isVisible == true, !isHiddenOrHasHiddenAncestor, let operation else { return false }
            operation()
            return true
        }
    }
}

private struct LocalAttachment: View {
    let image: ImportedAsset
    let module: TrayModule
    let session: UUID
    let remove: () -> Void
    @DraftState private var preview: CGImage?
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let preview { Image(decorative: preview, scale: 2).resizable().scaledToFill() }
                else { Image(systemName: "photo").foregroundStyle(.secondary) }
            }
            .frame(width: 109, height: 68).clipShape(.rect(cornerRadius: 10))
            .onDrag { module.archiveDragProvider(image, session: session) }
            .accessibilityLabel("截图，拖出原图")
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.65))
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("移除这张截图")
        }.task(id: session) { preview = await module.archiveImage(image, pixels: 256, session: session) }
    }
}
