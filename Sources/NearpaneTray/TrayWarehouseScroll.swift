import AppKit
import SwiftUI

/// A stable screenshot identity and a point offset, not a page number.
struct TrayWarehouseAnchor: Equatable {
    let slot: TrayContentSlot
    let offsetWithinRow: CGFloat
}
struct TrayWarehouseScrollGeometry {
    let slots: [TrayContentSlot]
    let cell: CGSize
    let gap: CGFloat
    let padding: CGFloat
    var pitch: CGFloat { cell.height + gap }
    var contentHeight: CGFloat { 2 * padding + CGFloat((slots.count + 1) / 2) * pitch - (slots.isEmpty ? 0 : gap) }
    func anchor(at offset: CGFloat) -> TrayWarehouseAnchor? {
        guard offset > 0.5, pitch > 0, !slots.isEmpty else { return nil }
        let row = max(0, min((slots.count - 1) / 2, Int(floor((offset - padding) / pitch))))
        let index = row * 2
        let chosen = slots[index] == .spacer && index + 1 < slots.count ? index + 1 : index
        return .init(slot: slots[chosen], offsetWithinRow: offset - padding - CGFloat(row) * pitch)
    }
    func offset(for anchor: TrayWarehouseAnchor?) -> CGFloat? {
        guard let anchor, let index = slots.firstIndex(of: anchor.slot) else { return nil }
        return max(0, padding + CGFloat(index / 2) * pitch + anchor.offsetWithinRow)
    }
}

/// Native continuous scrolling and cell reuse. Only the currently visible cells
/// host SwiftUI/image views; an old warehouse is not rendered into one giant bitmap.
struct TrayWarehouseScroll: NSViewRepresentable {
    @Environment(\.accessibilityEnabled) private var accessibilityEnabled
    @Environment(\.colorScheme) private var colorScheme
    let module: TrayModule
    let slots: [TrayContentSlot]
    let viewport: CGSize
    let cell: CGSize
    let columnGap: CGFloat
    let rowGap: CGFloat
    let padding: CGFloat
    let captureActive: Bool
    let content: (TrayContentSlot) -> AnyView

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> CaptureAwareScrollView {
        let scroll = CaptureAwareScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.horizontalScrollElasticity = .none
        scroll.verticalScrollElasticity = .automatic
        scroll.contentView.postsBoundsChangedNotifications = true
        let collection = NSCollectionView()
        collection.backgroundColors = [.clear]
        collection.isSelectable = false
        collection.collectionViewLayout = NSCollectionViewFlowLayout()
        collection.register(WarehouseItem.self, forItemWithIdentifier: WarehouseItem.identifier)
        collection.dataSource = context.coordinator
        scroll.documentView = collection
        context.coordinator.scroll = scroll
        context.coordinator.observer = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak coordinator = context.coordinator] _ in
                MainActor.assumeIsolated {
                    guard let coordinator, let scroll = coordinator.scroll else { return }
                    coordinator.module?.recordScrollOffset(scroll.contentView.bounds.minY)
                }
            }
        return scroll
    }
    func updateNSView(_ scroll: CaptureAwareScrollView, context: Context) { context.coordinator.update(self, in: scroll) }
    static func dismantleNSView(_ scroll: CaptureAwareScrollView, coordinator: Coordinator) {
        if let observer = coordinator.observer { NotificationCenter.default.removeObserver(observer) }
        coordinator.observer = nil
        (scroll.documentView as? NSCollectionView)?.dataSource = nil
        scroll.documentView = nil
    }

    final class CaptureAwareScrollView: NSScrollView {
        var captureActive = false
        override func scrollWheel(with event: NSEvent) {
            // The same visible cancel cover must remain reachable throughout a shot.
            if !captureActive { super.scrollWheel(with: event) }
        }
    }
    @MainActor final class Coordinator: NSObject, NSCollectionViewDataSource {
        weak var scroll: CaptureAwareScrollView?
        weak var module: TrayModule?
        var observer: NSObjectProtocol?
        private var slots: [TrayContentSlot] = []
        private var geometry: TrayWarehouseScrollGeometry?
        private var builder: (TrayContentSlot) -> AnyView = { _ in AnyView(EmptyView()) }
        private var suspendedAnchor: TrayWarehouseAnchor?

        func update(_ value: TrayWarehouseScroll, in scroll: CaptureAwareScrollView) {
            guard let collection = scroll.documentView as? NSCollectionView,
                  let layout = collection.collectionViewLayout as? NSCollectionViewFlowLayout else { return }
            let oldOffset = scroll.contentView.bounds.minY
            var anchor = geometry?.anchor(at: oldOffset)
            if value.captureActive && !scroll.captureActive { suspendedAnchor = anchor }
            if !value.captureActive && scroll.captureActive {
                anchor = suspendedAnchor ?? anchor
                suspendedAnchor = nil
            }
            let next = TrayWarehouseScrollGeometry(slots: value.slots, cell: value.cell, gap: value.rowGap, padding: value.padding)
            // Explicit user removal can delete the top item; choose its nearest
            // surviving neighbour instead of jumping back to the camera.
            if let saved = anchor, !value.slots.contains(saved.slot), let old = slots.firstIndex(of: saved.slot) {
                let neighbours = Array(slots.dropFirst(old + 1)) + Array(slots.prefix(old).reversed())
                anchor = neighbours.first(where: value.slots.contains).map { .init(slot: $0, offsetWithinRow: saved.offsetWithinRow) }
            }
            let changed = slots != value.slots
            slots = value.slots
            // New reusable NSHostingViews form their own environment roots.
            // Explicitly propagate the board's accessibility and appearance.
            builder = { slot in AnyView(value.content(slot)
                .environment(\.accessibilityEnabled, value.accessibilityEnabled)
                .environment(\.colorScheme, value.colorScheme)) }
            module = value.module
            scroll.captureActive = value.captureActive
            layout.itemSize = value.cell
            layout.minimumInteritemSpacing = value.columnGap
            layout.minimumLineSpacing = value.rowGap
            layout.sectionInset = NSEdgeInsets(top: value.padding, left: value.padding, bottom: value.padding, right: value.padding)
            scroll.frame.size = value.viewport
            collection.frame = CGRect(origin: .zero, size: CGSize(width: value.viewport.width,
                height: max(value.viewport.height, next.contentHeight)))
            if changed { collection.reloadData() }
            layout.invalidateLayout()
            collection.layoutSubtreeIfNeeded()
            for index in collection.indexPathsForVisibleItems() where index.item < slots.count {
                (collection.item(at: index) as? WarehouseItem)?.configure(builder(slots[index.item]))
            }
            let requested = value.captureActive ? 0 : (next.offset(for: anchor) ?? (oldOffset <= 0.5 ? 0 : oldOffset))
            let offset = min(max(0, requested), max(0, next.contentHeight - value.viewport.height))
            scroll.contentView.scroll(to: CGPoint(x: 0, y: offset))
            scroll.reflectScrolledClipView(scroll.contentView)
            geometry = next
        }
        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { slots.count }
        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: WarehouseItem.identifier, for: indexPath)
            if let item = item as? WarehouseItem, indexPath.item < slots.count { item.representedObject = String(describing: slots[indexPath.item]); item.configure(builder(slots[indexPath.item])) }
            return item
        }
    }
    @MainActor final class WarehouseHostingView: NSHostingView<AnyView> {
        override var needsPanelToBecomeKey: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    @MainActor final class WarehouseItem: NSCollectionViewItem {
        static let identifier = NSUserInterfaceItemIdentifier("NearpaneWarehouseCell")
        private var host: NSHostingView<AnyView>!
        override func loadView() {
            host = WarehouseHostingView(rootView: AnyView(EmptyView()))
            view = host
        }
        func configure(_ content: AnyView) { _ = view; host.rootView = content }
        override func prepareForReuse() { super.prepareForReuse(); host?.rootView = AnyView(EmptyView()) }
    }
}
