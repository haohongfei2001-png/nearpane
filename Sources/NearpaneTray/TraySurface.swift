import AppKit
import SwiftUI
import UniformTypeIdentifiers
import RiftletCore
import NearpaneCore

private typealias ViewState<T> = State<T>

public struct TraySurface: View {
    let module: TrayModule
    let left: Bool
    let edge: SurfaceEdge
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale
    @Namespace private var morph
    let settings: DisplaySettings
    let showsCaptureControls: Bool
    let imagesOnly: Bool
    private let onContentUse: () -> Void
    public init(_ module: TrayModule, left: Bool) { self.init(module,left:left,settings:.init()) }
    public init(_ module: TrayModule, left: Bool, settings: DisplaySettings, edge: SurfaceEdge? = nil,
                showsCaptureControls: Bool = false, imagesOnly: Bool = false,
                onContentUse: @escaping () -> Void = {}) {
        self.module = module; self.left = left; self.settings = settings
        self.edge = edge ?? settings.edge ?? (left ? .left : .right)
        self.showsCaptureControls = showsCaptureControls
        self.imagesOnly = imagesOnly
        self.onContentUse = onContentUse
    }

    public var body: some View {
        GeometryReader { outer in
            let message = module.boardFeedback
            let viewport = outer.size
            let pad = settings.points(.trayPadding, in: outer.size.width)
            let gap = settings.points(.columnGap, in: outer.size.width)
            let controlsHeight = showsCaptureControls ? CGFloat(WorkbenchVisualPolicy.captureControlsHeight) : 0
            let feedbackHeight = CGFloat(module.feedbackHeight)
            let compactNotice = !showsCaptureControls && TrayLayout.noticeAtSide(
                height: viewport.height, padding: pad, notice: feedbackHeight)
            let container = compactNotice ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            let warehouseViewport = CGSize(width: max(0, viewport.width - (compactNotice ? 28 : 0)),
                height: max(0, viewport.height - controlsHeight - (compactNotice ? 0 : feedbackHeight)))
            let rowGap = settings.points(.rowGap, in: warehouseViewport.height)
            // A selector-based camera never occupies an image slot. Inline and
            // header presentations remain available to standalone module hosts.
            let slots = showsCaptureControls || imagesOnly ? module.imageSlots : module.slots
            let columns = edge.isHorizontal ? 1 : 2
            let width = TrayLayout.warehouseCellWidth(viewport: warehouseViewport.width, padding: pad,
                                                      gap: gap, displayScale: displayScale, columns: columns)
            // Match the two-row viewport instead of leaving a fixed-height shelf
            // at the top of a taller presentation. Preserve short scrolling rows.
            let usableRow = floor((warehouseViewport.height - 2 * pad - rowGap) * displayScale / 2) / displayScale
            let rowHeight = imagesOnly && columns == 2 ? min(78, max(63, usableRow)) : 63
            let cell = CGSize(width: width, height: rowHeight)
            let entryHeight: CGFloat? = !showsCaptureControls && !imagesOnly && module.latestSlots == [.camera]
                ? (width < 80 ? 57 : 40) : nil
            container {
                if showsCaptureControls {
                    TrayCaptureControls(module: module,
                        cell: CGSize(width: max(0, viewport.width - 2 * pad), height: controlsHeight),
                        onContentUse: onContentUse)
                        .disabled(!module.active || !module.connected || !module.captureEntry)
                        .padding(.horizontal, pad)
                        .frame(width: viewport.width, height: controlsHeight)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("截图方式")
                        .accessibilityIdentifier("screenshot-capture-controls")
                }
                TrayWarehouseScroll(module: module, slots: slots, viewport: warehouseViewport, cell: cell,
                                    columnGap: gap, rowGap: rowGap, padding: pad,
                                    compactEntryHeight: entryHeight, hasOverflow: module.hasScrollableOverflow,
                                    captureActive: !imagesOnly && module.captureSessionActive, columns: columns) { slot, itemSize in
                    AnyView(slotView(slot, cell: itemSize, unit: outer.size.width / 246))
                }
                .frame(width: warehouseViewport.width, height: warehouseViewport.height)
                if let message {
                    TrayFeedbackView(module: module, message: message, onContentUse: onContentUse, compact: compactNotice)
                        .frame(width: compactNotice ? 28 : viewport.width, height: feedbackHeight)
                }
            }
            .contentShape(Rectangle())
            .background { TrayCaptureWindowLevel(active: module.captureSessionActive) }
            .onHover { inside in if inside { module.prepareAttachments() } }
            .accessibilityElement(children: .contain).accessibilityLabel("截图板")
            .accessibilityHint(message ?? "")
            .accessibilityIdentifier("tray-content")
            .onExitCommand { onContentUse(); module.collapseMenu() }
        }
    }

    @ViewBuilder
    private func slotView(_ slot: TrayContentSlot, cell: CGSize, unit: CGFloat) -> some View {
                    Group {
                        switch slot {
                        case .spacer:
                            Color.clear.accessibilityHidden(true)
                        case .shot(let id):
                            if let row = module.displayedRow(id) {
                                thumbnail(row, cell: cell, unit: unit)
                            }
                        case .camera:
                            if module.expanded {
                                TrayCaptureControls(module: module, cell: cell, onContentUse: onContentUse)
                            } else {
                                Button {
                                    onContentUse()
                                    Task {
                                        if !module.connected { await module.connect() }
                                        module.toggleMenu()
                                    }
                                } label: {
                                    TrayCameraGlyph(width: 20)
                                        .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
                                        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                                }.buttonStyle(TrayEntryStyle()).accessibilityLabel("开始" + module.defaultCapture.label).accessibilityIdentifier("tray-camera-entry")
                            }
                        }
                    }
                    .frame(width: cell.width, height: cell.height)
                    .background {
                        // A screenshot already owns a fitted rim. Its unused
                        // slot stays clear instead of becoming a second card.
                        if case .shot = slot { Color.clear }
                        else if case .spacer = slot { Color.clear }
                        else { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.primary.opacity(0.035)) }
                    }
    }

    private func thumbnail(_ row: AssetRecord, cell: CGSize, unit: CGFloat) -> some View {
        // Leave only transparent space for the shallow shadow. A filled padded
        // backing turns the screenshot into a second card inside the board.
        let inset = min((imagesOnly ? 0.5 : 2) * unit, cell.width / 8, cell.height / 8)
        let size = TrayLayout.fitted(pixels: .init(width: row.image.pixelWidth, height: row.image.pixelHeight),
                                     cell: .init(width: cell.width - 2 * inset, height: cell.height - 2 * inset))
        let radius = min(size.width * (imagesOnly ? 10 : 4) / 114, size.height / 2)
        let leaving = module.swallowing.contains(row.id)
        return ZStack(alignment: .center) {
            TrayImage(row: row, size: size, module: module)
                .opacity(module.flyingID == row.id ? 0 : 1)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay { TrayImageRim(radius: radius).allowsHitTesting(false).accessibilityHidden(true) }
                .shadow(color: .black.opacity(0.05), radius: 1, y: 1)
                .overlay(alignment: .bottomTrailing) {
                    if let symbol = statusSymbol(row.status) {
                        Image(systemName: symbol).font(.caption2.weight(.medium)).padding(3)
                            .background(.regularMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(.primary.opacity(contrast == .increased ? 0.5 : 0.1), lineWidth: 0.5))
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: size.width, height: size.height)
        }.frame(width: cell.width, height: cell.height)
            // The whole grid cell is the target, even for a narrow or short
            // image. Only the pixels, drag preview and arrival remain fitted.
            .overlay { ThumbnailHit(row: row, module: module, arrivalID: module.arrival?.id,
                                   left: left, imageSize: size, onContentUse: onContentUse) }
            .overlay(alignment: .topLeading) {
                OriginalReadNotice(module: module, id: row.id)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .overlay(alignment: .topTrailing) {
                if module.localDraft.route != nil && module.localDraft.selection.ids.contains(row.id) {
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .blue).padding(4).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .offset(x: leaving && !reducedMotion ? (left ? -56 : 56) : 0)
            .opacity(leaving ? 0 : 1)
            .animation(reducedMotion ? nil : .easeIn(duration: 0.12), value: leaving)
    }
    private func statusSymbol(_ state: QueueStatus) -> String? {
        switch state {
        case .failed: "arrow.clockwise"
        case .missing: "exclamationmark.triangle"
        case .transferring: "ellipsis"
        // An unconfirmed observation can follow a completed file input or a
        // proven handoff. The latest action's feedback explains that result;
        // a question mark on the reusable original would imply a file problem.
        case .unknown, .used, .pending: nil
        }
    }
}

/// Keep an unreadable original identifiable even when the camera owns the
/// footer. Observe inside the hosted cell, not when the grid is rebuilt.
private struct OriginalReadNotice: View {
    let module: TrayModule
    let id: UUID
    var body: some View {
        if let badge = module.dragBadge(for: id) {
            Text(badge)
                .font(.system(size: 10, weight: .medium)).lineLimit(1)
                .padding(.horizontal, 4).padding(.vertical, 3)
                .background(.regularMaterial, in: Capsule())
        }
    }
}

/// A failed task remains discoverable without covering its original or asking
/// the user to find a tooltip. Long causes and recovery stay in this small,
/// explicitly opened explanation; ordinary capture and success stay quiet.
private struct TrayFeedbackView: View {
    let module: TrayModule
    let message: String
    let onContentUse: () -> Void
    let compact: Bool
    @ViewState private var showingDetails = false

    var body: some View {
        Button { onContentUse(); showingDetails = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(.secondary).accessibilityHidden(true)
                if !compact {
                    Text(message).lineLimit(2).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.system(size: 9))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(message)
        .help(message)
        .accessibilityHint("查看详情和恢复操作")
        .accessibilityIdentifier("tray-feedback")
        .popover(isPresented: $showingDetails) {
            VStack(alignment: .leading, spacing: 12) {
                Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("tray-feedback-details")
                HStack {
                    if let recovery = module.boardFeedbackRecovery {
                        Button(recovery.title) {
                            showingDetails = false
                            Task { await module.recoverFromBoardFeedback(recovery) }
                        }
                        .accessibilityIdentifier("tray-feedback-recovery")
                    }
                    Spacer()
                    Button("完成") { showingDetails = false }
                        .accessibilityIdentifier("tray-feedback-close")
                }.controlSize(.small)
            }
            .padding(12).frame(width: 280)
        }
    }
}

/// The selector is temporarily owned by capture. Only these three buttons exist
/// in the hit-test and accessibility trees. A spare slot is just board material.
public struct TrayCaptureModeBoard: View {
    private let module: TrayModule
    private let grid: WorkbenchButtonGrid
    private let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale

    private let reservedSlot: Int?
    public init(module: TrayModule, grid: WorkbenchButtonGrid, accent: Color = .accentColor, reservedSlot: Int? = nil) {
        self.reservedSlot = reservedSlot
        self.module = module
        self.grid = grid
        self.accent = accent
    }

    struct Key: Identifiable, Equatable {
        let id: TrayCapture
        let frame: SurfaceRect

        func symbol(selected: TrayCapture?) -> String {
            selected == id ? "xmark" : id.symbol
        }
    }

    /// Reserve the camera's actual slot for the launch mode for the whole
    /// session. Selecting a different mode moves only the cover, never the keys.
    static func keys(grid: WorkbenchButtonGrid, launch: TrayCapture, reservedSlot: Int? = nil) -> [Key] {
        let modes = TrayCapture.menuCases
        guard let camera = grid.captureSlot, let slots = grid.captureSlots, slots.contains(camera),
              slots.count == modes.count, modes.contains(launch) else { return [] }
        let candidates = grid.frames.indices.filter { $0 != reservedSlot && $0 != camera }
        let adjacent = candidates.sorted {
            abs($0 - camera) == abs($1 - camera) ? $0 < $1 : abs($0 - camera) < abs($1 - camera)
        }
        guard camera != reservedSlot, adjacent.count >= 2 else { return [] }
        let used = ([camera] + adjacent.prefix(2)).sorted()
        var order = modes.filter { $0 != launch }
        order.insert(launch, at: used.prefix { $0 < camera }.count)
        return zip(order, used).map { Key(id: $0.0, frame: grid.frames[$0.1]) }
    }

    public var body: some View { controls(selected: module.captureSelection) }

    @ViewBuilder func controls(selected: TrayCapture?) -> some View {
        let keys = Self.keys(grid: grid, launch: module.boardCaptureDefault, reservedSlot: reservedSlot)
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: grid.width, height: grid.height)
                .allowsHitTesting(false).accessibilityHidden(true)
            if let current = keys.first(where: { $0.id == selected }) {
                // Only the paint moves. Hit regions and menu order are stable.
                Capsule().fill(Color.primary.opacity(0.085))
                    .overlay {
                        if contrast == .increased { Capsule().strokeBorder(.primary, lineWidth: 1.5) }
                    }
                    .frame(width: 58, height: 42)
                    .frame(width: current.frame.width, height: current.frame.height)
                    .offset(x: current.frame.x, y: current.frame.y)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.174), value: selected)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            ForEach(keys) { key in
                let cancel = key.id == selected
                BoardKeyButton(id: "capture-\(key.id)-\(cancel)") {
                    module.pressBoardMode(key.id)
                } label: {
                    Group {
                        if cancel {
                            Image(systemName: "xmark").font(.system(size: 17, weight: .medium))
                        } else {
                            WorkbenchGlyph(key.id == .region ? .region : key.id == .window ? .window : .screen,
                                           fallback: key.symbol(selected: selected))
                        }
                    }
                        .contentTransition(.identity)
                        .frame(width: key.frame.width, height: key.frame.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(CaptureModeStyle(selected: cancel))
                .allowsWindowActivationEvents()
                .accessibilityLabel(module.captureLabel(for: key.id))
                .accessibilityAddTraits(cancel ? .isSelected : [])
                .accessibilityHint(cancel ? module.activeCaptureFeedback ?? "" : "")
                .accessibilityIdentifier(cancel ? "tray-capture-cancel" : "tray-capture-mode-" + String(describing: key.id))
                .offset(x: key.frame.x, y: key.frame.y)
                .id(key.id)
            }
        }
        .frame(width: grid.width, height: grid.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("截图方式")
    }
}

private struct CaptureModeStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var hovered = false
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        let ink = Color(nsColor: SidebarTextColor.primary)
        return configuration.label
            .foregroundStyle(ink.opacity(selected || hovered || contrast == .increased ? 1 : 0.74))
            .background {
                Capsule().fill(ink.opacity(configuration.isPressed ? 0.11 : hovered ? 0.045 : 0))
                    // SwiftUI unions visible decoration into the button's AX frame.
                    // Inherit the key width so hovering never moves the hit boundary.
                    .frame(height: 42)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: hovered)
    }
}

/// Each physical key retains its mouse target while the X cover moves over the
/// active slot. It is a cancellable continuous session, not a progress spinner.
struct TrayCaptureControls: View {
    let module: TrayModule
    let cell: CGSize
    var onContentUse: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let layout = TrayCaptureMenuLayout(cell: cell, count: module.menuOrder.count)
        ZStack(alignment: .topLeading) {
            ForEach(Array(module.menuOrder.enumerated()), id: \.element) { index, action in
                let frame = layout.frame(at: index)
                Button { onContentUse(); module.capture(action) } label: {
                    Image(systemName: action.symbol)
                        .opacity(module.captureSelection == action ? 0 : 1)
                        .frame(width: frame.width, height: frame.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TrayEntryStyle(radius: 7))
                .help(action.label)
                .accessibilityLabel(action.label)
                .accessibilityIdentifier("tray-capture-mode-" + String(describing: action))
                .accessibilityHidden(module.captureSelection == action)
                .offset(x: frame.minX, y: frame.minY)
            }
            if let action = module.captureSelection, let index = module.menuOrder.firstIndex(of: action) {
                let frame = layout.frame(at: index)
                Button { onContentUse(); module.collapseMenu() } label: {
                    TrayCancelCover(size: frame.size, mode: action)
                        .overlay(alignment: .topTrailing) {
                            if module.activeCaptureFeedback != nil {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .font(.system(size: 9, weight: .medium)).foregroundStyle(.primary)
                                    .padding(2).allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                }
                .buttonStyle(TrayEntryStyle(radius: 6))
                .accessibilityLabel(module.captureLabel(for: action))
                .accessibilityHint(module.activeCaptureFeedback ?? "")
                .help(module.activeCaptureFeedback ?? module.captureLabel(for: action))
                .accessibilityIdentifier("tray-capture-cancel")
                .offset(x: frame.minX, y: frame.minY)
                .transition(reduceMotion ? .identity : .opacity)
                .zIndex(1)
            }
        }
        .font(.system(size: 13, weight: .regular))
        .frame(width: cell.width, height: cell.height, alignment: .topLeading)
        .clipped()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: module.captureSelection)
        .accessibilityAction(named: "退出截图") { onContentUse(); module.collapseMenu() }
    }
}

/// The compact full-screen presentation uses the same cancel cover and the
/// same live capture session. It never creates a second controller or mode.
public struct TrayCaptureCancelControl: View {
    private let module: TrayModule
    private let size: CGFloat
    private let permitsAction: () -> Bool

    public init(module: TrayModule, size: CGFloat = 32, permitsAction: @escaping () -> Bool = { true }) {
        self.module = module; self.size = size; self.permitsAction = permitsAction
    }

    public var body: some View {
        Button {
            if permitsAction() { module.collapseMenu() }
        } label: {
            TrayCancelCover(size: CGSize(width: size, height: size), mode: module.captureSelection)
        }
        .buttonStyle(TrayEntryStyle(radius: 6))
        .frame(width: size, height: size)
        .help(module.activeCaptureFeedback.map { $0 + "\n点击退出截图。" } ?? "退出截图")
        .accessibilityLabel(module.captureSelection.map { module.captureLabel(for: $0) } ?? "退出截图")
        .accessibilityIdentifier("fullscreen-capture-cancel")
    }
}

public extension View {
    func trayCaptureControlLevel(active: Bool) -> some View {
        background { TrayCaptureWindowLevel(active: active) }
    }
}

private struct TrayCancelCover: View {
    let size: CGSize
    let mode: TrayCapture?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
            if let mode, size.width >= 48, size.height >= 48 {
                Text(mode.label).font(.system(size: 10)).lineLimit(1)
            }
        }
            .foregroundStyle(.primary)
            .frame(width: size.width, height: size.height)
            .background(.background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(.primary.opacity(contrast == .increased ? 0.55 : 0.20), lineWidth: 1)
            }
            .contentShape(Rectangle())
    }
}

/// The raised viewfinder and centered lens use Riftlet's 28 × 24 camera outline.
struct TrayCameraGlyph: View {
    let width: CGFloat

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 28, y: size.height / 24)
            var path = Path()
            path.addLines([CGPoint(x: 3, y: 5.5), CGPoint(x: 8.3, y: 5.5), CGPoint(x: 10.8, y: 1.4),
                           CGPoint(x: 17.2, y: 1.4), CGPoint(x: 19.8, y: 5.5),
                           CGPoint(x: 25.2, y: 5.5)])
            path.addQuadCurve(to: CGPoint(x: 26.8, y: 7.2), control: CGPoint(x: 26.8, y: 5.5))
            path.addLine(to: CGPoint(x: 26.8, y: 20.9))
            path.addQuadCurve(to: CGPoint(x: 25.2, y: 22.5), control: CGPoint(x: 26.8, y: 22.5))
            path.addLine(to: CGPoint(x: 2.8, y: 22.5))
            path.addQuadCurve(to: CGPoint(x: 1.2, y: 20.9), control: CGPoint(x: 1.2, y: 22.5))
            path.addLine(to: CGPoint(x: 1.2, y: 7.2))
            path.addQuadCurve(to: CGPoint(x: 3, y: 5.5), control: CGPoint(x: 1.2, y: 5.5))
            path.closeSubpath()
            path.addEllipse(in: CGRect(x: 9.5, y: 9.3, width: 9, height: 9))
            context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }.frame(width: width, height: width * 24 / 28)
    }
}

/// A single border follows the fitted bitmap, with no second opaque backing.
private struct TrayImageRim: View {
    let radius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var scale

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
    var body: some View {
        shape.strokeBorder(contrast == .increased ? Color.primary.opacity(0.55)
                           : (colorScheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.14)),
                           lineWidth: contrast == .increased ? 1 : 1 / max(1, scale))
    }
}

/// The tray's camera/menu keys use the same restrained local feedback in both
/// full and stowed presentations. Only the surface changes; glyphs and hit
/// regions keep their size, position and contrast throughout the interaction.
struct TrayEntryStyle: ButtonStyle {
    var radius: CGFloat = 9
    @ViewState private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        let pressed = configuration.isPressed && enabled
        configuration.label
            .background {
                shape.fill(Color.primary.opacity(pressed ? (dark ? 0.12 : 0.07)
                                                   : hovered && enabled ? (dark ? 0.065 : 0.035) : 0))
                    .allowsHitTesting(false)
            }
            .overlay {
                shape.strokeBorder(.primary.opacity(focused ? 0.65 : contrast == .increased ? 0.45 : 0),
                                   lineWidth: focused ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
            .opacity(enabled ? 1 : 0.46)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: pressed)
            .onHover { hovered = $0 }
    }
}

struct TrayCaptureStyle: ButtonStyle {
    var unit: CGFloat = 1
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.displayScale) private var scale

    func makeBody(configuration: Configuration) -> some View {
        let dark = colorScheme == .dark
        configuration.label
            .foregroundStyle(contrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
            .background {
                // Riftlet's camera key has a raised face and a short contact edge.
                // Keep the full key as the button's hit area in both menu states.
                GeometryReader { proxy in
                    let shape = RoundedRectangle(cornerRadius: min(12 * unit, proxy.size.height / 2, proxy.size.width / 2), style: .continuous)
                    let depth = configuration.isPressed ? 0 : min(proxy.size.height * 0.08, 4.5 * unit)
                    shape.fill(.background)
                        .overlay { shape.fill(.tint.opacity(dark ? 0.42 : 0.29)) }
                        .opacity(opaque ? 1 : 0.80)
                    shape.fill(.background)
                        .overlay { shape.fill(.tint.opacity(dark ? 0.27 : 0.11)) }
                        .opacity(opaque || contrast == .increased ? 1 : dark ? 0.85 : 0.95)
                        .overlay { shape.strokeBorder(contrast == .increased ? Color.primary : .white.opacity(dark ? 0.27 : 0.42),
                                                      lineWidth: contrast == .increased ? 1 : 1 / max(1, scale)) }
                        .padding(.bottom, depth)
                }.allowsHitTesting(false)
            }
    }
}

/// A cache hit can finish synchronously while an earlier, smaller decode is
/// still queued. Bind delivered pixels to this view's latest content and size;
/// changing geometry must never let that late result blur the restored panel.
@MainActor
final class TrayThumbnailPresentation: ObservableObject {
    struct Request: Equatable {
        let assetID: UUID
        let fingerprint: String
        let pixels: Int

        init(asset: ImportedAsset, pixels: Int) {
            assetID = asset.id
            fingerprint = asset.sha256
            self.pixels = min(768, max(1, pixels))
        }
    }

    @Published private(set) var image: CGImage?
    private var current: Request?
    private var generation: UInt64 = 0

    func load(_ request: Request, resolve: (@escaping (CGImage?) -> Void) -> Void) {
        generation &+= 1
        let token = generation
        if current?.assetID != request.assetID || current?.fingerprint != request.fingerprint { image = nil }
        current = request
        resolve { [weak self] result in
            guard let self, self.generation == token, self.current == request else { return }
            self.image = result
        }
    }

    func cancel() {
        generation &+= 1
        current = nil
        image = nil
    }
}

private struct TrayImage: View {
    let row: AssetRecord
    let size: CGSize
    let module: TrayModule
    @Environment(\.displayScale) private var scale
    @StateObject private var thumbnail = TrayThumbnailPresentation()
    private var maxPixels: Int { max(1, Int(ceil(max(size.width, size.height) * scale))) }
    private var request: TrayThumbnailPresentation.Request { .init(asset: row.image, pixels: maxPixels) }
    var body: some View {
        Group {
            if let pixels = thumbnail.image { Image(decorative: pixels, scale: scale).resizable().aspectRatio(contentMode: .fit) }
            else { Image(systemName: "photo").foregroundStyle(.tertiary) }
        }
        .task(id: request) {
            thumbnail.load(request) { completion in module.thumbnail(row, pixels: request.pixels, completion: completion) }
        }
        .onDisappear { thumbnail.cancel() }
        .accessibilityHidden(true)
    }
}

/// Freeze both the screenshot and the draft on mouse-down. Reflow can never make mouse-up
/// append the replacement under the pointer. The upstream gate is shared by all cells.
struct ThumbnailHit: NSViewRepresentable {
    let row: AssetRecord
    let module: TrayModule
    let arrivalID: UUID?
    let left: Bool
    var imageSize: CGSize? = nil
    var onContentUse: () -> Void = {}
    func makeNSView(context: Context) -> HitView { HitView() }
    func updateNSView(_ view: HitView, context: Context) {
        view.imageSize = imageSize
        view.onContentUse = onContentUse
        view.configure(row: row, module: module)
        if arrivalID == row.id {
            let session = module.archiveSession
            module.thumbnail(row, pixels: 256) { [weak view] image in
                guard let image else { return }
                DispatchQueue.main.async { [weak view] in
                    // The collection can recycle or withdraw the native cell
                    // between decode completion and this presentation turn.
                    guard let view, view.onContentUse != nil, view.module === module, module.archiveSession == session,
                          view.row?.image == row.image, view.row?.visibilityRevision == row.visibilityRevision else { return }
                    module.presentArrival(row, view: view, left: left, image: image, frame: view.imageFrame)
                }
            }
        }
        view.setAccessibilityElement(true)
        let date = row.image.capturedAt ?? row.image.firstSeenAt
        let identity = date.formatted(date: .abbreviated, time: .standard)
            + " · \(row.image.pixelWidth) × \(row.image.pixelHeight) px"
        let explanation = module.dragNotice(for: row.id).map { $0 + "\n" + identity } ?? identity
        view.setAccessibilityHelp(explanation)
        if module.localDraft.route != nil {
            view.setAccessibilityRole(.button)
            let state = module.localDraft.selection.ids.contains(row.id) ? "已在 dot 本地草稿" : "加入 dot 本地草稿"
            view.setAccessibilityLabel(state + "，截图 " + String(row.sequence))
            view.toolTip = explanation + "\n" + state
            return
        }
        if module.localOnly {
            view.setAccessibilityRole(.image)
            view.setAccessibilityLabel("截图 " + String(row.sequence))
            view.toolTip = explanation + "\n拖入目标应用即可使用原图。"
            return
        }
        view.setAccessibilityRole(.button)
        let action = row.visibility != .visible ? "再次附加到草稿" : "附加到草稿"
        view.setAccessibilityLabel(action + "，截图 " + String(row.sequence))
        view.toolTip = explanation + "\n" + action
    }
    static func dismantleNSView(_ view: HitView, coordinator: ()) {
        view.onContentUse = nil
        view.abort(); view.cancelOriginalPreparation()
    }

    class HitView: NSView, NSDraggingSource {
        weak var module: TrayModule?
        var row: AssetRecord?
        var imageSize: CGSize?
        var onContentUse: (() -> Void)?
        var imageFrame: CGRect {
            guard let imageSize else { return bounds }
            let size = CGSize(width: min(bounds.width, imageSize.width), height: min(bounds.height, imageSize.height))
            return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                          width: size.width, height: size.height)
        }
        private var localPress: (id: UUID, route: UUID)?
        var held: TrayPress?
        var downPoint: CGPoint?
        var dragURL: URL?
        private var verifiedOriginal: ScreenshotArchiveMedia.DragOriginal?
        var dragImage: CGImage?
        var dragLoad: Task<Void, Never>?
        var activeDrag: (module: TrayModule, row: AssetRecord, session: UUID)?
        private var activeDragUse: UUID?
        private var downEvent: NSEvent?
        private weak var gestureWindow: NSWindow?
        private var pressObservations: [NSKeyValueObservation] = []
        private var awaitingDrag = false
        private var originalReadFailed = false
        private struct OriginalIdentity: Equatable {
            let image: ImportedAsset
            let session: UUID?
        }
        private var originalIdentity: OriginalIdentity?
        // SwiftUI may remove/reuse the view while AppKit's asynchronous drag
        // still calls its source. The source and immutable preview survive until
        // AppKit reports the real outcome, independently of that view hierarchy.
        private var draggingLifetime: HitView?
        private var draggingPreview: NSImage?
        var mouseButtonIsDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
        // A later press in another application is invisible to AppKit.
        // Compare Quartz release counts at mouse-down and drag admission.
        var mouseReleaseCount: () -> UInt32? = {
            let count = CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseUp)
            return count == 0 ? nil : count
        }
        private var releasesAtPress: UInt32?
        private var gestureMonitor: Any?
        private var outsideReleaseMonitor: Any?
        private var tracking: NSTrackingArea?
        private var previewWork: Task<Void, Never>?
        private var previewToken = UUID()
        private var preview: NSPanel?

        private func endPreview() {
            previewWork?.cancel()
            previewWork = nil
            previewToken = UUID()
            if let panel = preview {
                panel.parent?.removeChildWindow(panel)
                panel.orderOut(nil)
                panel.contentView = nil
                preview = nil
            }
        }

        private func schedulePreview() {
            endPreview()
            guard let row, let module, module.active, downPoint == nil, activeDrag == nil,
                  !mouseButtonIsDown(), let parent = window, parent.isVisible else { return }
            let token = previewToken
            let frame = convert(bounds, to: nil)
            previewWork = Task { [weak self, weak parent, weak module] in
                do { try await Task.sleep(for: .milliseconds(370)) } catch { return }
                guard let self, let module, let parent, parent === self.window,
                      token == self.previewToken, self.convert(self.bounds, to: nil) == frame else { return }
                module.thumbnail(row, pixels: 768) { [weak self, weak parent, weak module] bitmap in
                    guard let self, let bitmap, let parent, let module, module.active,
                          self.window === parent, parent.isVisible, parent.occlusionState.contains(.visible),
                          self.previewToken == token, self.row?.id == row.id, self.module === module,
                          !self.isHiddenOrHasHiddenAncestor, !self.mouseButtonIsDown(),
                          self.convert(self.bounds, to: nil) == frame,
                          self.visibleRect.contains(self.convert(parent.mouseLocationOutsideOfEventStream, from: nil)),
                          let screen = parent.screen else { return }
                    let rect = TrayPreviewGeometry.frame(source: parent.frame, anchor: parent.convertToScreen(frame),
                        work: screen.visibleFrame, pixels: CGSize(width: bitmap.width, height: bitmap.height))
                    guard let rect else { return }
                    // A transient child, like a tooltip: never takes focus, activates
                    // the app, registers a document or receives any input.
                    let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
                    panel.isReleasedWhenClosed = false
                    panel.ignoresMouseEvents = true
                    panel.isOpaque = false
                    panel.backgroundColor = .clear
                    panel.hasShadow = true
                    panel.hidesOnDeactivate = false
                    panel.isExcludedFromWindowsMenu = true
                    panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
                    panel.setAccessibilityElement(false)
                    let image = NSImageView(frame: CGRect(origin: .zero, size: rect.size))
                    image.image = NSImage(cgImage: bitmap, size: rect.size)
                    image.imageScaling = .scaleProportionallyUpOrDown
                    image.wantsLayer = true
                    image.layer?.cornerRadius = 12
                    image.layer?.masksToBounds = true
                    panel.contentView = image
                    self.preview = panel
                    parent.addChildWindow(panel, ordered: .above)
                }
            }
        }

        @objc private func clipChanged(_ note: Notification) { endPreview() }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let clip = enclosingScrollView?.contentView {
                NotificationCenter.default.addObserver(self, selector: #selector(clipChanged(_:)),
                    name: NSView.boundsDidChangeNotification, object: clip)
            }
        }


        func configure(row: AssetRecord, module: TrayModule) {
            let identity = OriginalIdentity(image: row.image, session: module.archiveSession)
            let changed = originalIdentity != identity || self.module !== module
            // A session or original change also invalidates the held gesture,
            // even if the visible row happens to have the same identifier.
            if changed || self.row?.visibilityRevision != row.visibilityRevision { abort() }
            // A cached thumbnail can complete synchronously: install identity
            // before requesting it, not after a callback has rejected the new row.
            self.module = module; self.row = row
            guard changed else { return }
            originalIdentity = identity
            cancelOriginalPreparation()
            verifiedOriginal = nil; dragURL = nil; dragImage = nil; originalReadFailed = false
            module.thumbnail(row, pixels: 256) { [weak self] image in
                guard let self, self.originalIdentity == identity else { return }
                self.dragImage = image
            }
        }

        private func prepareOriginal() {
            guard dragURL == nil, dragLoad == nil, let module, let row,
                  let session = module.archiveSession else { return }
            originalReadFailed = false
            let identity = originalIdentity
            dragLoad = Task { [weak self] in
                let original = await module.archiveDragOriginal(row.image, session: session)
                guard let self, !Task.isCancelled, self.originalIdentity == identity,
                      self.row?.id == row.id, self.module === module, module.archiveSession == session else { return }
                self.dragLoad = nil
                // The file can change while the asynchronous hash is running,
                // or while its result is waiting to return to the main actor.
                self.verifiedOriginal = original
                self.originalPrepared(original?.isCurrent == true ? original?.url : nil)
            }
        }

        func cancelOriginalPreparation() {
            dragLoad?.cancel()
            dragLoad = nil
        }

        func originalPrepared(_ url: URL?) {
            dragURL = url; originalReadFailed = url == nil
            if url != nil, let row, let module, let session = module.archiveSession {
                module.reportDragPreparationIssue(nil, assetID: row.id, session: session)
            }
            needsDisplay = true
            guard awaitingDrag else { return }
            if url != nil { beginPreparedDrag() }
            else { reportUnavailableOriginal() }
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard awaitingDrag, dragURL == nil, !originalReadFailed else { return }
            let badge = NSRect(x: max(0, bounds.maxX - 23), y: max(0, bounds.minY + 3), width: 20, height: 20)
            NSColor.windowBackgroundColor.withAlphaComponent(0.9).setFill()
            NSBezierPath(ovalIn: badge).fill()
            NSImage(systemSymbolName: "clock", accessibilityDescription: nil)?.draw(in: badge.insetBy(dx: 3, dy: 3))
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(area); tracking = area
        }
        override func mouseEntered(with event: NSEvent) {
            schedulePreview()
            module?.prepareAttachments()
            // Browsing history only needs thumbnails. Verify the full original
            // when the pointer reaches this image, not for every recycled cell.
            prepareOriginal()
        }
        override func mouseExited(with event: NSEvent) {
            endPreview()
            // Leaving during a held drag must not cancel its ready continuation.
            guard downPoint == nil, activeDrag == nil else { return }
            cancelOriginalPreparation()
        }
        override var needsPanelToBecomeKey: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if window !== newWindow {
                NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
                // A delayed original read must not start a system drag using
                // a mouse-down from a detached/reparented collection cell.
                // abort does not retire an already admitted AppKit session.
                abort()
                cancelOriginalPreparation()
            }
            super.viewWillMove(toWindow: newWindow)
        }
        override func viewDidHide() {
            abort()
            cancelOriginalPreparation()
            super.viewDidHide()
        }
        // Collection inserts and scroll settling can move a cell under an
        // almost stationary pointer. Measure actual motion in screen points.
        private func pointerPosition(_ event: NSEvent) -> CGPoint {
            window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
        }
        // An async original can arrive after the same NSWindow has been
        // withdrawn and shown again. Checking only its final state would
        // resurrect the old gesture. Observe only until release or handoff.
        private func watchSource(_ source: NSWindow) {
            let cancel: @MainActor () -> Void = { [weak self] in
                self?.abort()
                self?.cancelOriginalPreparation()
            }
            pressObservations = [
                source.observe(\.isVisible, options: [.new]) { _, change in
                    if change.newValue == false { MainActor.assumeIsolated { cancel() } }
                },
                source.observe(\.ignoresMouseEvents, options: [.new]) { _, change in
                    if change.newValue == true { MainActor.assumeIsolated { cancel() } }
                },
                source.observe(\.alphaValue, options: [.new]) { _, change in
                    if let alpha = change.newValue, alpha <= 0 { MainActor.assumeIsolated { cancel() } }
                }
            ]
        }
        override func mouseDown(with event: NSEvent) {
            guard activeDrag == nil else { return }
            onContentUse?()
            abort()
            if let row, let module { configure(row: row, module: module) }
            // A mouse-up lost during a surface change must not let the old
            // cell mistake this new left button hold for its own drag.
            module?.pressedThumbnail?.abort()
            module?.pressedThumbnail = self
            downPoint = pointerPosition(event)
            downEvent = event
            releasesAtPress = mouseReleaseCount()
            gestureWindow = window
            if let window { watchSource(window) }
            prepareOriginal() // Retry a previous failed prefetch on a new user gesture.
            // A release may go to a different control or application. The
            // source must then discard its pending click and let a deferred
            // warehouse refresh proceed, even if there is no next mouse-down.
            let press = ObjectIdentifier(event)
            gestureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] next in
                let nextID = ObjectIdentifier(next)
                let released = next.type == .leftMouseUp
                let timestamp = next.timestamp
                MainActor.assumeIsolated {
                    if released { self?.releaseObserved(press, at: timestamp) }
                    else if let self, let downEvent = self.downEvent,
                            ObjectIdentifier(downEvent) != nextID { self.abort() }
                }
                return next
            }
            // Observe just the end of this press. No pointer coordinates,
            // keyboard data or continuing background observation are needed.
            outsideReleaseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] up in
                let timestamp = up.timestamp
                MainActor.assumeIsolated { self?.releaseObserved(press, at: timestamp) }
            }
            if let row, let route = module?.localDraft.route {
                localPress = (row.id, route)
                return
            }
            guard let row, let module, !module.localOnly,
                  module.pointer.begin(assetID: row.id) else { return }
            held = module.beginPress(row, eventUptime: event.timestamp)
            guard held != nil else { module.pointer.cancel(); return }
        }
        private func releaseObserved(_ press: ObjectIdentifier, at timestamp: TimeInterval) {
            // Local monitors run BEFORE the destination receives mouseUp.
            // Let the normal click finish. Only retire a still-orphaned press,
            // never an already admitted drag or a replacement press.
            DispatchQueue.main.async { [weak self] in
                guard let self, let downEvent, ObjectIdentifier(downEvent) == press,
                      timestamp >= downEvent.timestamp else { return }
                abort()
                cancelOriginalPreparation()
            }
        }
        override func mouseUp(with event: NSEvent) {
            let unfinishedDrag = awaitingDrag
            let clicked = downPoint != nil && bounds.contains(convert(event.locationInWindow, from: nil))
            clearGesture()
            if unfinishedDrag {
                if originalReadFailed { reportUnavailableOriginal() }
                else if let row, let module, let session = module.archiveSession {
                    // Mouse-up ends the attempt. The remaining hover read can
                    // be cancelled without a callback, so never promise live
                    // progress or a later handoff after release.
                    module.reportDragPreparationIssue("松开时原图尚未就绪，未拖出。请重新拖动。",
                        assetID: row.id, session: session, badge: "请重试")
                }
                return
            }
            // Pin the original and destination on mouse-down. End capture only
            // on click, before starting the attachment, so reflow cannot detach
            // a held gesture and a real drag keeps its native lifecycle.
            guard let module else { return }
            if let local = localPress {
                localPress = nil
                guard clicked, let row, row.id == local.id, module.localDraft.route == local.route else { return }
                module.endBoardCapture()
                module.localDraft.attach(row, route: local.route, module: module)
                return
            }
            guard let press = held else {
                if clicked { module.endBoardCapture() }
                return
            }
            held = nil
            guard module.pointer.end(inside: clicked) == press.id, row?.id == press.id else { module.cancelPress(press); return }
            module.endBoardCapture()
            Task { await module.finishPress(press) }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let downPoint else { return }
            let point = pointerPosition(event)
            guard hypot(point.x - downPoint.x, point.y - downPoint.y) >= 4 else { return }
            cancelAttachmentPress()
            awaitingDrag = true
            needsDisplay = true
            if dragURL != nil { beginPreparedDrag() }
            else if originalReadFailed { reportUnavailableOriginal() }
            // Completion resumes this same held gesture, even when the pointer
            // has stopped moving. A release/cancel never synthesizes a later drag.
        }

        // Crossing the drag threshold ends the attachment press. During a
        // cold read AppKit has no session yet, but this same gesture can still
        // deliver the original. Hover, cancellation and failed reads do not count.
        var isPreparingHeldDrag: Bool {
            dragLoad?.isCancelled == false && !originalReadFailed && hasLiveDragGesture
        }

        private var hasLiveDragGesture: Bool { awaitingDrag && hasLivePress }

        // The collection may defer a projection change only for the actual
        // physical press, never for a hover, a stale down or a replaced asset.
        var hasLivePress: Bool {
            guard downPoint != nil, let downEvent, activeDrag == nil,
                  mouseButtonIsDown(), module?.pressedThumbnail === self,
                  originalIdentity?.session == module?.archiveSession,
                  let sourceWindow = window, sourceWindow === gestureWindow,
                  sourceWindow.isVisible, sourceWindow.alphaValue > 0, !sourceWindow.ignoresMouseEvents,
                  !sourceWindow.isMiniaturized, !isHiddenOrHasHiddenAncestor,
                  downEvent.windowNumber == sourceWindow.windowNumber, !bounds.isEmpty else { return false }
            // A missed mouseUp followed by a press outside any thumbnail
            // can leave both pressedThumbnail and pressedMouseButtons set.
            guard let releasesAtPress, let releasesNow = mouseReleaseCount() else { return true }
            return releasesNow == releasesAtPress
        }

        private func beginPreparedDrag() {
            guard hasLiveDragGesture, let downEvent, let dragURL, let row, let module,
                  let session = module.archiveSession,
                  originalIdentity == OriginalIdentity(image: row.image, session: session) else {
                abort()
                return
            }
            // Both a warm hover and an asynchronous completion reach this
            // point. The source could have moved during the held gesture.
            if let verifiedOriginal, !verifiedOriginal.isCurrent {
                self.verifiedOriginal = nil
                self.dragURL = nil
                prepareOriginal()
                return
            }
            guard let use = module.beginNativeDrag(row, session: session) else {
                if module.archiveDeletionIsPending(row.id) {
                    module.reportDragPreparationIssue("这张截图正在删除。", assetID: row.id, session: session, badge: "删除中")
                }
                abort()
                return
            }
            clearGesture()
            activeDrag = (module, row, session)
            activeDragUse = use
            let frame = dragPreviewFrame
            let preview = dragImage.map { NSImage(cgImage: $0, size: frame.size) }
                ?? NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
                ?? NSImage(size: frame.size)
            draggingPreview = preview
            draggingLifetime = self
            let item = NSDraggingItem(pasteboardWriter: dragURL as NSURL)
            item.setDraggingFrame(frame, contents: preview)
            if let coordinator = (enclosingScrollView as? TrayWarehouseScroll.CaptureAwareScrollView)?.coordinator {
                coordinator.registerNativeDrag { startDragging(item, event: downEvent) }
            } else {
                startDragging(item, event: downEvent)
            }
        }

        /// A single-pixel strip from a long capture can fit into a fraction
        /// of one display pixel. Keep the image and delivery untouched, but
        /// never hand a zero-sized raster to AppKit during a live refit.
        var dragPreviewFrame: CGRect {
            let fitted = imageFrame
            let pixel = 1 / max(1, window?.backingScaleFactor ?? 1)
            guard fitted.width.isFinite, fitted.height.isFinite, !fitted.isEmpty else { return bounds }
            let width = max(pixel, fitted.width), height = max(pixel, fitted.height)
            return CGRect(x: fitted.midX - width / 2, y: fitted.midY - height / 2, width: width, height: height)
        }

        func startDragging(_ item: NSDraggingItem, event: NSEvent) {
            beginDraggingSession(with: [item], event: event, source: self)
        }

        private func reportUnavailableOriginal() {
            guard let row, let module, let session = module.archiveSession else { return }
            module.reportDragPreparationIssue("暂时无法读取这张原图，请重新拖动。", assetID: row.id, session: session)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            _ = finishDrag(operation)
        }
        func finishDrag(_ operation: NSDragOperation) -> Task<Void, Never>? {
            let completed = activeDrag
            let use = activeDragUse
            activeDrag = nil
            activeDragUse = nil
            draggingPreview = nil; draggingLifetime = nil
            guard let completed else { return nil }
            guard operation == .copy else {
                if let use { completed.module.releaseDragOriginal(use) }
                return nil
            }
            return Task {
                defer { if let use { completed.module.releaseDragOriginal(use) } }
                await completed.module.finishDrag(completed.row, session: completed.session)
            }
        }
        override func scrollWheel(with event: NSEvent) { endPreview(); super.scrollWheel(with: event) }
        func abort() {
            endPreview()
            cancelAttachmentPress()
            // Retire an earlier mouse-down. A system drag already in flight keeps
            // its frozen activeDrag until AppKit reports completion or cancellation.
            clearGesture()
        }
        private func clearGesture() {
            pressObservations.removeAll()
            if let gestureMonitor { NSEvent.removeMonitor(gestureMonitor) }
            if let outsideReleaseMonitor { NSEvent.removeMonitor(outsideReleaseMonitor) }
            gestureMonitor = nil
            outsideReleaseMonitor = nil
            if module?.pressedThumbnail === self {
                module?.pressedThumbnail = nil
                (enclosingScrollView as? TrayWarehouseScroll.CaptureAwareScrollView)?.coordinator?.pressEnded()
            }
            downPoint = nil; downEvent = nil; releasesAtPress = nil
            gestureWindow = nil; awaitingDrag = false; needsDisplay = true
        }
        private func cancelAttachmentPress() {
            localPress = nil
            if let held {
                if let module { module.cancelPress(held); module.pointer.cancel() }
                else { held.target.cancel() }
            }
            held = nil
        }
        override func accessibilityPerformPress() -> Bool {
            guard let module, let row else { return false }
            onContentUse?()
            if let route = module.localDraft.route {
                module.endBoardCapture()
                module.localDraft.attach(row, route: route, module: module)
                return true
            }
            let press = module.beginPress(row)
            module.endBoardCapture()
            guard let press else { return false }
            Task { await module.finishPress(press) }; return true
        }
    }
}

enum TrayPreviewGeometry {
    static func frame(source: CGRect, anchor: CGRect, work: CGRect, pixels: CGSize) -> CGRect? {
        guard pixels.width > 0, pixels.height > 0, work.intersects(source) else { return nil }
        let margin: CGFloat = 12
        let area = work.insetBy(dx: margin, dy: margin)
        let vertical = source.height > source.width
        let leading = vertical ? source.midX > area.midX : source.midY > area.midY
        let width = vertical ? (leading ? source.minX - area.minX : area.maxX - source.maxX) - margin : area.width
        let height = vertical ? area.height : (leading ? source.minY - area.minY : area.maxY - source.maxY) - margin
        guard width >= 120 && height >= 90 else { return nil }
        let scale = min(min(392, width) / pixels.width, min(340, height) / pixels.height)
        let w = pixels.width * scale, h = pixels.height * scale
        let x = vertical ? (leading ? source.minX - margin - w : source.maxX + margin) : anchor.midX - w / 2
        let y = vertical ? anchor.midY - h / 2 : (leading ? source.minY - margin - h : source.maxY + margin)
        return CGRect(x: max(area.minX, min(area.maxX - w, x)), y: max(area.minY, min(area.maxY - h, y)),
                      width: w, height: h)
    }
}

/// Thumbnail strip for the module card. Reuse the tray cache, never open an archive.
public struct TrayModulePreview: View {
    let module: TrayModule
    public init(module: TrayModule) { self.module = module }
    public var body: some View {
        let rows = Array(module.warehouseRows.prefix(3))
        if rows.isEmpty { Text("还没有截图").foregroundStyle(.secondary) }
        else {
            GeometryReader { bounds in
                let width = min(128, bounds.size.width * 0.45, bounds.size.height * 1.26)
                let size = CGSize(width: width, height: width * 0.625)
                let offset = min(width * 0.62, (bounds.size.width - width) * 0.45)
                ZStack {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        let side: CGFloat = rows.count == 2 ? (index == 0 ? -0.6 : 0.6)
                            : (index == 0 ? 0 : index == 1 ? -1 : 1)
                        TrayImage(row: row, size: size, module: module)
                            .frame(width: size.width, height: size.height)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.62)))
                            .shadow(color: .black.opacity(0.09), radius: 3, y: 2)
                            .rotationEffect(.degrees(8 * side))
                            .offset(x: side * offset)
                            .zIndex(index == 0 ? 1 : 0)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }.accessibilityLabel("最近的 \(rows.count) 张截图")
        }
    }
}
