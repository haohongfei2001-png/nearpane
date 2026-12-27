import NearpaneCore
import SwiftUI
import AppKit
#if canImport(NearpaneTray)
import NearpaneTray
#endif

private typealias ViewState<Value> = State<Value>

enum ModuleOrderMove {
    case up, down
    struct Destination: Equatable { let before: String? }

    func destination(for id: String, in ids: [String]) -> Destination? {
        guard let index = ids.firstIndex(of: id) else { return nil }
        switch self {
        case .up:
            guard index > 0 else { return nil }
            return .init(before: ids[index - 1])
        case .down:
            guard index + 1 < ids.count else { return nil }
            return .init(before: index + 2 < ids.count ? ids[index + 2] : nil)
        }
    }
}

enum ModuleManagementSection: Hashable {
    case enabled, available, disabled

    static func order(publicRelease: Bool) -> [Self] {
        publicRelease ? [.enabled, .available, .disabled] : [.enabled, .disabled, .available]
    }
}

/// A drop means "put this button at the target's position". In particular,
/// dragging the first button onto the second must swap them, even at the end.
extension ModuleOrderMove {
    static func destination(for source: String, onto target: String, in ids: [String]) -> Destination? {
        guard let start = ids.firstIndex(of: source),
              let end = ids.firstIndex(of: target), start != end else { return nil }
        return Destination(before: start < end ? (end + 1 < ids.count ? ids[end + 1] : nil) : target)
    }
}

/// One projection for the whole page. A retained "enabled" preference cannot
/// put a missing package in two groups, expose a switch or occupy a drag slot.
struct ModuleManagementInventory {
    let enabled: [ModuleManifest]
    let disabled: [ModuleManifest]
    let available: [ModuleManifest]
    let buttons: [String]

    init(manifests: [ModuleManifest], preferences: [ModulePreference], missing: Set<String>,
         removalOrigins: [String: ModuleManagementSection] = [:]) {
        let catalog = Dictionary(uniqueKeysWithValues: manifests.map { ($0.id, $0) })
        var active: [ModuleManifest] = [], automatic: [ModuleManifest] = []
        var inactive: [ModuleManifest] = [], installable: [ModuleManifest] = []
        for preference in preferences {
            guard let item = catalog[preference.id] else { continue }
            if missing.contains(item.id) && PublicReleasePreset.moduleIDs.contains(item.id) {
                installable.append(item)
            } else if !preference.enabled && removalOrigins[item.id] != .enabled {
                inactive.append(item)
            } else if DualSurfacePolicy.hasButton(item.id) {
                active.append(item)
            } else {
                automatic.append(item)
            }
        }
        // Automatic modules never become insertion points between buttons.
        enabled = active + automatic
        disabled = inactive
        available = installable
        buttons = active.filter { removalOrigins[$0.id] == nil }.map(\.id)
    }
}

/// Lay out the same identified cards at every width. The last unpaired
/// card spans the row. No phantom column, scroll offset observer or remount.
struct ModuleCardLayout: Layout {
    static let gap: CGFloat = 12
    static let minimumWidth: CGFloat = 248

    static func frames(count: Int, width: CGFloat, height: (Int, CGFloat) -> CGFloat) -> [CGRect] {
        var frames = [CGRect]()
        let paired = width >= minimumWidth * 2 + gap
        var y: CGFloat = 0
        while frames.count < count {
            let first = frames.count
            let pair = paired && first + 1 < count
            let column = pair ? floor((width - gap) / 2) : width
            let second = width - column - gap
            let h = max(height(first, column), pair ? height(first + 1, second) : 0)
            frames.append(CGRect(x: 0, y: y, width: column, height: h))
            if pair { frames.append(CGRect(x: column + gap, y: y, width: second, height: h)) }
            y += h + gap
        }
        return frames
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGRect]) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? Self.minimumWidth
        cache = Self.frames(count: subviews.count, width: width) {
            subviews[$0].sizeThatFits(.init(width: $1, height: nil)).height
        }
        return CGSize(width: width, height: cache.last?.maxY ?? 0)
    }

    func makeCache(subviews: Subviews) -> [CGRect] { [] }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGRect]) {
        if cache.count != subviews.count || cache.last?.maxX != bounds.width {
            _ = sizeThatFits(proposal: ProposedViewSize(bounds.size), subviews: subviews, cache: &cache)
        }
        for (view, frame) in zip(subviews, cache) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }
}

/// Management lives here, leaving the desktop surface entirely about its content.
struct ModuleManagementView: View {
    let host: HostSession
    let modules: EmbeddedModules?
    let switches: ModuleSwitchCoordinator
    let open: (String) -> Void
    let canOpen: (String) -> Bool
    var initialModuleID: String? = nil
    var prepareVoice: (() -> Void)? = nil
    @ViewState private var historyIDs = Set<String>()
    @ViewState private var history: ModuleManifest?

    private var inventory: ModuleManagementInventory {
        let missing = Set(PublicReleasePreset.moduleIDs.filter { modules?.installation?.isInstalled($0) == false })
        return ModuleManagementInventory(manifests: host.registry.manifests,
                                         preferences: host.registry.preferences, missing: missing,
                                         removalOrigins: switches.removalOrigins)
    }

    var enabled: [ModuleManifest] { inventory.enabled }
    var disabled: [ModuleManifest] { inventory.disabled }
    var available: [ModuleManifest] { inventory.available }

    private func historyCandidates(in page: ModuleManagementInventory) -> Set<String> {
        var ids = Set((page.disabled + page.available).map(\.id))
        #if canImport(NearpaneTray)
        if ids.contains(BuiltinCatalog.screenshots), modules?.tray.active == true {
            ids.remove(BuiltinCatalog.screenshots)
        }
        #endif
        return ids
    }

    @Environment(\.workbenchLayout) private var layout
    var body: some View {
        let page = inventory
        let historyCandidates = historyCandidates(in: page)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: layout.sectionSpacing) {
                    if let issue = modules?.installation?.catalogIssue {
                        Label(issue, systemImage: "exclamationmark.circle").font(.callout)
                    }
                    ForEach(ModuleManagementSection.order(publicRelease: host.isPublicRelease), id: \.self) { section in
                        switch section {
                        case .enabled:
                            if page.enabled.isEmpty {
                                Label(host.configurationProtected ? "暂无启用的模块" : "从下方启用模块，即可在侧栏使用。", systemImage: "rectangle.righthalf.inset.filled")
                                    .font(.callout).foregroundStyle(.secondary).padding(.vertical, 6)
                            } else {
                                VStack(alignment: .leading, spacing: 10) {
                                    sectionHeader("已启用", count: page.enabled.count, resetOrder: page.buttons.count > 1)
                                    ModuleCardLayout {
                                        ForEach(page.enabled) { manifest in
                                            row(manifest, enabled: true,
                                                movable: page.buttons.count > 1 && page.buttons.contains(manifest.id),
                                                hasHistory: false)
                                        }
                                    }
                                }
                            }
                        case .available:
                            inactive("可安装", page.available, candidates: historyCandidates)
                        case .disabled:
                            inactive("未启用", page.disabled, candidates: historyCandidates)
                        }
                    }
                }
                .padding(.horizontal, layout.gutter).padding(.bottom, 24)
            }
            .scrollIndicators(.never)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("module-management")
            .onChange(of: initialModuleID, initial: true) { _, id in
                guard let id else { return }
                proxy.scrollTo(id, anchor: .center)
            }
        }
        .task(id: historyCandidates) {
            guard let modules else { return }
            let available = await RetainedModuleHistory.available(in: modules, disabled: historyCandidates)
            if !Task.isCancelled { historyIDs = available }
        }
        .sheet(item: $history) { manifest in
            if let modules { RetainedModuleHistory(manifest: manifest, modules: modules) }
        }
    }

    @ViewBuilder private func inactive(_ title: String, _ items: [ModuleManifest], candidates: Set<String>) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader(title, count: items.count)
                ForEach(items) { item in
                    row(item, enabled: false, movable: false,
                        hasHistory: historyIDs.contains(item.id) && candidates.contains(item.id))
                }
            }
        }
    }

    private func sectionHeader(_ title: String, count: Int, resetOrder: Bool = false) -> some View {
        HStack(spacing: 7) {
            Text(title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text("\(count)").font(.system(size: 12, weight: .medium)).monospacedDigit()
                .foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
            Spacer()
            if resetOrder {
                Button("恢复默认排列") { Task { await host.restoreDefaultModuleOrder() } }
                    .font(.system(size: 12)).buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .disabled(host.configurationProtected)
                    .accessibilityIdentifier("module-reset-order")
            }
        }
    }

    private func row(_ manifest: ModuleManifest, enabled: Bool, movable: Bool, hasHistory: Bool) -> some View {
        let preparation: (() -> Void)?
        #if canImport(NearpaneVoice)
        preparation = enabled && manifest.id == BuiltinCatalog.voice && modules?.voice.needsLocalSetup == true
            ? prepareVoice : nil
        #else
        preparation = nil
        #endif
        return VStack(alignment: .leading, spacing: 0) {
            ModuleManagementRow(host: host, modules: modules, switches: switches, manifest: manifest,
                enabled: enabled, movable: movable && !host.configurationProtected, open: open, canOpen: canOpen,
                openHistory: hasHistory ? { history = manifest } : nil, prepareVoice: preparation)
                .disabled(switches.removalOrigins[manifest.id] != nil)
            if switches.removalOrigins[manifest.id] == nil {
                ModuleSwitchNotice(switches: switches, id: manifest.id, host: host, modules: modules)
            }
        }
        .id(manifest.id)
    }
}

struct ModuleManagementRow: View {
    @Environment(\.panelGlass) private var glass
    let host: HostSession
    let modules: EmbeddedModules?
    let switches: ModuleSwitchCoordinator
    let manifest: ModuleManifest
    let enabled: Bool
    private let permitsMove: Bool
    private var movable: Bool { permitsMove && orderedEnabledIDs.count > 1 }
    let open: (String) -> Void
    let canOpen: (String) -> Bool
    let openHistory: (() -> Void)?
    var prepareVoice: (() -> Void)? = nil
    @ViewState private var targeted = false

    init(host: HostSession, modules: EmbeddedModules?, switches: ModuleSwitchCoordinator,
         manifest: ModuleManifest, enabled: Bool, movable: Bool, open: @escaping (String) -> Void,
         canOpen: @escaping (String) -> Bool, openHistory: (() -> Void)?, prepareVoice: (() -> Void)? = nil) {
        self.host = host
        self.modules = modules
        self.switches = switches
        self.manifest = manifest
        self.enabled = enabled
        self.permitsMove = movable
        self.open = open
        self.canOpen = canOpen
        self.openHistory = openHistory
        self.prepareVoice = prepareVoice
    }

    private var hasDestination: Bool {
        (!PublicReleasePreset.hostModuleIDs.contains(manifest.id) || enabled) && canOpen(manifest.id)
    }
    private var inMenu: Bool {
        host.registry.preferences.first { $0.id == manifest.id }?.inStatusMenu == true
    }
    // Number and move entries among their actual peers. A missing board
    // package keeps its existing recovery key but cannot be dragged.
    private var sidebarButtonIDs: [String] {
        if !inMenu { return DualSurfacePolicy.buttons(host.registry.preferences).map(\.id) }
        return DualSurfacePolicy.enabled(host.registry.preferences).filter {
            $0.inStatusMenu && DualSurfacePolicy.hasButton($0.id) &&
            (!PublicReleasePreset.moduleIDs.contains($0.id) || modules?.installation?.isInstalled($0.id) != false)
        }.map(\.id)
    }
    var buttonNumber: Int? { sidebarButtonIDs.firstIndex(of: manifest.id).map { $0 + 1 } }
    private var orderedEnabledIDs: [String] {
        sidebarButtonIDs.filter {
            switches.removalOrigins[$0] == nil && (!PublicReleasePreset.moduleIDs.contains($0) ||
                (modules?.installation?.isInstalled($0) ?? true))
        }
    }

    private func canMove(_ direction: ModuleOrderMove) -> Bool {
        movable && direction.destination(for: manifest.id, in: orderedEnabledIDs) != nil
    }

    private func move(_ direction: ModuleOrderMove) {
        guard movable else { return }
        Task { @MainActor in
            // Resolve against the live order, including a preceding keyboard move.
            guard let destination = direction.destination(for: manifest.id, in: orderedEnabledIDs),
                  await host.moveModule(manifest.id, before: destination.before) else { return }
            if NSWorkspace.shared.isVoiceOverEnabled, let buttonNumber {
                NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                    userInfo: [.announcement: "\(ModulePresentation.title(manifest))已移至第\(buttonNumber)位，共\(sidebarButtonIDs.count)项",
                               .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            }
        }
    }

    @ViewBuilder private var orderActions: some View {
        Button("上移") { move(.up) }.disabled(!canMove(.up))
        Button("下移") { move(.down) }.disabled(!canMove(.down))
    }

    @Environment(\.workbenchLayout) private var layout
    private var packaged: Bool {
        modules?.installation != nil && PublicReleasePreset.moduleIDs.contains(manifest.id)
    }

    private var awaitingRecovery: Bool {
        !enabled && packaged && host.registry.preferences.contains { $0.id == manifest.id && $0.enabled }
    }

    // Never squeeze a long error, a retained-history link and two actions
    // into the title row. Ordinary single-action cards stay compact.
    private var separateActions: Bool {
        guard !enabled, packaged, switches.removalOrigins[manifest.id] == nil,
              let installation = modules?.installation, !installation.isInstalled(manifest.id) else { return false }
        if case .failed = installation.state(manifest.id) { return true }
        return awaitingRecovery || installation.pendingCleanup.contains(manifest.id) || (layout.compact && openHistory != nil)
    }

    var body: some View {
        let expanded = separateActions
        VStack(alignment: .leading, spacing: layout.cardSpacing) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    detail
                    if let openHistory {
                        Button("查看历史资料", action: openHistory)
                            .buttonStyle(.plain).font(.callout)
                            .foregroundStyle(host.configuration.accent.color)
                            .accessibilityIdentifier("module-history-" + manifest.id)
                    }
                    if !expanded { controls }
                }
                if let prepareVoice {
                    // Keep setup a separate target without lowering the switch.
                    Button("准备本机识别…", action: prepareVoice)
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(host.configuration.accent.color)
                        .accessibilityIdentifier("voice-prepare-local")
                        .padding(.leading, 45)
                }
            }
            if expanded {
                controls.frame(maxWidth: .infinity, alignment: .trailing)
            }
            if enabled && (DualSurfacePolicy.hasButton(manifest.id)
                || host.registry.states[manifest.id] == .degraded
                || (manifest.id == BuiltinCatalog.spaceManagement && modules?.boundary?.needsPermission == true)) {
                HStack(spacing: 8) {
                    if let buttonNumber, movable || sidebarButtonIDs.count > 1 {
                        if movable { handle(number: buttonNumber) }
                        else { numberLabel(buttonNumber) }
                    }
                    if manifest.id == BuiltinCatalog.spaceManagement, let modules,
                       modules.boundary?.needsPermission == true {
                        Button("授权辅助功能…") { modules.permissions.guide(.accessibility) }
                            .buttonStyle(.plain).font(.callout)
                            .foregroundStyle(host.configuration.accent.color)
                            .accessibilityIdentifier("module-space-management-accessibility")
                    }
                    if host.registry.states[manifest.id] == .degraded {
                        Button("重试") { Task { await switches.setEnabled(manifest.id, true, host: host, modules: modules) } }
                            .disabled(!switches.canSetEnabled(true, host: host))
                            .controlSize(.small).accessibilityIdentifier("module-retry-" + manifest.id)
                    }
                    Spacer(minLength: 0)
                    if DualSurfacePolicy.hasButton(manifest.id) { entryLocation }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: enabled ? .infinity : nil, alignment: .leading)
        .padding(.horizontal, layout.cardInset)
        .padding(.vertical, enabled ? (layout.cardSpacing + 3) : 12)
        .modifier(ModuleCardFinish(enabled: enabled, targeted: targeted, accent: host.configuration.accent.color))
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { ids, _ in
            guard movable, ids.count == 1, let id = ids.first,
                  ModuleOrderMove.destination(for: id, onto: manifest.id, in: orderedEnabledIDs) != nil else { return false }
            Task { @MainActor in
                guard let target = ModuleOrderMove.destination(for: id, onto: manifest.id, in: orderedEnabledIDs) else { return }
                await host.moveModule(id, before: target.before)
            }
            return true
        } isTargeted: { targeted = movable && $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("module-card-" + manifest.id)
    }

    private func numberLabel(_ number: Int) -> some View {
        Text(String(number)).monospacedDigit()
            .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
    }

    private func handle(number: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "circle.grid.2x2.fill").font(.system(size: 10))
            Text(String(number)).monospacedDigit()
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
        .frame(minWidth: 36, minHeight: 28, alignment: .leading)
        .contentShape(Rectangle())
        .draggable(manifest.id) {
            Label(ModulePresentation.title(manifest), systemImage: manifest.symbol)
                .padding(14).background { SurfaceGlass(settings: glass) }
        }
        .accessibilityLabel("\(ModulePresentation.title(manifest))，\(inMenu ? "菜单第" : "按钮第") \(number) 项")
        .accessibilityIdentifier("module-order-" + manifest.id)
    }

    @ViewBuilder private var controls: some View {
        if let origin = switches.removalOrigins[manifest.id] {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(origin == .available ? "正在清理" : "正在卸载").font(.caption)
            }.accessibilityIdentifier("module-changing-" + manifest.id)
        } else if let installation = modules?.installation, packaged {
            OfficialModuleControls(host: host, modules: modules, switches: switches, installation: installation,
                id: manifest.id, moduleTitle: ModulePresentation.title(manifest),
                orderActions: movable ? AnyView(orderActions) : nil)
        } else {
            Toggle("启用" + ModulePresentation.title(manifest), isOn: Binding(get: {
                host.registry.preferences.first(where: { $0.id == manifest.id })?.enabled == true
            }, set: { value in Task { await switches.setEnabled(manifest.id, value, host: host, modules: modules) } }))
            .labelsHidden().toggleStyle(.switch).controlSize(.small)
            .disabled(switches.changing.contains(manifest.id) || !switches.canSetEnabled(!enabled, host: host))
            .accessibilityIdentifier("module-enabled-" + manifest.id)
            if movable {
                Menu { orderActions } label: {
                    ModuleActionGlyph()
                }.modifier(ModuleActionMenu())
                    .help("调整" + ModulePresentation.title(manifest) + "顺序")
                    .accessibilityLabel("调整" + ModulePresentation.title(manifest) + "顺序")
            } else {
                Color.clear.frame(width: 24, height: 1).accessibilityHidden(true)
            }
        }
    }

    private var entryLocation: some View {
        ModuleEntryPicker(id: manifest.id, title: ModulePresentation.title(manifest), inMenu: inMenu) { value in
            Task { await host.handle(.setInStatusMenu(manifest.id, value)) }
        }
        .frame(width: 112, height: 28)
        .disabled(host.configurationProtected)
    }

    private var detail: some View {
        Group {
            if hasDestination {
                Button { open(manifest.id) } label: { detailLabel }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("module-open-" + manifest.id)
            } else {
                detailLabel
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("module-info-" + manifest.id)
                    .focusable(movable)
            }
        }
        .help(movable ? (hasDestination ? destinationHelp + "；" : "") + "按 ⌘⌥↑ 或 ⌘⌥↓ 调整顺序"
                     : (hasDestination ? destinationHelp : (manifest.id == BuiltinCatalog.spaceManagement ? manifest.summary : "")))
        .contextMenu {
            if movable {
                Button("上移") { move(.up) }.disabled(!canMove(.up))
                Button("下移") { move(.down) }.disabled(!canMove(.down))
            }
        }
        .accessibilityActions {
            if canMove(.up) {
                Button("上移" + ModulePresentation.title(manifest)) { move(.up) }
            }
            if canMove(.down) {
                Button("下移" + ModulePresentation.title(manifest)) { move(.down) }
            }
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard movable, press.modifiers == [.command, .option] else { return .ignored }
            move(press.key == .upArrow ? .up : .down)
            return .handled
        }
    }

    private var destinationHelp: String {
        switch manifest.id {
        case BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.voice:
            "打开仓库"
        case BuiltinCatalog.lyrics: "查看完整歌词"
        default: "打开模块设置"
        }
    }

    private var detailLabel: some View {
        HStack(spacing: 9) {
            ModuleCardMark(id: manifest.id, symbol: manifest.symbol, enabled: enabled)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(ModulePresentation.title(manifest)).font(.system(size: enabled ? 16 : 14, weight: .semibold))
                        .foregroundStyle(Color(nsColor: SidebarTextColor.primary)).lineLimit(1).fixedSize()
                    if enabled, let state = ModulePresentation.status(host.registry.states[manifest.id] ?? .available) {
                        Text(state).font(.system(size: 11, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if awaitingRecovery {
                    Text(inMenu ? "待恢复" : buttonNumber.map { "按钮 \($0) · 待恢复" } ?? "待恢复")
                } else if manifest.id == BuiltinCatalog.spaceManagement {
                    Text(enabled ? "双窗自动分屏" : "窗口避开侧栏，双窗自动分屏并记住比例")
                        .fixedSize(horizontal: false, vertical: true)
                } else if manifest.id == BuiltinCatalog.tasks {
                    Text("添加和处理待办")
                } else if manifest.id == BuiltinCatalog.memo {
                    Text("跨日连续书写")
                } else if manifest.id == BuiltinCatalog.screenshots {
                    Text("截图与历史")
                } else if manifest.id == BuiltinCatalog.voice {
                    if prepareVoice == nil {
                        Text("语音转文字")
                    }
                } else if manifest.id == BuiltinCatalog.lyrics {
                    Text("随播放自动显示歌词")
                } else if manifest.id == BuiltinCatalog.clock {
                    Text("本地时间与额外时区")
                } else if !enabled {
                    Text(manifest.summary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
            Spacer(minLength: 2)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}

/// A SwiftUI borderless menu delegates to a smaller popup labelled only
/// "chevron.down". Keep the real AppKit target, name and choice together.
private struct ModuleEntryPicker: NSViewRepresentable {
    let id: String
    let title: String
    let inMenu: Bool
    let choose: (Bool) -> Void
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(choose) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.isBordered = false
        popup.controlSize = .small
        popup.font = .systemFont(ofSize: 12, weight: .medium)
        popup.alignment = .right
        popup.addItems(withTitles: ["按钮板", "状态栏菜单"])
        popup.target = context.coordinator
        popup.action = #selector(Coordinator.select(_:))
        return popup
    }

    func updateNSView(_ popup: NSPopUpButton, context: Context) {
        context.coordinator.choose = choose
        popup.isEnabled = isEnabled
        let index = inMenu ? 1 : 0
        if popup.indexOfSelectedItem != index { popup.selectItem(at: index) }
        popup.setAccessibilityIdentifier("module-entry-" + id)
        popup.setAccessibilityLabel(title + "入口位置")
        (popup.cell as? NSPopUpButtonCell)?.setAccessibilityLabel(title + "入口位置")
    }

    @MainActor final class Coordinator: NSObject {
        var choose: (Bool) -> Void
        init(_ choose: @escaping (Bool) -> Void) { self.choose = choose }
        @objc func select(_ popup: NSPopUpButton) {
            guard popup.isEnabled, (0...1).contains(popup.indexOfSelectedItem) else { return }
            choose(popup.indexOfSelectedItem == 1)
        }
    }
}

private struct ModuleActionGlyph: View {
    var body: some View {
        Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
            .frame(width: 24, height: 24).contentShape(Rectangle())
    }
}

private struct ModuleActionMenu: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var hovering = false

    func body(content: Content) -> some View {
        content.menuStyle(.borderlessButton).menuIndicator(.hidden)
            .fixedSize().frame(width: 24, height: 24)
            .tint(contrast == .increased || hovering ? Color.primary : Color.secondary)
            .background(Color.primary.opacity(hovering ? 0.08 : 0), in: Circle())
            .onHover { hovering = $0 }
    }
}

/// Pointer crossings while scrolling only update the card finish.
private struct ModuleCardFinish: ViewModifier {
    let enabled: Bool
    let targeted: Bool
    let accent: Color
    @ViewState private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @Environment(\.paneAppearance) private var appearance

    func body(content: Content) -> some View {
        let strong = contrast == .increased || appearance.highContrast
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: enabled ? WorkbenchVisualPolicy.panelRadius : 16,
                                     style: .continuous)
        let edge = Color.primary.opacity(strong ? 0.68 : (dark ? 0.14 : 0.12))
        let fill = enabled ? Color.white.opacity(dark ? 0.082 : 0.82) : .primary.opacity(0.022)
        content
            .background {
                shape.fill(fill)
                    .shadow(color: .black.opacity(enabled && !strong ? (dark ? 0.10 : 0.044) : 0),
                            radius: 3, y: 1)
                    .overlay(shape.fill(Color.primary.opacity(hovered ? 0.026 : 0)))
                    .overlay(shape.strokeBorder(targeted ? accent : edge,
                                                 lineWidth: targeted ? 2 : (strong ? 1 : 1 / max(1, scale))))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
                    .allowsHitTesting(false)
            }
            .onHover { hovered = $0 }
    }
}

/// One identity per card. The small studies show what the module holds,
/// without observing a notebook, photo, microphone, window or player.
private struct ModuleCardMark: View {
    let id: String
    let symbol: String
    let enabled: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.paneAppearance) private var appearance

    var body: some View {
        let strong = contrast == .increased || appearance.highContrast
        let ink = Color(nsColor: enabled || strong ? SidebarTextColor.primary : SidebarTextColor.secondary)
        Group {
            if enabled && Self.hasIllustration(id) {
                Canvas { context, _ in
                    let line = StrokeStyle(lineWidth: strong ? 2 : 1.65, lineCap: .round, lineJoin: .round)
                    func stroke(_ path: Path, soft: Bool = false) {
                        context.stroke(path, with: .color(ink.opacity(soft && !strong ? 0.48 : 1)), style: line)
                    }
                    func rule(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat, soft: Bool = false) {
                        var path = Path()
                        path.move(to: .init(x: x, y: y))
                        path.addLine(to: .init(x: x2, y: y2))
                        stroke(path, soft: soft)
                    }
                    func paper(_ rect: CGRect, radius: CGFloat = 4) {
                        let p = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
                        context.fill(p, with: .color(ink.opacity(0.045)))
                        stroke(p)
                    }
                    switch id {
                    case BuiltinCatalog.memo:
                        paper(.init(x: 6, y: 3, width: 24, height: 30))
                        rule(11, 11, 25, 11)
                        rule(11, 16, 25, 16, soft: true)
                        rule(11, 21, 21, 21, soft: true)
                    case BuiltinCatalog.tasks:
                        for y: CGFloat in [8, 18, 28] {
                            let ring = Path(ellipseIn: .init(x: 3, y: y-3.5, width: 7, height: 7))
                            if y == 8 {
                                context.fill(ring, with: .color(ink))
                            } else { stroke(ring) }
                            rule(15, y, y == 28 ? 26 : 33, y, soft: y == 8)
                        }
                    case BuiltinCatalog.voice:
                        for (i, height) in [6, 15, 10, 26, 18, 10, 21, 12, 5].enumerated() {
                            let x = CGFloat(i) * 3.75 + 3
                            let bar = CGRect(x: x-1, y: 18-CGFloat(height)/2, width: 2, height: CGFloat(height))
                            context.fill(Path(roundedRect: bar, cornerRadius: 1),
                                         with: .color(ink.opacity(strong || (2...6).contains(i) ? 1 : 0.48)))
                        }
                    case BuiltinCatalog.screenshots where !strong:
                        // A pair of static prints recalls the tray without reading it.
                        func printCard(_ color: Color, angle: Double, x: CGFloat) {
                            var card = context
                            card.translateBy(x: x, y: 18)
                            card.rotate(by: .degrees(angle))
                            let tile = Path(roundedRect: .init(x: -12, y: -10, width: 24, height: 20),
                                            cornerRadius: 3, style: .continuous)
                            card.fill(tile, with: .color(color))
                            card.stroke(tile, with: .color(.white.opacity(0.9)), lineWidth: 1)
                            var hill = Path()
                            hill.move(to: .init(x: -11, y: 4))
                            hill.addCurve(to: .init(x: 11, y: 1), control1: .init(x: -1, y: -12),
                                          control2: .init(x: -2, y: 15))
                            card.stroke(hill, with: .color(.white.opacity(0.9)), lineWidth: 1.2)
                            card.fill(Path(ellipseIn: .init(x: 3, y: -6, width: 3, height: 3)), with: .color(.white))
                        }
                        printCard(Color(red: 0.19, green: 0.39, blue: 0.53), angle: -12, x: 14.5)
                        printCard(Color(red: 0.10, green: 0.54, blue: 0.46), angle: 7, x: 21.5)
                    case BuiltinCatalog.screenshots:
                        var back = Path()
                        back.move(to: .init(x: 3, y: 24))
                        back.addLine(to: .init(x: 3, y: 9))
                        back.addQuadCurve(to: .init(x: 7, y: 5), control: .init(x: 3, y: 5))
                        back.addLine(to: .init(x: 28, y: 5))
                        stroke(back, soft: true)
                        paper(.init(x: 7, y: 9, width: 26, height: 21))
                        context.fill(Path(ellipseIn: .init(x: 23, y: 13, width: 4, height: 4)), with: .color(ink))
                        rule(10, 26, 17, 19)
                        rule(17, 19, 24, 26)
                        rule(22, 24, 26, 20)
                        rule(26, 20, 30, 24)
                    case BuiltinCatalog.spaceManagement:
                        paper(.init(x: 2, y: 6, width: 32, height: 24))
                        rule(18, 6, 18, 30)
                        rule(28, 10, 28, 26, soft: true)
                    default: break
                    }
                }
            } else {
                WorkbenchGlyph(.module(id), size: enabled ? 28 : 22, fallback: symbol)
                    .foregroundStyle(ink)
            }
        }
        .frame(width: 36, height: 36)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func hasIllustration(_ id: String) -> Bool {
        switch id {
        case BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.screenshots,
             BuiltinCatalog.voice, BuiltinCatalog.spaceManagement: true
        default: false
        }
    }
}

/// A restored preference starts the module after installation. A fresh
/// install leaves it off. Never offer a second action while work is in flight.
struct ModuleInstallOffer {
    let canDisable: Bool
    let needsApplication: Bool
    let title: String

    init?(state: OfficialModuleInstallation, enabled: Bool, bundled: Bool, needsApplication: Bool) {
        guard !state.isInstalled, !state.isBusy else { return nil }
        self.canDisable = enabled
        self.needsApplication = needsApplication
        if needsApplication {
            title = "获取完整应用"
        } else if enabled {
            title = bundled ? "重新安装并启用" : "下载并启用"
        } else if case .failed = state {
            title = bundled ? "重新安装" : "重新下载"
        } else {
            title = bundled ? "安装" : "下载并安装"
        }
    }
}

struct OfficialModuleControls: View {
    let host: HostSession
    let modules: EmbeddedModules?
    let switches: ModuleSwitchCoordinator
    let installation: OfficialModuleStore
    let id: String
    let moduleTitle: String
    var orderActions: AnyView? = nil
    @ViewState private var confirmsUninstall = false

    var body: some View {
        let state = installation.state(id)
        let retained = host.registry.preferences.contains { $0.id == id && $0.enabled }
        VStack(alignment: .trailing, spacing: 7) {
            switch state {
            case .notInstalled, .failed:
                if case .failed(let message) = state {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if installation.pendingCleanup.contains(id) {
                    Text("已卸载，部分模块文件尚未清理。").font(.caption).foregroundStyle(.secondary)
                    Button("继续清理") { switches.remove(id, host: host, modules: modules) }
                        .disabled(host.configurationProtected)
                        .accessibilityIdentifier("module-cleanup-retry-" + id)
                }
                if let offer = ModuleInstallOffer(state: state, enabled: retained,
                    bundled: installation.hasBundledArchive(id),
                    needsApplication: installation.requiresApplicationReplacement(id) ||
                        (retained && installation.artifact(id) == nil)) {
                    HStack(spacing: 12) {
                        if offer.canDisable {
                            Button("停用") {
                                Task { await switches.setEnabled(id, false, host: host, modules: modules) }
                            }
                            .buttonStyle(.plain)
                            .help("取消自动启用，保留本机历史资料")
                            .accessibilityLabel("停用" + moduleTitle)
                            .disabled(!switches.canSetEnabled(false, host: host))
                            .accessibilityIdentifier("module-disable-missing-" + id)
                        }
                        if offer.needsApplication {
                            Link(offer.title, destination: PublicReleasePreset.downloadPage)
                                .accessibilityIdentifier("module-recover-app-" + id)
                        } else {
                            Button(offer.title) { switches.download(id, host: host, modules: modules) }
                                .accessibilityLabel(offer.title + moduleTitle)
                                .accessibilityIdentifier((state == .notInstalled ? "module-download-" : "module-download-retry-") + id)
                        }
                    }
                }
            case .downloading:
                ProgressView("正在下载…").controlSize(.small)
            case .verifying:
                ProgressView("正在安装…").controlSize(.small)
            case .installed:
                HStack(spacing: 8) {
                    Toggle("启用" + moduleTitle, isOn: Binding(get: {
                        host.registry.preferences.first(where: { $0.id == id })?.enabled == true
                    }, set: { value in Task { await switches.setEnabled(id, value, host: host, modules: modules) } }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .disabled(!switches.canSetEnabled(!retained, host: host))
                    .accessibilityIdentifier("module-enabled-" + id)
                    Menu {
                        if let orderActions { orderActions; Divider() }
                        Button("卸载模块", role: .destructive) { confirmsUninstall = true }
                            .disabled(host.configurationProtected)
                            .accessibilityIdentifier("module-uninstall-" + id)
                    } label: {
                        ModuleActionGlyph()
                    }
                    .modifier(ModuleActionMenu())
                    .help(moduleTitle + "操作")
                    .accessibilityLabel(moduleTitle + "操作")
                    .disabled(host.configurationProtected)
                    .accessibilityIdentifier("module-actions-" + id)
                }
            }
        }
        .confirmationDialog("卸载「\(moduleTitle)」？", isPresented: $confirmsUninstall, titleVisibility: .visible) {
            Button("卸载模块", role: .destructive) { switches.remove(id, host: host, modules: modules) }
                .disabled(host.configurationProtected)
            Button("取消", role: .cancel) {}
        } message: {
            Text("只移除模块程序，不删除本机已保存的用户资料。")
        }
        .disabled(switches.changing.contains(id))
    }
}

struct MainWindowEmptyState: View {
    let symbol: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 28, weight: .light)).foregroundStyle(.tertiary)
            Text(title).font(.system(size: 14, weight: .medium))
            Text(message).font(.system(size: 12)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 360)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
