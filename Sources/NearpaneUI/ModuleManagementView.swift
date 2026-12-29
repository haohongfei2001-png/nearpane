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
    var movableButtons: [String] { buttons.filter { $0 != DualSurfacePolicy.dot } }

    init(manifests: [ModuleManifest], preferences: [ModulePreference], missing: Set<String>,
         removalOrigins: [String: ModuleManagementSection] = [:], dotEnabled: Bool? = nil) {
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
        // Dot is a host workspace. Project its one existing preference here
        // without registering a second service or writing a new module ID.
        if let dotEnabled {
            let dot = ModuleManifest(id: DualSurfacePolicy.dot, name: "Dot", symbol: "ellipsis.circle", actions: [:])
            if dotEnabled { active.append(dot) } else { inactive.append(dot) }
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
    static let gap: CGFloat = 18
    static let minimumWidth: CGFloat = 245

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

private extension WorkbenchLayout {
    var entrySide: CGFloat { compact ? 44 : 56 }
    var cardHeading: CGFloat { compact ? 40 : 46 }
    var cardActions: CGFloat { 28 }
    var lastPreview: CGFloat { compact ? 44 : 56 }
    func stripSpacing(dense: Bool) -> CGFloat { dense && !compact ? 10 : navigationInset }

    // Give the two gallery rows the space left by the real controls. A
    // fifth module uses one inline row. Tall windows can reveal more content.
    // Additional actions and notices always flow into the native scroll view.
    func artworkHeight(dense: Bool) -> CGFloat {
        let strip = stripSpacing(dense: dense) + entrySide + 8
        let extra = dense ? ModuleCardLayout.gap + lastPreview + 20 + navigationInset
                          : moduleLead + sectionSpacing
        let rows = viewportHeight - headerHeight - strip - extra - ModuleCardLayout.gap
        let chrome = moduleTopInset + cardHeading + cardActions + cardSpacing - 2
        return max(55, floor(rows / 2 - chrome))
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
                                         removalOrigins: switches.removalOrigins, dotEnabled: host.configuration.showsDotShortcut)
    }

    var enabled: [ModuleManifest] { inventory.enabled }
    var disabled: [ModuleManifest] { inventory.disabled }
    var available: [ModuleManifest] { inventory.available }

    private func historyCandidates(in page: ModuleManagementInventory) -> Set<String> {
        var ids = Set((page.disabled + page.available).map(\.id))
        ids.remove(DualSurfacePolicy.dot)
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
                VStack(alignment: .leading, spacing: page.enabled.count < 4 ? 14 : layout.sectionSpacing) {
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
                                let dense = page.enabled.count > 4
                                VStack(alignment: .leading, spacing: layout.stripSpacing(dense: dense)) {
                                    ModuleCardLayout {
                                        ForEach(page.enabled) { manifest in
                                            row(manifest, enabled: true,
                                                movable: page.movableButtons.count > 1 && page.movableButtons.contains(manifest.id),
                                                hasHistory: false, denseGallery: dense,
                                                spansRow: page.enabled.count % 2 == 1 && manifest.id == page.enabled.last?.id)
                                        }
                                    }
                                    if !page.buttons.isEmpty { entries(page) }
                                    if page.movableButtons.count > 1 {
                                        Button {
                                            Task { await host.restoreDefaultModuleOrder() }
                                        } label: {
                                            Text("恢复默认排列").font(.system(size: 12))
                                                .padding(.horizontal, 4).frame(minHeight: 28).contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain).foregroundStyle(host.configuration.accent.color)
                                        .disabled(host.configurationProtected)
                                        .accessibilityIdentifier("module-reset-order")
                                    }
                                }
                                .padding(.top, page.enabled.count == 4 ? layout.moduleLead : 0)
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

    /// Reflect the live order. Moving a key to the menu must keep a way
    /// to bring it back, even when the last visible key has moved.
    private func entries(_ page: ModuleManagementInventory) -> some View {
        var menuIDs = Set(host.registry.preferences.filter(\.inStatusMenu).map(\.id))
        if host.configuration.dotInStatusMenu { menuIDs.insert(DualSurfacePolicy.dot) }
        let buttons = page.enabled.filter { page.buttons.contains($0.id) }
        let board = buttons.filter { !menuIDs.contains($0.id) }
        let menu = buttons.filter { menuIDs.contains($0.id) }
        let keySize: CGFloat = buttons.count > 6 ? 44 : layout.entrySide
        return HStack(spacing: layout.compact ? 9 : 16) {
            ForEach(board + menu) { item in
                let inMenu = menuIDs.contains(item.id)
                if !board.isEmpty && item.id == menu.first?.id {
                    Divider().frame(height: 22)
                }
                ModuleEntryPicker(id: item.id, title: ModulePresentation.title(item), symbol: item.symbol, inMenu: inMenu) { value in
                    Task {
                        if item.id == DualSurfacePolicy.dot {
                            await switches.setDotPlacement(value, host: host)
                        } else {
                            await host.handle(.setInStatusMenu(item.id, value))
                        }
                    }
                }
                .frame(width: keySize, height: keySize)
                .disabled(host.configurationProtected || switches.changing.contains(item.id))
                .overlay(alignment: .bottomTrailing) {
                    if inMenu {
                        Image(systemName: "menubar.rectangle").font(.system(size: 11, weight: .medium))
                            .padding(3).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            }
        }
        .padding(.horizontal, layout.compact ? 14 : 20)
        .padding(.vertical, 4)
        .background { ModuleSurface(shape: Capsule()) }
        .frame(maxWidth: .infinity)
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

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 7) {
            Text(title).font(.system(size: 13, weight: .medium)).accessibilityAddTraits(.isHeader)
            Text("\(count)").font(.system(size: 12, weight: .medium)).monospacedDigit()
                .foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
            Spacer()
        }
    }

    private func row(_ manifest: ModuleManifest, enabled: Bool, movable: Bool, hasHistory: Bool, denseGallery: Bool = false, spansRow: Bool = false) -> some View {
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
                openHistory: hasHistory ? { history = manifest } : nil, prepareVoice: preparation,
                spansRow: spansRow, denseGallery: denseGallery)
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
    private let denseGallery: Bool
    private let spansRow: Bool
    private let permitsMove: Bool
    private var movable: Bool { permitsMove && orderedEnabledIDs.count > 1 }
    let open: (String) -> Void
    let canOpen: (String) -> Bool
    let openHistory: (() -> Void)?
    var prepareVoice: (() -> Void)? = nil
    @ViewState private var targeted = false
    @ViewState private var confirmsUninstall = false

    init(host: HostSession, modules: EmbeddedModules?, switches: ModuleSwitchCoordinator,
         manifest: ModuleManifest, enabled: Bool, movable: Bool, open: @escaping (String) -> Void,
         canOpen: @escaping (String) -> Bool, openHistory: (() -> Void)?, prepareVoice: (() -> Void)? = nil,
         spansRow: Bool = false, denseGallery: Bool = false) {
        self.host = host
        self.modules = modules
        self.switches = switches
        self.manifest = manifest
        self.enabled = enabled
        self.spansRow = spansRow
        self.denseGallery = denseGallery
        self.permitsMove = movable
        self.open = open
        self.canOpen = canOpen
        self.openHistory = openHistory
        self.prepareVoice = prepareVoice
    }

    private var hasDestination: Bool {
        manifest.id != DualSurfacePolicy.dot &&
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

    private var canRemove: Bool {
        packaged && modules?.installation?.state(manifest.id).isInstalled == true
            && switches.removalOrigins[manifest.id] == nil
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

    // Separate the optical width from the target's height. The title and
    // its descriptor stay one button, including the air above and below.
    private let markWidth: CGFloat = 33
    private let markGap: CGFloat = 12
    private var headingHeight: CGFloat {
        if !enabled || prepareVoice != nil { return 36 }
        return spansRow ? 40 : layout.cardHeading
    }

    var body: some View {
        let expanded = separateActions
        let paired = enabled && !spansRow
        let inset = layout.cardInset + (enabled ? (layout.compact ? 2 : 4) : 0)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if spansRow, let buttonNumber, movable { handle(number: buttonNumber) }
                detail
                if spansRow && enabled {
                    ModuleCardArtwork(id: manifest.id, inline: true)
                        .frame(width: layout.compact ? 154 : 182, height: layout.lastPreview)
                        .padding(.trailing, 8)
                }
                if let openHistory {
                    Button("查看历史资料", action: openHistory)
                        .buttonStyle(.plain).font(.callout)
                        .foregroundStyle(host.configuration.accent.color)
                        .accessibilityIdentifier("module-history-" + manifest.id)
                }
                if !expanded {
                    if !paired { moreActions }
                    controls
                }
            }
            if enabled, let prepareVoice {
                setupButton(prepareVoice).padding(.vertical, 6)
            } else if paired {
                ModuleCardArtwork(id: manifest.id)
                    .padding(.horizontal, 6)
                    .frame(height: layout.artworkHeight(dense: denseGallery))
            }
            if expanded {
                controls.frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 4)
            }
            if enabled && (paired || host.registry.states[manifest.id] == .degraded
                || (manifest.id == BuiltinCatalog.spaceManagement && modules?.boundary?.needsPermission == true)) {
                HStack(spacing: 8) {
                    if paired, let buttonNumber, movable { handle(number: buttonNumber) }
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
                    if paired { moreActions }
                }
                .padding(.horizontal, -3)
                .frame(minHeight: layout.cardActions)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: enabled ? .infinity : nil, alignment: .leading)
        .padding(.horizontal, inset)
        .padding(.top, paired ? layout.moduleTopInset : 10)
        .padding(.bottom, paired ? layout.cardSpacing - 2 : 10)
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

    private func setupButton(_ prepare: @escaping () -> Void) -> some View {
        Button("准备本机识别…", action: prepare)
            .buttonStyle(.plain).font(.caption)
            .foregroundStyle(host.configuration.accent.color)
            .accessibilityIdentifier("voice-prepare-local")
            .fixedSize()
            .padding(.leading, markWidth + markGap)
    }

    private func handle(number: Int) -> some View {
        VStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 3) {
                    Circle().frame(width: 2.5, height: 2.5)
                    Circle().frame(width: 2.5, height: 2.5)
                }
            }
        }
        .foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
        .frame(width: 30, height: 28)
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
                id: manifest.id, moduleTitle: ModulePresentation.title(manifest))
        } else {
            Toggle("启用" + ModulePresentation.title(manifest), isOn: Binding(get: {
                manifest.id == DualSurfacePolicy.dot ? host.configuration.showsDotShortcut :
                    host.registry.preferences.first(where: { $0.id == manifest.id })?.enabled == true
            }, set: { value in Task { await switches.setEnabled(manifest.id, value, host: host, modules: modules) } }))
            .labelsHidden().toggleStyle(.switch).controlSize(.mini)
            .disabled(switches.changing.contains(manifest.id) || !switches.canSetEnabled(!enabled, host: host))
            .accessibilityIdentifier("module-enabled-" + manifest.id)
        }
    }

    // Installed plug-ins and built-ins share a menu, but only the former
    // can be removed. Keep all destructive actions away from the switch.
    @ViewBuilder private var moreActions: some View {
        if movable || canRemove {
            let title = ModulePresentation.title(manifest)
            Menu {
                if movable { orderActions }
                if canRemove {
                    if movable { Divider() }
                    Button("卸载模块", role: .destructive) { confirmsUninstall = true }
                        .accessibilityIdentifier("module-uninstall-" + manifest.id)
                }
            } label: {
                ModuleActionGlyph()
            }
            .modifier(ModuleActionMenu())
            .help(canRemove ? title + "操作" : "调整" + title + "顺序")
            .accessibilityLabel(canRemove ? title + "操作" : "调整" + title + "顺序")
            .accessibilityIdentifier("module-actions-" + manifest.id)
            .disabled(host.configurationProtected || switches.changing.contains(manifest.id))
            .confirmationDialog("卸载「\(title)」？", isPresented: $confirmsUninstall, titleVisibility: .visible) {
                Button("卸载模块", role: .destructive) {
                    if canRemove { switches.remove(manifest.id, host: host, modules: modules) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只移除模块程序，不删除本机已保存的用户资料。")
            }
        }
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
        HStack(spacing: markGap) {
            ModuleWindowGlyph(kind: .module(manifest.id), size: enabled ? 24 : 20, fallback: manifest.symbol)
            .foregroundStyle(Color(nsColor: enabled ? SidebarTextColor.primary : SidebarTextColor.secondary))
            .frame(width: markWidth, height: headingHeight)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(ModulePresentation.title(manifest)).font(.system(size: enabled ? 16 : 14, weight: .semibold))
                        .foregroundStyle(Color(nsColor: SidebarTextColor.primary)).lineLimit(1).fixedSize()
                    if enabled, let state = ModulePresentation.status(host.registry.states[manifest.id] ?? .available) {
                        Text(state).font(.system(size: 11, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if awaitingRecovery {
                    Text(inMenu ? "待恢复" : buttonNumber.map { "按钮 \($0) · 待恢复" } ?? "待恢复")
                } else if prepareVoice == nil {
                    purpose
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
            Spacer(minLength: 2)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    @ViewBuilder private var purpose: some View {
        switch manifest.id {
        case BuiltinCatalog.spaceManagement:
            Text(enabled ? "窗口避让与分屏" : "窗口避开侧栏，双窗自动分屏并记住比例")
                    .fixedSize(horizontal: false, vertical: true)
        case DualSurfacePolicy.dot: Text("在侧栏打开 ChatGPT")
        case BuiltinCatalog.tasks: Text("添加和处理待办")
        case BuiltinCatalog.memo: Text("连续记录")
        case BuiltinCatalog.screenshots: Text("截图与历史")
        case BuiltinCatalog.voice: Text("语音转文字")
        case BuiltinCatalog.lyrics: Text("随播放自动显示")
        case BuiltinCatalog.clock: Text("本地时间与额外时区")
        default: Text(manifest.summary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A SwiftUI borderless menu delegates to a smaller popup labelled only
/// "chevron.down". Keep the real AppKit target, name and choice together.
private struct ModuleEntryPicker: NSViewRepresentable {
    let id: String
    let title: String
    let symbol: String
    let inMenu: Bool
    let choose: (Bool) -> Void
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(choose) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.isBordered = false
        popup.controlSize = .small
        popup.font = .systemFont(ofSize: 12)
        popup.addItems(withTitles: ["按钮板", "状态栏菜单"])
        popup.alignment = .center
        popup.imagePosition = .imageOnly
        popup.imageScaling = .scaleNone
        (popup.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        let icon = WorkbenchGlyph.Kind.module(id).flatMap { WorkbenchGlyph.template($0, size: 24, selected: false) }
            ?? NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        for item in popup.itemArray { item.image = icon }
        popup.contentTintColor = .labelColor
        popup.target = context.coordinator
        popup.action = #selector(Coordinator.select(_:))
        return popup
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 44, height: 44))
    }

    func updateNSView(_ popup: NSPopUpButton, context: Context) {
        popup.toolTip = title + "入口位置 · " + (inMenu ? "状态栏菜单" : "按钮板")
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
    @Environment(\.paneAppearance) private var appearance
    @ViewState private var hovering = false

    func body(content: Content) -> some View {
        content.menuStyle(.borderlessButton).menuIndicator(.hidden)
            .fixedSize().frame(width: 24, height: 24)
            .tint(contrast == .increased || appearance.highContrast || hovering ? Color.primary : Color.secondary)
            .background(Color.primary.opacity(hovering ? 0.08 : 0), in: Circle())
            .onHover { hovering = $0 }
    }
}

/// The button strip and the cards sit on the same plane. Only a real
/// drag destination acquires an accent outline. Previews never tint the card.
private struct ModuleSurface<S: InsettableShape>: View {
    let shape: S
    var hovered = false
    var target: Color? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.paneAppearance) private var appearance

    var body: some View {
        let dark = scheme == .dark
        let strong = contrast == .increased || appearance.highContrast
        let solid = opaque || appearance.opaque || strong
        let paper = dark ? Color(white: 0.195) : .white
        let edge = Color.primary.opacity(strong ? 0.68 : (hovered ? 0.21 : (dark ? 0.10 : 0.135)))
        shape.fill(paper.opacity(solid ? 1 : 0.84))
            .overlay(shape.strokeBorder(target ?? edge, lineWidth: target != nil ? 2 : (strong ? 1 : 1 / max(1, scale))))
            .shadow(color: .black.opacity(solid ? 0 : (dark ? 0.08 : 0.035)), radius: 3, y: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct ModuleCardFinish: ViewModifier {
    let enabled: Bool
    let targeted: Bool
    let accent: Color
    @ViewState private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: enabled ? WorkbenchVisualPolicy.panelRadius : 16, style: .continuous)
        content
            .background {
                ModuleSurface(shape: shape, hovered: hovered, target: targeted ? accent : nil)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            }
            .onHover { hovered = $0 }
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
                Toggle("启用" + moduleTitle, isOn: Binding(get: {
                    host.registry.preferences.first(where: { $0.id == id })?.enabled == true
                }, set: { value in Task { await switches.setEnabled(id, value, host: host, modules: modules) } }))
                .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                .disabled(!switches.canSetEnabled(!retained, host: host))
                .accessibilityIdentifier("module-enabled-" + id)
            }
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
