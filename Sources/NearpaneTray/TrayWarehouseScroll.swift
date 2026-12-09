import AppKit
import SwiftUI

/// A real image and its position in the native viewport, never a page number.
struct TrayWarehouseAnchor: Equatable {
    let slot: TrayContentSlot
    let offsetWithinRow: CGFloat
}

struct TrayWarehouseScrollGeometry {
    let slots: [TrayContentSlot]
    let cell: CGSize
    let gap: CGFloat
    let padding: CGFloat
    var compactEntryHeight: CGFloat? = nil
    var columns: Int = 2
    private var columnCount: Int { max(1, columns) }
    var pitch: CGFloat { cell.height + gap }
    var rowCount: Int { (slots.count + columnCount - 1) / columnCount }
    var firstRowHeight: CGFloat { compactEntryHeight ?? cell.height }
    func rowTop(_ index: Int) -> CGFloat {
        padding + (index == 0 ? 0 : firstRowHeight + gap + CGFloat(index - 1) * pitch)
    }
    func size(at index: Int) -> CGSize {
        CGSize(width: cell.width, height: index < columnCount ? firstRowHeight : cell.height)
    }
    var contentHeight: CGFloat {
        guard rowCount > 0 else { return 2 * padding }
        return rowTop(rowCount - 1) + size(at: (rowCount - 1) * columnCount).height + padding
    }
    func documentHeight(viewport: CGFloat, hasOverflow: Bool) -> CGFloat { max(contentHeight, viewport) }
    func captureOffset(viewport: CGFloat) -> CGFloat {
        guard let index = slots.firstIndex(of: .camera) else { return max(0, contentHeight - viewport) }
        return max(0, rowTop(index / columnCount) + size(at: index).height + padding - viewport)
    }
    func anchor(at offset: CGFloat) -> TrayWarehouseAnchor? {
        guard pitch > 0, !slots.isEmpty else { return nil }
        let afterFirst = offset - padding - firstRowHeight - gap
        var row = min(rowCount - 1, afterFirst < 0 ? 0 : 1 + Int(floor(afterFirst / pitch)))
        if row + 1 < rowCount, offset >= rowTop(row) + size(at: row * columnCount).height { row += 1 }
        return .init(slot: slots[row * columnCount], offsetWithinRow: offset - rowTop(row))
    }
    func offset(for anchor: TrayWarehouseAnchor?) -> CGFloat? {
        guard let anchor, let index = slots.firstIndex(of: anchor.slot) else { return nil }
        return max(0, rowTop(index / columnCount) + anchor.offsetWithinRow)
    }
}

/// One native collection. At rest the default end folds non-current images;
/// ordinary scrolling unfolds that same ordered sequence, keeping the camera
/// as its final item. No history is ever appended after the camera.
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
    let compactEntryHeight: CGFloat?
    let hasOverflow: Bool
    let captureActive: Bool
    var columns: Int = 2
    let content: (TrayContentSlot, CGSize) -> AnyView

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> CaptureAwareScrollView {
        let scroll = CaptureAwareScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.horizontalScrollElasticity = .none
        // A compact tray ends at its content; native wheel and momentum remain
        // continuous without pulling empty space beyond the camera or history.
        scroll.verticalScrollElasticity = .none
        scroll.contentView = CaptureAwareClipView()
        scroll.contentView.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true
        let collection = NSCollectionView()
        collection.backgroundColors = [.clear]
        collection.isSelectable = false
        collection.collectionViewLayout = NSCollectionViewFlowLayout()
        collection.register(WarehouseItem.self, forItemWithIdentifier: WarehouseItem.identifier)
        collection.dataSource = context.coordinator
        collection.delegate = context.coordinator
        scroll.documentView = collection
        scroll.coordinator = context.coordinator
        context.coordinator.scroll = scroll
        let coordinator = context.coordinator
        let token = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
            object: scroll.contentView, queue: .main) { [weak coordinator] _ in
                MainActor.assumeIsolated {
                    guard let coordinator, let scroll = coordinator.scroll else { return }
                    coordinator.userScrolled(in: scroll)
                }
            }
        coordinator.observers.append(token)
        return scroll
    }
    func updateNSView(_ scroll: CaptureAwareScrollView, context: Context) { context.coordinator.update(self, in: scroll) }
    static func dismantleNSView(_ scroll: CaptureAwareScrollView, coordinator: Coordinator) {
        coordinator.observers.forEach(NotificationCenter.default.removeObserver)
        coordinator.observers.removeAll()
        coordinator.cancelScrollInteraction()
        scroll.coordinator = nil
        coordinator.module = nil
        coordinator.scroll = nil
        (scroll.documentView as? NSCollectionView)?.dataSource = nil
        (scroll.documentView as? NSCollectionView)?.delegate = nil
        scroll.documentView = nil
    }

    final class CaptureAwareScrollView: NSScrollView {
        weak var coordinator: Coordinator?
        var captureActive = false
        private(set) var deliveringWheel = false
        override var scrollerStyle: NSScroller.Style {
            get { super.scrollerStyle }
            set { super.scrollerStyle = .overlay }
        }
        override var hasVerticalScroller: Bool {
            get { super.hasVerticalScroller }
            // Collection layout can reconfigure its enclosing scroll view after
            // an update. Indicator visibility belongs to this native viewport.
            set { super.hasVerticalScroller = false }
        }
        override func scrollWheel(with event: NSEvent) {
            guard !captureActive else { return } // Keep the live cancel cell reachable.
            deliveringWheel = true
            defer { deliveringWheel = false }
            coordinator?.willHandleWheel(event)
            super.scrollWheel(with: event) // Native direction, acceleration and inertia.
            coordinator?.didHandleWheel(event, in: self)
        }
    }
    final class CaptureAwareClipView: NSClipView {
        var captureOffset: CGFloat?
        var captureX: CGFloat = 0
        override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
            var bounds = super.constrainBoundsRect(proposedBounds)
            if let captureOffset { bounds.origin = CGPoint(x: captureX, y: captureOffset) }
            return bounds
        }
    }

    /// FlowLayout wraps using the scroll view's visible width even when its
    /// document is wider. Under pressure, retain the board's natural columns
    /// explicitly so the camera and the scroll anchor share one geometry.
    /// Only intersecting rows supply attributes; native cell reuse is unchanged.
    @MainActor final class NaturalColumnsLayout: NSCollectionViewLayout {
        private var geometry: TrayWarehouseScrollGeometry?
        private var columnGap: CGFloat = 0
        private var contentSize: CGSize = .zero

        func configure(geometry: TrayWarehouseScrollGeometry, columnGap: CGFloat, contentSize: CGSize) {
            self.geometry = geometry
            self.columnGap = columnGap
            self.contentSize = contentSize
            invalidateLayout()
        }

        override func prepare() { super.prepare() }
        override var collectionViewContentSize: NSSize { contentSize }
        override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool { false }

        override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
            guard let geometry, indexPath.section == 0, indexPath.item < geometry.slots.count,
                  let collectionView, collectionView.numberOfSections > 0,
                  indexPath.item < collectionView.numberOfItems(inSection: 0) else { return nil }
            let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
            attributes.frame = CGRect(x: geometry.padding + CGFloat(indexPath.item % geometry.columns) * (geometry.cell.width + columnGap),
                y: geometry.rowTop(indexPath.item / geometry.columns), width: geometry.cell.width, height: geometry.size(at: indexPath.item).height)
            return attributes
        }

        override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
            guard let geometry, geometry.rowCount > 0, geometry.pitch > 0 else { return [] }
            func row(at y: CGFloat) -> Int {
                if y < geometry.rowTop(1) { return 0 }
                if y >= geometry.rowTop(geometry.rowCount - 1) { return geometry.rowCount - 1 }
                return 1 + Int(floor((y - geometry.rowTop(1)) / geometry.pitch))
            }
            let first = row(at: rect.minY), last = row(at: rect.maxY)
            guard first <= last else { return [] }
            return (first * geometry.columns..<min(geometry.slots.count, (last + 1) * geometry.columns)).compactMap { index in
                guard let attributes = layoutAttributesForItem(at: IndexPath(item: index, section: 0)),
                      attributes.frame.intersects(rect) else { return nil }
                return attributes
            }
        }
    }

    @MainActor final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
        weak var scroll: CaptureAwareScrollView?
        weak var module: TrayModule?
        var observers: [NSObjectProtocol] = []
        private var value: TrayWarehouseScroll?
        private var slots: [TrayContentSlot] = []
        private var geometry: TrayWarehouseScrollGeometry?
        private var builder: (TrayContentSlot, CGSize) -> AnyView = { _, _ in AnyView(EmptyView()) }
        private var unfolded = false
        private var updating = false
        private var wheelActive = false
        private var returningToLatest = false
        private var settleTimer: Timer?
        private var suspendedAnchor: TrayWarehouseAnchor?
        private var suspendedX: CGFloat?
        private var lastViewport = CGSize.zero
        private var lastColumnGap: CGFloat = 0

        func cancelScrollInteraction() { settleTimer?.invalidate(); settleTimer = nil; wheelActive = false }
        func startedLiveScroll() { wheelActive = true; unfold() }
        func willHandleWheel(_ event: NSEvent) {
            settleTimer?.invalidate(); settleTimer = nil
            let phase = event.momentumPhase.isEmpty ? event.phase : event.momentumPhase
            // A pause between momentum events is still part of the same native
            // gesture. Only its real end (or an unphased wheel) can settle.
            wheelActive = !phase.isEmpty && phase.intersection([.ended, .cancelled]).isEmpty
            if event.scrollingDeltaY != 0 {
                returningToLatest = event.scrollingDeltaY < 0
                // Natural downward movement reveals the older items above the
                // camera end. Both phased trackpads and ordinary wheels use it.
                if event.scrollingDeltaY > 0 { unfold() }
            }
        }
        func didHandleWheel(_ event: NSEvent, in scroll: CaptureAwareScrollView) {
            userScrolled(in: scroll)
            let completed: NSEvent.Phase = [.ended, .cancelled]
            if !event.momentumPhase.isEmpty {
                // Momentum .began/.changed is still native scrolling. Do not let
                // a quiet gap between inertial events fold the history early.
                if !event.momentumPhase.intersection(completed).isEmpty { scheduleSettle() }
            } else if !event.phase.isEmpty {
                if !event.phase.intersection(completed).isEmpty { scheduleSettle() }
            } else {
                // Ordinary mouse-wheel events have no phase; settle their burst
                // only after the native wheel stream becomes quiet.
                scheduleSettle()
            }
        }
        private func scheduleSettle() {
            settleTimer?.invalidate()
            guard !wheelActive else { settleTimer = nil; return }
            let timer = Timer(timeInterval: 0.18, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.settlePosition() }
            }
            settleTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        private func unfold() {
            guard !unfolded, let value, !value.captureActive, let scroll else { return }
            guard !value.slots.isEmpty, value.slots != [.camera] else { return }
            // A single-column board can scroll within its current images even
            // when there are no older records to unfold. Keep that native
            // position through resizing, remounting and capture cancellation.
            let viewportOverflow = geometry.map { $0.contentHeight > scroll.contentView.bounds.height + 0.5 } ?? false
            guard value.hasOverflow || viewportOverflow else { return }
            unfolded = true
            module?.recordScrollOffset(1, browsing: true)
            // The camera stays at the same end. The next native wheel event
            // moves into the immediately preceding row without a page switch.
            apply(value, in: scroll, anchor: nil, force: true)
        }
        private func settlePosition() {
            guard !wheelActive else { return }
            cancelScrollInteraction()
            guard let scroll, let value, !scroll.captureActive else { return }
            let distance = distanceFromLatest(in: scroll)
            if unfolded, returningToLatest, distance <= 0.5 {
                unfolded = false
                module?.warehouseScrollAnchor = nil
                module?.recordScrollOffset(0, browsing: false)
                apply(value, in: scroll, anchor: nil, force: true)
            }
            // Bounds notifications already retained the final native position.
            // Recording it via userScrolled here would schedule another timer
            // indefinitely while the user simply reads an older screenshot.
        }
        private func distanceFromLatest(in scroll: CaptureAwareScrollView) -> CGFloat {
            guard let geometry else { return 0 }
            return max(0, geometry.captureOffset(viewport: scroll.contentView.bounds.height) - scroll.contentView.bounds.minY)
        }
        func userScrolled(in scroll: CaptureAwareScrollView) {
            guard !updating, !scroll.captureActive, unfolded, let geometry, let module else { return }
            let distance = distanceFromLatest(in: scroll)
            module.warehouseScrollAnchor = geometry.anchor(at: max(0, scroll.contentView.bounds.minY))
            module.recordScrollOffset(distance, browsing: true)
            if !scroll.deliveringWheel && !wheelActive { scheduleSettle() }
        }

        func update(_ next: TrayWarehouseScroll, in scroll: CaptureAwareScrollView) {
            let changedModule = module !== next.module
            let enteringCapture = next.captureActive && !scroll.captureActive
            let leavingCapture = !next.captureActive && scroll.captureActive
            var horizontalOffset = scroll.contentView.bounds.minX
            if changedModule {
                unfolded = next.module.browsingWarehouse || next.module.warehouseScrollAnchor != nil
                suspendedAnchor = nil
                suspendedX = nil
            }
            var anchor = next.module.warehouseScrollAnchor
            if (next.slots.isEmpty || next.slots == [.camera]),
               unfolded || anchor != nil || suspendedAnchor != nil {
                // Disconnecting or deleting the final image resets the board.
                // In particular, a cancelled capture must not revive its saved
                // browsing state after the underlying collection was cleared.
                unfolded = false
                suspendedAnchor = nil
                next.module.warehouseScrollAnchor = nil
                next.module.recordScrollOffset(0, browsing: false)
                anchor = nil
            }
            if enteringCapture {
                suspendedAnchor = anchor
                suspendedX = horizontalOffset
                unfolded = false
                next.module.recordScrollOffset(0, browsing: false)
                anchor = nil
                cancelScrollInteraction()
            } else if leavingCapture {
                if let saved = suspendedAnchor {
                    unfolded = true
                    anchor = saved
                    next.module.recordScrollOffset(1, browsing: true)
                }
                suspendedAnchor = nil
                horizontalOffset = suspendedX ?? horizontalOffset
                suspendedX = nil
            }
            // A real live origin wins over a delayed height-only SwiftUI update.
            // Retain the image itself when an insertion moved it to column two.
            // Capture cancellation restores the suspended position, not the camera.
            if unfolded, slots == next.slots, let geometry, !enteringCapture, !leavingCapture, !changedModule,
               geometry.offset(for: anchor).map({ abs($0 - scroll.contentView.bounds.minY) > 0.001 }) ?? true {
                anchor = geometry.anchor(at: max(0, scroll.contentView.bounds.minY))
            }
            module = next.module
            value = next
            scroll.coordinator = self
            scroll.captureActive = next.captureActive
            scroll.hasVerticalScroller = false
            builder = { slot, size in AnyView(next.content(slot, size)
                .environment(\.accessibilityEnabled, next.accessibilityEnabled)
                .environment(\.colorScheme, next.colorScheme).id(slot)) }
            apply(next, in: scroll, anchor: anchor, force: changedModule || enteringCapture || leavingCapture,
                  horizontalOffset: horizontalOffset)
        }

        private func apply(_ value: TrayWarehouseScroll, in scroll: CaptureAwareScrollView,
                           anchor: TrayWarehouseAnchor?, force: Bool, horizontalOffset requestedX: CGFloat? = nil) {
            guard let collection = scroll.documentView as? NSCollectionView else { return }
            updating = true
            defer { updating = false }
            let projected = unfolded || !value.hasOverflow ? value.slots
                : value.module.latestSlots.filter(value.slots.contains)
            let next = TrayWarehouseScrollGeometry(slots: projected, cell: value.cell, gap: value.rowGap,
                padding: value.padding, compactEntryHeight: unfolded ? nil : value.compactEntryHeight,
                columns: max(1, value.columns))
            let documentWidth = max(value.viewport.width, 2 * value.padding + CGFloat(next.columns) * value.cell.width
                + CGFloat(next.columns - 1) * value.columnGap)
            let height = next.documentHeight(viewport: value.viewport.height, hasOverflow: value.hasOverflow)
            let needsNaturalColumns = documentWidth > value.viewport.width + 0.5
            let layoutReplaced = needsNaturalColumns
                ? !(collection.collectionViewLayout is NaturalColumnsLayout)
                : !(collection.collectionViewLayout is NSCollectionViewFlowLayout)
            let changed = slots != projected
            let layoutChanged = force || changed || layoutReplaced || lastViewport != value.viewport || lastColumnGap != value.columnGap
                || geometry.map { $0.cell != next.cell || $0.gap != next.gap || $0.padding != next.padding
                    || $0.compactEntryHeight != next.compactEntryHeight || $0.columns != next.columns } != false
            (scroll.contentView as? CaptureAwareClipView)?.captureOffset = nil
            let oldSlots = slots
            var retained = anchor
            if let saved = retained, !projected.contains(saved.slot), let old = oldSlots.firstIndex(of: saved.slot) {
                let neighbours = Array(oldSlots.dropFirst(old + 1)) + Array(oldSlots.prefix(old).reversed())
                retained = neighbours.first(where: projected.contains).map {
                    .init(slot: $0, offsetWithinRow: saved.offsetWithinRow)
                }
            }
            slots = projected
            geometry = next
            if layoutChanged {
                (scroll.contentView as? CaptureAwareClipView)?.captureOffset = nil
                // Native FlowLayout wraps at the visible width. A pressured
                // viewport needs the explicit natural-column document from Beta.
                let layout: NSCollectionViewLayout
                if needsNaturalColumns {
                    let natural = collection.collectionViewLayout as? NaturalColumnsLayout ?? NaturalColumnsLayout()
                    natural.configure(geometry: next, columnGap: value.columnGap,
                                      contentSize: CGSize(width: documentWidth, height: height))
                    layout = natural
                } else {
                    let flow = collection.collectionViewLayout as? NSCollectionViewFlowLayout ?? NSCollectionViewFlowLayout()
                    flow.itemSize = value.cell
                    flow.minimumInteritemSpacing = value.columnGap
                    flow.minimumLineSpacing = value.rowGap
                    flow.sectionInset = NSEdgeInsets(top: value.padding, left: value.padding,
                        bottom: value.padding + max(0, height - next.contentHeight), right: value.padding)
                    layout = flow
                }
                if layoutReplaced { collection.collectionViewLayout = layout }
                scroll.frame.size = value.viewport
                let maximumX = max(0, documentWidth - value.viewport.width)
                var horizontalOffset = requestedX ?? scroll.contentView.bounds.minX
                if value.captureActive, let camera = projected.firstIndex(of: .camera) {
                    let x = CGFloat(camera % next.columns) * (value.cell.width + value.columnGap)
                    horizontalOffset = min(x, max(horizontalOffset,
                        x + value.cell.width + 2 * value.padding - value.viewport.width))
                }
                horizontalOffset = min(max(0, horizontalOffset), maximumX)
                scroll.hasHorizontalScroller = maximumX > 0.5 && !value.captureActive
                collection.frame = CGRect(origin: .zero, size: CGSize(width: documentWidth, height: height))
                if changed {
                    let previous = Set(oldSlots)
                    if !force, !oldSlots.isEmpty, projected.filter(previous.contains) == oldSlots {
                        // A new screenshot extends the same historical sequence.
                        // Reloading every item dismantles an unchanged thumbnail
                        // under a held mouse-down or a still-preparing drag.
                        let inserted = Set(projected.enumerated().compactMap { index, slot in
                            previous.contains(slot) ? nil : IndexPath(item: index, section: 0)
                        })
                        NSAnimationContext.runAnimationGroup { context in
                            context.duration = 0
                            context.allowsImplicitAnimation = false
                            collection.insertItems(at: inserted)
                        }
                    } else { collection.reloadData() }
                }
                layout.invalidateLayout()
                collection.layoutSubtreeIfNeeded()
                let wanted = unfolded ? (next.offset(for: retained) ?? next.captureOffset(viewport: value.viewport.height))
                    : next.captureOffset(viewport: value.viewport.height)
                let offset = min(max(0, wanted), max(0, height - value.viewport.height))
                if let clip = scroll.contentView as? CaptureAwareClipView {
                    clip.captureX = horizontalOffset
                    clip.captureOffset = value.captureActive ? offset : nil
                }
                if abs(scroll.contentView.bounds.minY - offset) > 0.001 ||
                    abs(scroll.contentView.bounds.minX - horizontalOffset) > 0.001 {
                    scroll.contentView.scroll(to: CGPoint(x: horizontalOffset, y: offset))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                if unfolded {
                    value.module.warehouseScrollAnchor = next.offset(for: retained).map({ abs($0 - offset) <= 0.5 }) == true
                        ? retained : next.anchor(at: offset)
                }
                lastViewport = value.viewport
                lastColumnGap = value.columnGap
            }
            // A no-op redraw updates mode/cancel/feedback without touching the
            // clip origin, native momentum, or the collection's item identities.
            for index in collection.indexPathsForVisibleItems() where index.item < slots.count {
                (collection.item(at: index) as? WarehouseItem)?.configure(builder(slots[index.item], next.size(at: index.item)))
            }
            if value.captureActive, let clip = scroll.contentView as? CaptureAwareClipView {
                clip.captureX = scroll.contentView.bounds.minX
                clip.captureOffset = scroll.contentView.bounds.minY
            }
        }

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { slots.count }
        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: WarehouseItem.identifier, for: indexPath)
            if let item = item as? WarehouseItem, indexPath.item < slots.count, let geometry {
                item.representedObject = String(describing: slots[indexPath.item])
                item.configure(builder(slots[indexPath.item], geometry.size(at: indexPath.item)))
            }
            return item
        }
        func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout,
                            sizeForItemAt indexPath: IndexPath) -> NSSize { geometry?.size(at: indexPath.item) ?? .zero }
    }
    @MainActor final class WarehouseHostingView: NSHostingView<AnyView> {
        override var needsPanelToBecomeKey: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    @MainActor final class WarehouseItem: NSCollectionViewItem {
        static let identifier = NSUserInterfaceItemIdentifier("NearpaneWarehouseCell")
        private var host: NSHostingView<AnyView>!
        override func loadView() { host = WarehouseHostingView(rootView: AnyView(EmptyView())); view = host }
        func configure(_ content: AnyView) { _ = view; host.rootView = content }
        override func prepareForReuse() { super.prepareForReuse(); host?.rootView = AnyView(EmptyView()) }
    }
}
