import AppKit
import SwiftUI
import UniformTypeIdentifiers
import RiftletCore
import NearpaneCore

private typealias ViewState<T> = State<T>

public struct TraySurface: View {
    let module: TrayModule
    let left: Bool
    let horizontal: Bool
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var morph
    let settings: DisplaySettings
    public init(_ module: TrayModule, left: Bool) { self.init(module,left:left,settings:.init()) }
    public init(_ module: TrayModule, left: Bool, settings: DisplaySettings, horizontal: Bool = false) {
        self.module = module; self.left = left; self.settings = settings; self.horizontal = horizontal
    }

    public var body: some View {
        GeometryReader { outer in
            let viewport = TrayBoardViewport(size: outer.size, naturalRows: module.rowCount,
                                             horizontal: horizontal, settings: settings)
            let pad = viewport.padding, gap = viewport.columnGap, rowGap = viewport.rowGap
            let slots = module.slots
            let cell = viewport.cell
            ScrollView(horizontal ? .horizontal : .vertical) {
                LazyVGrid(columns: [GridItem(.fixed(cell.width), spacing: gap), GridItem(.fixed(cell.width))], spacing: rowGap) {
                    ForEach(slots, id: \.self) { slot in
                        Group {
                            switch slot {
                            case .shot(let id):
                                if let row = module.displayedRows.first(where: { $0.id == id }) {
                                    thumbnail(row, cell: cell, unit: viewport.naturalSize.width / 246)
                                        .accessibilityIdentifier("tray-saved-screenshot-" + id.uuidString)
                                }
                            case .camera:
                                if module.expanded {
                                    TrayCaptureControls(module: module, cell: cell)
                                } else {
                                    Button {
                                        Task {
                                            if !module.connected { await module.connect() }
                                            module.toggleMenu()
                                        }
                                    } label: {
                                        TrayCameraGlyph(width: 20)
                                            .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
                                            .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                                    }.buttonStyle(TrayEntryStyle()).accessibilityLabel("展开截图方式").accessibilityIdentifier("tray-camera-entry")
                                }
                            case .folder:
                                Image(systemName: "folder").font(.system(size: 18, weight: .regular))
                                    .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .accessibilityLabel("文件拖放区").accessibilityIdentifier("tray-file-drop")
                            case .file(let id):
                                if let file = module.files.first(where: { $0.id == id }) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                                        .resizable().scaledToFit().padding(6)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .onDrag { NSItemProvider(object: file.url as NSURL) }
                                        .help(file.url.lastPathComponent).accessibilityLabel(file.url.lastPathComponent)
                                        .accessibilityIdentifier("tray-saved-file-" + id.uuidString)
                                }
                            }
                        }
                        .frame(width: cell.width, height: cell.height)
                        .background {
                            // A screenshot already owns a fitted rim. Its unused
                            // slot stays clear instead of becoming a second card.
                            if case .shot = slot { Color.clear }
                            else { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.primary.opacity(0.035)) }
                        }
                    }
                }
                .padding(pad)
                .frame(width: viewport.naturalSize.width, height: viewport.naturalSize.height, alignment: .top)
            }
            .scrollDisabled(!viewport.overflows)
            .scrollIndicators(.hidden)
            .frame(width: outer.size.width, height: outer.size.height, alignment: .top)
            .contentShape(Rectangle())
            .background {
                // Let the native viewport reveal the remaining full-size cells.
                // Page and history actions also remain available in the menu.
                if !viewport.overflows { TrayScrollObserver(module: module) }
            }
            .background { TrayCaptureWindowLevel(active: module.captureSelection != nil) }
            .onHover { inside in if inside { module.prepareAttachments() } }
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
                guard !files.isEmpty else { return false }
                Task {
                    for provider in files {
                        let url: URL? = await withCheckedContinuation { resume in
                            provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                                resume.resume(returning: data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) })
                            }
                        }
                        if let url, url.isFileURL { await module.importFiles([url]) }
                    }
                }
                return true
            }
            .accessibilityElement(children: .contain).accessibilityLabel("截图与文件托盘").accessibilityIdentifier("tray-content")
            .onExitCommand { module.collapseMenu() }
            .contextMenu {
                if module.hasRecentHistory {
                    Button(module.showingRecentHistory ? "返回当前托盘" : "最近截图") {
                        module.showRecentHistory(!module.showingRecentHistory)
                    }.disabled(module.captureSelection != nil)
                }
                Button("向前翻页") { module.navigate(up: true) }
                Button("向后翻页") { module.navigate(up: false) }
            }
            .overlay(alignment: .bottomLeading) {
                if let message = module.issue ?? module.attachmentFeedback {
                    Text(message).font(.caption2).lineLimit(2).help(message)
                        .padding(3).background(.background, in: RoundedRectangle(cornerRadius: 4)).allowsHitTesting(false)
                }
            }
        }
    }

    private func thumbnail(_ row: AssetRecord, cell: CGSize, unit: CGFloat) -> some View {
        let rim = min(2.75 * unit, cell.width / 8, cell.height / 8)
        let foot = min(0.75 * unit, cell.height / 10)
        let size = TrayLayout.fitted(pixels: .init(width: row.image.pixelWidth, height: row.image.pixelHeight),
                                     cell: .init(width: cell.width - 2 * rim, height: cell.height - 2 * rim - foot))
        let leaving = module.swallowing.contains(row.id)
        return ZStack(alignment: .center) {
            TrayImage(row: row, size: size, module: module)
                .opacity(module.flyingID == row.id ? 0 : 1)
                .overlay(alignment: .bottomTrailing) {
                    if let symbol = statusSymbol(row.status) {
                        Image(systemName: symbol).font(.caption2.weight(.medium)).padding(3)
                            .background(.regularMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(.primary.opacity(contrast == .increased ? 0.5 : 0.1), lineWidth: 0.5))
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: size.width, height: size.height)
                .overlay { ThumbnailHit(row: row, module: module, arrivalID: module.arrival?.id, left: left) }
                .padding(rim).padding(.bottom, foot)
                .background {
                    TrayTileBackground(radius: min((size.width + 2 * rim) * 9 / 114, (size.height + 2 * rim + foot) / 2))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                .offset(x: leaving && !reducedMotion ? (left ? -56 : 56) : 0)
                .opacity(leaving ? 0 : 1)
                .animation(reducedMotion ? nil : .easeIn(duration: 0.12), value: leaving)
        }.frame(width: cell.width, height: cell.height)
    }
    private func statusSymbol(_ state: QueueStatus) -> String? {
        switch state {
        case .unknown: "questionmark"
        case .failed: "arrow.clockwise"
        case .missing: "exclamationmark.triangle"
        case .transferring: "ellipsis"
        case .used, .pending: nil
        }
    }
}

/// Each physical key retains its mouse target while the X cover moves over the
/// active slot. It is a cancellable continuous session, not a progress spinner.
struct TrayCaptureControls: View {
    let module: TrayModule
    let cell: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let layout = TrayCaptureMenuLayout(cell: cell, count: module.menuOrder.count)
        Grid(horizontalSpacing: layout.spacing, verticalSpacing: layout.spacing) {
            ForEach(0..<layout.rows, id: \.self) { row in
                GridRow {
                    ForEach(0..<layout.columns, id: \.self) { column in
                        let index = row * layout.columns + column
                        if index < module.menuOrder.count {
                            let action = module.menuOrder[index]
                            Button { module.capture(action) } label: {
                                Group {
                                    if action == .defaultMode { TrayCameraGlyph(width: 15) }
                                    else { Image(systemName: action.symbol) }
                                }
                                .opacity(module.captureSelection == action ? 0 : 1)
                                .frame(width: layout.itemSize.width, height: layout.itemSize.height)
                                .contentShape(Rectangle())
                            }
                            .accessibilityLabel(module.captureLabel(for: action))
                            .help(module.captureLabel(for: action))
                            .accessibilityIdentifier(module.captureSelection == action
                                ? "tray-capture-cancel" : "tray-capture-mode-" + String(describing: action))
                        }
                    }
                }
            }
        }
        .buttonStyle(TrayEntryStyle(radius: 7))
        .font(.system(size: 13, weight: .regular))
        .overlay(alignment: .topLeading) {
            if let action = module.captureSelection, let index = module.menuOrder.firstIndex(of: action) {
                let frame = layout.frame(at: index)
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: max(0, frame.width - 2), height: max(0, frame.height - 2))
                    .background(.background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(.primary.opacity(contrast == .increased ? 0.55 : 0.16), lineWidth: 1)
                    }
                    .offset(x: frame.minX + 1, y: frame.minY + 1)
                    .transition(reduceMotion ? .identity : .move(edge: .leading).combined(with: .opacity))
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .frame(width: cell.width, height: cell.height)
        .clipped()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: module.captureSelection)
        .accessibilityAction(named: "退出截图") { module.collapseMenu() }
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

/// Riftlet's glass card follows the fitted bitmap. The grid slot stays fixed;
/// only the image above this passive backing accepts draft input.
private struct TrayTileBackground: View {
    let radius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.displayScale) private var scale

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
    var body: some View {
        shape.fill(Color(nsColor: .controlBackgroundColor))
            .opacity(reduceTransparency || contrast == .increased ? 1 : 0.90)
            .overlay {
                shape.strokeBorder(contrast == .increased ? Color.primary.opacity(0.55) : Color.white.opacity(colorScheme == .dark ? 0.25 : 0.6),
                                   lineWidth: contrast == .increased ? 1 : 1 / max(1, scale))
            }
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.16 : 0.08), radius: min(2.5, radius / 3), y: 1)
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
private struct ThumbnailHit: NSViewRepresentable {
    let row: AssetRecord
    let module: TrayModule
    let arrivalID: UUID?
    let left: Bool
    func makeNSView(context: Context) -> HitView { HitView() }
    func updateNSView(_ view: HitView, context: Context) {
        if view.row?.id != row.id || view.row?.visibilityRevision != row.visibilityRevision { view.abort() }
        if view.row?.id != row.id {
            view.dragURL = nil; view.dragImage = nil; view.dragLoad?.cancel()
            if let session = module.archiveSession {
                view.dragLoad = Task { [weak view] in
                    let url = await module.archiveOriginalURL(row.image, session: session)
                    guard let view, !Task.isCancelled, view.row?.id == row.id else { return }
                    view.dragURL = url
                }
                module.thumbnail(row, pixels: 256) { [weak view] image in
                    guard let view, view.row?.id == row.id, let image else { return }
                    view.dragImage = NSImage(cgImage: image, size: view.bounds.size)
                }
            }
        }
        view.module = module; view.row = row
        if arrivalID == row.id {
            module.thumbnail(row, pixels: 256) { [weak view] image in
                guard let view, view.row?.id == row.id, let image else { return }
                DispatchQueue.main.async { module.presentArrival(row, view: view, left: left, image: image) }
            }
        }
        view.setAccessibilityElement(true)
        if module.localOnly {
            view.setAccessibilityRole(.image)
            view.setAccessibilityLabel("截图 " + String(row.sequence))
            view.toolTip = "拖入目标应用即可使用原图。"
            return
        }
        view.setAccessibilityRole(.button)
        let action = module.showingRecentHistory ? "再次附加到草稿" : "附加到草稿"
        view.setAccessibilityLabel(action + "，截图 " + String(row.sequence))
        view.toolTip = action
    }
    static func dismantleNSView(_ view: HitView, coordinator: ()) { view.abort(); view.dragLoad?.cancel() }

    final class HitView: NSView, NSDraggingSource {
        weak var module: TrayModule?
        var row: AssetRecord?
        var held: TrayPress?
        var downPoint: CGPoint?
        var dragURL: URL?
        var dragImage: NSImage?
        var dragLoad: Task<Void, Never>?
        private var tracking: NSTrackingArea?
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(area); tracking = area
        }
        override func mouseEntered(with event: NSEvent) { module?.prepareAttachments() }
        override var needsPanelToBecomeKey: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            downPoint = convert(event.locationInWindow, from: nil)
            guard let row, let module, !module.localOnly, let window,
                  module.pointer.begin(assetID: row.id, screenPoint: window.convertPoint(toScreen: event.locationInWindow),
                    timestamp: event.timestamp, clickCount: event.clickCount, doubleClickInterval: NSEvent.doubleClickInterval,
                    acceptsSelection: true) else { return }
            held = module.beginPress(row, eventUptime: event.timestamp)
            if held == nil { module.pointer.cancel() }
        }
        override func mouseUp(with event: NSEvent) {
            downPoint = nil
            guard let module, let press = held else { return }
            held = nil
            let inside = bounds.contains(convert(event.locationInWindow, from: nil))
            guard module.pointer.end(inside: inside) == press.id, row?.id == press.id else { module.cancelPress(press); return }
            Task { await module.finishPress(press) }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let downPoint, let dragURL else { return }
            let point = convert(event.locationInWindow, from: nil)
            guard hypot(point.x - downPoint.x, point.y - downPoint.y) >= 4 else { return }
            self.downPoint = nil
            abort()
            // A verified original file, independent of all browser permissions.
            let item = NSDraggingItem(pasteboardWriter: dragURL as NSURL)
            item.setDraggingFrame(bounds, contents: dragImage ?? NSWorkspace.shared.icon(forFile: dragURL.path))
            beginDraggingSession(with: [item], event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
        override func scrollWheel(with event: NSEvent) { super.scrollWheel(with: event) }
        func abort() {
            if let held { module?.cancelPress(held); module?.pointer.cancel() }
            held = nil
        }
        override func accessibilityPerformPress() -> Bool {
            guard let module, let row, let press = module.beginPress(row) else { return false }
            Task { await module.finishPress(press) }; return true
        }
    }
}

private struct TrayScrollObserver: NSViewRepresentable {
    let module: TrayModule
    func makeNSView(context: Context) -> ScrollView { ScrollView(module: module) }
    func updateNSView(_ view: ScrollView, context: Context) { view.module = module }
    static func dismantleNSView(_ view: ScrollView, coordinator: ()) { view.stop() }

    final class ScrollView: NSView {
        var module: TrayModule
        private var monitor: Any?
        private var sum: CGFloat = 0
        private var used = false
        private var lastTime: TimeInterval = 0
        init(module: TrayModule) { self.module = module; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow(); stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, event.window === self.window,
                      self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { return event }
                self.scroll(event); return nil
            }
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        private func scroll(_ event: NSEvent) {
            guard event.momentumPhase.isEmpty else { return }
            let delta = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
            if !event.hasPreciseScrollingDeltas && event.phase.isEmpty {
                if delta != 0 { module.navigate(up: delta > 0) }; return
            }
            if event.phase.contains(.began) || (event.phase.isEmpty && event.timestamp - lastTime > 0.35) {
                used = false; sum = 0
            }
            lastTime = event.timestamp
            guard !used else { return }
            sum += delta
            if abs(sum) >= 8 { used = true; module.navigate(up: sum > 0); sum = 0 }
        }
    }
}
