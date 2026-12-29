import AppKit
import SwiftUI
import NearpaneCore
#if canImport(NearpaneTray)
import NearpaneTray
import NearpaneVoice
#endif

private typealias BoardState<Value> = SwiftUI.State<Value>

/// Snap to whole targets on both axes without interrupting trackpad motion.
private struct KeyRowSnap: ScrollTargetBehavior {
    let vertical: Bool
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let last = vertical ? context.contentSize.height - context.containerSize.height
            : context.contentSize.width - context.containerSize.width
        guard last > 0 else { return }
        let step = WorkbenchButtonGrid.railPitch
        let offset = vertical ? target.rect.minY : target.rect.minX
        let value = min(last, max(0, (offset / step).rounded() * step))
        if vertical { target.rect.origin.y = value } else { target.rect.origin.x = value }
    }
}

/// Convert entry positions into the same visible slots for drawing and AppKit
/// drag exclusion. An entry in the menu has no physical slot on the rail.
struct SelectorSlots {
    let start: Int
    let count: Int

    init(entries: Int, length: Double, firstVisible: Int) {
        let capacity = max(2, Int((length - 8) / WorkbenchButtonGrid.railPitch))
        count = min(entries, capacity)
        start = min(max(0, firstVisible), max(0, entries - count))
    }

    func camera(_ index: Int?) -> Int {
        min(max(0, count - 1), max(0, (index ?? 0) - start))
    }

    func voice(_ index: Int?) -> Int? {
        guard count >= 4, let index, (start..<(start + count)).contains(index) else { return nil }
        return index - start
    }
}

/// Route a discrete wheel only inside this board. Trackpad phases, inertia
/// and ordinary document scrolling stay with the native scroll view.
struct SelectorWheel: NSViewRepresentable {
    let vertical: Bool

    final class Anchor: NSView {
        var vertical = false
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let drag = (window as? EdgePanel)?.boardDrag ?? (window as? ToolPanel)?.boardDrag
            drag?.wheelTarget = self
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor(frame: .zero) }
    func updateNSView(_ anchor: Anchor, context: Context) { anchor.vertical = vertical }
}

private struct SelectorLayout: Layout {
    let grid: WorkbenchButtonGrid

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: grid.width, height: grid.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (key, frame) in zip(subviews, grid.frames) {
            key.place(at: CGPoint(x: bounds.minX + frame.x, y: bounds.minY + frame.y),
                      anchor: .topLeading, proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}

enum ModuleRecoveryRoute: Equatable {
    case obtainCompleteApplication
    case reinstallBundled
    case retryDownload
    case restart

    static func resolve(isPublicModule: Bool, isInstalled: Bool,
                        requiresApplicationReplacement: Bool, hasBundledArchive: Bool) -> Self {
        guard isPublicModule, !isInstalled else { return .restart }
        if requiresApplicationReplacement { return .obtainCompleteApplication }
        return hasBundledArchive ? .reinstallBundled : .retryDownload
    }
}

#if canImport(NearpaneVoice)
/// When the three capture actions take every slot, pause remains available
/// from the existing capture context menu.
struct CaptureVoiceControl {
    let reservedSlot: Int?
    let stopTitle: String?

    @MainActor init(voice: VoiceModule, slot: Int?, keyCount: Int) {
        let live = voice.isListening
        let canStop = voice.canPauseFromButtonBoard
        reservedSlot = keyCount >= 4 && (live || canStop)
            ? slot.flatMap { (0..<keyCount).contains($0) ? $0 : nil } : nil
        stopTitle = canStop ? (live ? "暂停收音" : "停止自动恢复收音") : nil
    }
}
#endif

struct DomainButtonBoard: View {
    let host: HostSession
    let selection: DualSurfaceSelection
    let preferences: [ModulePreference]
    let edge: SurfaceEdge
    let thickness: Double
    let settings: DisplaySettings
    let modules: EmbeddedModules?
    let captureSessionActive: Bool
    var showsDotShortcut = false
    var display: SurfaceDisplay? = nil
    @BoardState private var recoveryID: String?
    @BoardState private var firstVisible = 0
    var keyAlignment: Alignment = .top
    var transposedLength: Double? = nil

    private var buttons: [ModulePreference] { DualSurfacePolicy.buttons(preferences) }
    private var directIDs: Set<String> { Set(buttons.map(\.id)) }
    private var manifests: [ModuleManifest] {
        buttons.compactMap { preference in
            host.registry.manifests.first { $0.id == preference.id }
        }
    }
    private var showsModes: Bool {
        captureSessionActive && selection.activeModuleID == BuiltinCatalog.screenshots
    }

    var body: some View {
        let regular = manifests.count + (showsDotShortcut ? 1 : 0)
        GeometryReader { bounds in
            let vertical = transposedLength != nil || edge.isHorizontal || thickness == WorkbenchViewport.columnWidth
            let axis: Axis.Set = vertical ? .vertical : .horizontal
            let visible = vertical ? bounds.size.height : bounds.size.width
            let grid = WorkbenchButtonGrid(count: regular, horizontal: vertical, thickness: visible,
                                           railViewportHeight: visible)
            let inset = grid.scrollInset(in: visible)
            let margins: Edge.Set = vertical ? .vertical : .horizontal
            ScrollViewReader { proxy in
                ScrollView(axis) {
                    SelectorLayout(grid: grid) { cells }
                        .padding(margins, -inset)
                        .background {
                            if inset > 0 && !showsModes {
                                SelectorWheel(vertical: vertical).allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                }
                .padding(margins, inset)
                .scrollTargetBehavior(KeyRowSnap(vertical: vertical))
                .scrollBounceBehavior(.basedOnSize, axes: axis)
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: Int.self) { geometry in
                    let offset = vertical ? geometry.contentOffset.y : geometry.contentOffset.x
                    return max(0, Int((offset / WorkbenchButtonGrid.railPitch).rounded()))
                } action: { _, index in firstVisible = index }
                .onChange(of: firstVisible, initial: true) { _, index in
                    display?.firstVisibleKey = index
                    if showsModes { display?.boardChanged?() }
                }
                .onChange(of: bounds.size, initial: true) { _, _ in
                    if inset > 0, !showsModes, let id = selection.activeModuleID, directIDs.contains(id) || id == DualSurfacePolicy.dot {
                        proxy.scrollTo(id)
                    }
                }
                .disabled(showsModes)
                .opacity(showsModes ? 0 : 1)
                .allowsHitTesting(!showsModes)
                .accessibilityHidden(showsModes)
            }
            #if canImport(NearpaneTray)
            if showsModes, let modules {
                let slots = SelectorSlots(entries: regular, length: visible, firstVisible: firstVisible)
                let camera = manifests.firstIndex { $0.id == BuiltinCatalog.screenshots }
                let modes = WorkbenchButtonGrid(count: slots.count, horizontal: vertical, thickness: visible,
                                                captureIndex: slots.camera(camera), railViewportHeight: visible)
                captureBoard(modes, modules: modules, slots: slots)
            }
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { SurfaceGlass(radius: min(WorkbenchVisualPolicy.panelRadius, thickness / 2), settings: settings.glass, role: .controls) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("功能按钮板")
        .background {
            ModuleRecoveryPopover(id: recoveryID, edge: edge, dismiss: { id in
                if recoveryID == id { recoveryID = nil }
            }) {
            if let id = recoveryID {
                VStack(alignment: .leading, spacing: 10) {
                    let installation = modules?.installation
                    let route = ModuleRecoveryRoute.resolve(
                        isPublicModule: PublicReleasePreset.moduleIDs.contains(id),
                        isInstalled: installation?.isInstalled(id) ?? true,
                        requiresApplicationReplacement: installation?.requiresApplicationReplacement(id) ?? false,
                        hasBundledArchive: installation?.hasBundledArchive(id) ?? false)
                    switch route {
                    case .obtainCompleteApplication:
                        Text("随附模块未通过验证，不能重复安装这份文件。请重新获取完整应用。")
                            .font(.callout)
                        Link("获取完整应用", destination: PublicReleasePreset.downloadPage)
                            .accessibilityIdentifier("module-recovery-replace-app-" + id)
                    case .reinstallBundled, .retryDownload:
                        if let modules, modules.moduleSwitches.changing.contains(id) {
                            ProgressView("正在恢复模块…").controlSize(.small)
                        } else {
                            Text(modules?.moduleSwitches.visibleIssue(id, host: host) ?? "模块尚未安装。")
                                .font(.callout)
                            Button(route == .reinstallBundled ? "重新安装" : "重新下载") {
                                modules?.moduleSwitches.download(id, host: host, modules: modules)
                            }
                            .accessibilityIdentifier("module-recovery-reinstall-" + id)
                        }
                    case .restart:
                        Text("模块暂时无法启动。")
                        Button("重新启动模块") {
                            Task { @MainActor in
                                guard recoveryID == id else { return }
                                let result = await host.handle(.setEnabled(id, true))
                                guard recoveryID == id, result == .accepted,
                                      !ModulePresentation.needsRecovery(id, registry: host.registry,
                                          installation: modules?.installation) else { return }
                                recoveryID = nil
                                selection.selectManually(id)
                            }
                        }.accessibilityIdentifier("module-recovery-restart-" + id)
                    }
                }.frame(width: 190).padding(14)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(id)
            }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .onChange(of: modules?.moduleSwitches.changing) { previous, current in
            guard let id = recoveryID, previous?.contains(id) == true, current?.contains(id) == false,
                  !ModulePresentation.needsRecovery(id, registry: host.registry,
                      installation: modules?.installation) else { return }
            recoveryID = nil
        }
        .accessibilityIdentifier("nearpane-domain-button-board")
        #if canImport(NearpaneTray)
        .trayCaptureControlLevel(active: showsModes)
        #endif
    }

    #if canImport(NearpaneTray)
    private func captureBoard(_ grid: WorkbenchButtonGrid, modules: EmbeddedModules, slots: SelectorSlots) -> some View {
        let voiceIndex = slots.voice(manifests.firstIndex { $0.id == BuiltinCatalog.voice })
        let control = CaptureVoiceControl(voice: modules.voice, slot: voiceIndex, keyCount: grid.frames.count)
        return ZStack(alignment: .topLeading) {
                TrayCaptureModeBoard(module: modules.tray, grid: grid,
                                     reservedSlot: control.reservedSlot)
                    .contextMenu {
                        if control.reservedSlot == nil, let title = control.stopTitle {
                            Button(title) { Task { await modules.voice.pauseFromButtonBoard() } }
                        }
                    }
                if let index = control.reservedSlot {
                    let frame = grid.frames[index]
                    domainButton(manifests[slots.start + index])
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.x, y: frame.y)
                }
            }
            .onChange(of: control.reservedSlot) { _, _ in display?.boardChanged?() }
    }
    #endif

    @ViewBuilder private var cells: some View {
        ForEach(manifests) { manifest in
            domainButton(manifest)
        }
        if showsDotShortcut {
            DotBoardKey(host: host, edge: edge, modules: modules, selection: selection) {
                host.usage.used(.dot)
                recoveryID = nil
                if selection.activeModuleID == BuiltinCatalog.screenshots { modules?.retireScreenshotBoardPresentation() }
                NotebookTextEditor.finishSidebarEditing()
            }.id(DualSurfacePolicy.dot)
        }
    }

    private func domainButton(_ manifest: ModuleManifest) -> some View {
        let needsRecovery = ModulePresentation.needsRecovery(manifest.id, registry: host.registry,
            installation: modules?.installation)
        return DomainButtonCell(host: host, manifest: manifest, modules: modules,
                                selected: selection.activeModuleID == manifest.id && !needsRecovery) {
            recoveryID = WorkbenchEntryAction.activate(manifest.id, host: host,
                modules: modules, selection: selection) ? nil : manifest.id
        }
    }
}

private struct DotBoardKey: View {
    let host: HostSession
    let edge: SurfaceEdge
    let modules: EmbeddedModules?
    let selection: DualSurfaceSelection
    let prepare: () -> Void
    private var selected: Bool { selection.activeModuleID == DualSurfacePolicy.dot }
    @BoardState private var hovered = false
    @BoardState private var anchor = DotPanelAnchor()

    var body: some View {
        BoardKeyButton(id: DualSurfacePolicy.dot) {
            prepare()
            selection.toggle(DualSurfacePolicy.dot)
        } label: {
            SidebarMark(.dot, selected: selected, accent: host.configuration.accent.color, hovered: hovered)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .background { DotWindowReader(anchor: anchor).allowsHitTesting(false).accessibilityHidden(true) }
        }
        .buttonStyle(SidebarKeyStyle(selected: selected, hovered: hovered))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hovered = $0 }
        .boardActivationEvents()
        .contextMenu {
            #if canImport(NearpaneTray)
            if let modules {
                Button("打开本地截图草稿") {
                    prepare()
                    modules.presentLocalDraft(from: anchor.window, edge: edge, host: host)
                }
            }
            #endif
        }
        .accessibilityLabel("打开或收起 dot")
        .accessibilityIdentifier("nearpane-dot-shortcut")
    }
}

private struct DomainButtonCell: View {
    let host: HostSession
    let manifest: ModuleManifest
    let modules: EmbeddedModules?
    let selected: Bool
    let action: () -> Void
    @BoardState private var hovered = false

    var body: some View {
        BoardKeyButton(id: manifest.id, action: action) {
            Group {
                #if canImport(NearpaneVoice)
                if manifest.id == BuiltinCatalog.voice, !selected, let modules, modules.voiceKeyLive {
                    LiveVoiceMark(modules.voice)
                } else { symbol }
                #else
                symbol
                #endif
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(SidebarKeyStyle(selected: selected, hovered: hovered))
        .onHover { hovered = $0 }
        .boardActivationEvents()
        .accessibilityLabel(ModulePresentation.title(manifest))
        #if canImport(NearpaneVoice)
        .accessibilityValue(announcesCapture ? "正在收音" : "")
        .contextMenu {
            if manifest.id == BuiltinCatalog.voice, let modules, modules.voice.canPauseFromButtonBoard {
                Button(modules.voiceKeyLive ? "暂停收音" : "停止自动恢复收音") {
                    Task { await modules.voice.pauseFromButtonBoard() }
                }
            }
        }
        #endif
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("nearpane-domain-" + manifest.id)
    }

    private var announcesCapture: Bool {
        manifest.id == BuiltinCatalog.voice && modules?.voiceKeyLive == true
    }
    private var symbol: some View {
        SidebarMark(.module(manifest.id), fallback: manifest.symbol, selected: selected,
                    accent: host.configuration.accent.color, hovered: hovered)
    }
}

private extension View {
    @ViewBuilder func boardActivationEvents() -> some View {
        if #available(macOS 15.0, *) { allowsWindowActivationEvents() }
        else { self }
    }
}

#if canImport(NearpaneTray)
extension EmbeddedModules {
    package func presentLocalDraft(from window: NSWindow?, edge: SurfaceEdge, host: HostSession) {
        tray.presentLocalDraft(from: window, edge: edge, appearance: { [weak host] in
            host?.configuration.paneAppearance ?? .init()
        }) { [weak host] screen in
            SurfaceGlass(settings: screen.paneDisplayID.flatMap { host?.panelPresentationSettings(on: $0).glass } ?? .init())
        }
    }
}
#endif
