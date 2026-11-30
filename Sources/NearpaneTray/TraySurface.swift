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
                                if let row = module.rows.first(where: { $0.id == id }) {
                                    thumbnail(row, cell: cell, unit: viewport.naturalSize.width / 246)
                                }
                            case .camera:
                                if module.expanded {
                                    captureMenu(cell: cell)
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
            .overlay(alignment: .bottomLeading) {
                if let message = module.issue ?? module.attachmentFeedback {
                    Text(message).font(.caption2).lineLimit(2).help(message)
                        .padding(3).background(.background, in: RoundedRectangle(cornerRadius: 4)).allowsHitTesting(false)
                }
            }
        }
    }

    private func captureMenu(cell: CGSize) -> some View {
        let layout = TrayCaptureMenuLayout(cell: cell, count: module.menuOrder.count)
        return Grid(horizontalSpacing: layout.spacing, verticalSpacing: layout.spacing) {
            ForEach(0..<layout.rows, id: \.self) { row in
                GridRow {
                    ForEach(0..<layout.columns, id: \.self) { column in
                        let index = row * layout.columns + column
                        if index < module.menuOrder.count {
                            let action = module.menuOrder[index]
                            Button { module.capture(action) } label: {
                                Image(systemName: action.symbol)
                                    .frame(width: layout.itemSize.width, height: layout.itemSize.height)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel(action.label).help(action.label)
                            .accessibilityIdentifier("tray-capture-mode-" + String(describing: action))
                        }
                    }
                }
            }
        }
        .buttonStyle(TrayEntryStyle(radius: 7))
        .font(.system(size: 13, weight: .regular))
        .frame(width: cell.width, height: cell.height)
        .accessibilityAction(named: "收起截图方式") { module.collapseMenu() }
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
            view.toolTip = "已存入托盘。当前仅支持在专用测试草稿中附加。"
            return
        }
        view.setAccessibilityRole(.button)
        let action = row.status == .failed ? "重试附加" : row.status == .unknown ? "核对原操作" : "附加到草稿"
        view.setAccessibilityLabel(action + "，截图 " + String(row.sequence))
        view.toolTip = action
    }
    static func dismantleNSView(_ view: HitView, coordinator: ()) { view.abort() }

    final class HitView: NSView {
        weak var module: TrayModule?
        var row: AssetRecord?
        var held: TrayPress?
        override var needsPanelToBecomeKey: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard let row, let module, !module.localOnly, let window,
                  module.pointer.begin(assetID: row.id, screenPoint: window.convertPoint(toScreen: event.locationInWindow),
                    timestamp: event.timestamp, clickCount: event.clickCount, doubleClickInterval: NSEvent.doubleClickInterval,
                    acceptsSelection: true) else { return }
            held = module.beginPress(row)
            if held == nil { module.pointer.cancel() }
        }
        override func mouseUp(with event: NSEvent) {
            guard let module, let press = held else { return }
            held = nil
            let inside = bounds.contains(convert(event.locationInWindow, from: nil))
            guard module.pointer.end(inside: inside) == press.id, row?.id == press.id else { press.target.cancel(); return }
            Task { await module.finishPress(press) }
        }
        func abort() {
            if let held { held.target.cancel(); module?.pointer.cancel() }
            held = nil
        }
        override func accessibilityPerformPress() -> Bool {
            guard let module, let row, let press = module.beginPress(row) else { return false }
            Task { await module.finishPress(press) }; return true
        }
    }
}
