import AppKit
import SwiftUI

/// A real image and its position in the native viewport, never a page number.
struct TrayWarehouseAnchor: Equatable {
    let slot: TrayContentSlot
    let offsetWithinRow: CGFloat
    var column: Int = 0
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
        let start = row * columnCount
        guard let item = slots[start...].prefix(columnCount).first(where: { $0 != .spacer }) else { return nil }
        return .init(slot: item, offsetWithinRow: offset - rowTop(row),
                     column: slots[start] == .spacer ? 1 : 0)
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
        // An empty collection has no image cell for VoiceOver to discover.
        // Give the actual viewport a stable identity even before the first capture.
        scroll.identifier = NSUserInterfaceItemIdentifier("nearpane-screenshot-scroll")
        scroll.setAccessibilityIdentifier("nearpane-screenshot-scroll")
        scroll.setAccessibilityLabel("截图板")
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

        // Keep the same native scroll path for trackpads and pointers. A
        // retained collection with no current shots must still be discoverable.
        private final class HistoryButton: NSButton {
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        }
        private(set) lazy var historyButton: NSButton = {
            let button = HistoryButton(frame: .zero)
            let title = "查看截图历史"
            button.identifier = .init("tray-reveal-history")
            button.setAccessibilityIdentifier("tray-reveal-history")
            button.setAccessibilityLabel(title)
            button.toolTip = title
            button.title = "截图历史"
            button.font = .systemFont(ofSize: 12.5, weight: .medium)
            button.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
            button.imagePosition = .imageOnly
            button.bezelStyle = .accessoryBarAction
            button.showsBorderOnlyWhileMouseInside = true
            button.contentTintColor = .secondaryLabelColor
            button.target = self
            button.action = #selector(revealHistory)
            button.isHidden = true
            return button
        }()
        func setHistoryAvailable(_ available: Bool) {
            // AppKit can still expose hidden scroll view children through AXChildren.
            guard available else {
                historyButton.isHidden = true
                if historyButton.superview != nil { historyButton.removeFromSuperview() }
                return
            }
            if historyButton.superview == nil { addSubview(historyButton) }
            historyButton.isHidden = false
            positionHistoryButton()
        }
        private func positionHistoryButton() {
            let labeled = bounds.width >= 116
            let height = min(38, bounds.height)
            let width = min(labeled ? 104 : 44, bounds.width)
            let position: NSControl.ImagePosition = labeled ? .imageLeading : .imageOnly
            if historyButton.imagePosition != position { historyButton.imagePosition = position }
            historyButton.frame = NSRect(x: floor(bounds.midX - width / 2), y: floor(bounds.midY - height / 2),
                                         width: width, height: height)
        }
        override func layout() {
            super.layout()
            if !historyButton.isHidden, historyButton.superview != nil { positionHistoryButton() }
        }
        @objc private func revealHistory() {
            guard !historyButton.isHidden, !captureActive else { return }
            coordinator?.revealHistory()
        }
        override var scrollerStyle: NSScroller.Style {
            get { super.scrollerStyle }
            set { super.scrollerStyle = .overlay }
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
        override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
            var bounds = super.constrainBoundsRect(proposedBounds)
            if let captureOffset { bounds.origin = CGPoint(x: 0, y: captureOffset) }
            return bounds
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
        private var leadingSpace: Bool?
        private var updating = false
        private var wheelActive = false
        private var returningToLatest = false
        private var settleTimer: Timer?
        private var suspendedAnchor: TrayWarehouseAnchor?
        private var lastViewport = CGSize.zero
        private var lastColumnGap: CGFloat = 0
        private var pendingProjection = false
        private var registeringNativeDrag = false

        /// AppKit can request layout during drag admission. Keep the existing
        /// native source cell until registration returns, not until the drop.
        func registerNativeDrag(_ register: () -> Void) {
            let wasRegistering = registeringNativeDrag
            registeringNativeDrag = true
            defer {
                registeringNativeDrag = wasRegistering
                if !wasRegistering { pressEnded() }
            }
            register()
        }

        func pressEnded() {
            guard pendingProjection else { return }
            // Never dismantle the source inside mouseUp or between admission
            // and beginDraggingSession. Coalesce arrivals to the newest value.
            DispatchQueue.main.async { [weak self] in
                guard let self, pendingProjection, let value, let scroll else { return }
                update(value, in: scroll)
            }
        }

        func cancelScrollInteraction() { settleTimer?.invalidate(); settleTimer = nil; wheelActive = false }
        func startedLiveScroll() { wheelActive = true; unfold() }
        func endedLiveScroll() { scheduleSettle() }

        func willHandleWheel(_ event: NSEvent) {
            settleTimer?.invalidate(); settleTimer = nil
            if event.scrollingDeltaY != 0 {
                wheelActive = true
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
            let timer = Timer(timeInterval: 0.18, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.settlePosition() }
            }
            settleTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        func revealHistory() {
            // Only an inline camera needs an immobilized viewport. The
            // selector owns the live cancel key on the image-only board,
            // so its history remains just as reachable by click as by wheel.
            guard let value, !value.captureActive, value.module.hasCompactLatestRow else { return }
            cancelScrollInteraction()
            returningToLatest = false
            unfold()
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
            cancelScrollInteraction()
            guard let scroll, let value, !scroll.captureActive else { return }
            let distance = distanceFromLatest(in: scroll)
            if unfolded, returningToLatest, distance <= 0.5 {
                unfolded = false
                module?.warehouseScrollAnchor = nil
                module?.recordScrollOffset(0, browsing: false)
                apply(value, in: scroll, anchor: nil, force: true)
            }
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
            // The last wheel event can precede the last native animation frame.
            // Once the input stream has ended, wait for quiet bounds movement
            // too. Do not start settling during an active touch or inertia.
            if !scroll.deliveringWheel && (settleTimer != nil || !wheelActive) { scheduleSettle() }
        }

        func update(_ next: TrayWarehouseScroll, in scroll: CaptureAwareScrollView) {
            let changedModule = module !== next.module
            let enteringCapture = next.captureActive && !scroll.captureActive
            let leavingCapture = !next.captureActive && scroll.captureActive
            if changedModule {
                leadingSpace = nil
                unfolded = next.module.browsingWarehouse || next.module.warehouseScrollAnchor != nil
                suspendedAnchor = nil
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
                unfolded = false
                next.module.recordScrollOffset(0, browsing: false)
                anchor = nil
                cancelScrollInteraction()
            } else if leavingCapture, let saved = suspendedAnchor {
                unfolded = true
                anchor = saved
                suspendedAnchor = nil
                next.module.recordScrollOffset(1, browsing: true)
            }
            // A real live origin wins over a delayed height-only SwiftUI update.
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
            apply(next, in: scroll, anchor: anchor, force: changedModule || enteringCapture || leavingCapture)
        }

        private func apply(_ value: TrayWarehouseScroll, in scroll: CaptureAwareScrollView,
                           anchor: TrayWarehouseAnchor?, force: Bool) {
            if registeringNativeDrag {
                pendingProjection = true
                return
            }
            guard let collection = scroll.documentView as? NSCollectionView,
                  let layout = collection.collectionViewLayout as? NSCollectionViewFlowLayout else { return }
            updating = true
            defer { updating = false }
            var projected = unfolded || !value.hasOverflow ? value.slots
                : value.module.latestSlots.filter(value.slots.contains)
            // Reveal the fifth image above the same two-by-two grid. An odd
            // number of preceding images otherwise swaps all four columns on
            // the first wheel event. Keep this alignment throughout the gesture
            // so arrivals can still be inserted without recycling a held cell.
            if !unfolded || value.columns != 2 || projected.contains(.camera) {
                leadingSpace = nil
            } else {
                // An older delayed import, remount or return from capture
                // can flip the parity of the rows before the visible anchor.
                // Keep the real image in its column, not just at the same y.
                if let anchor, let index = projected.firstIndex(of: anchor.slot) {
                    leadingSpace = index % 2 != anchor.column
                } else if leadingSpace == nil {
                    let latest = value.module.latestImageSlots
                    leadingSpace = !latest.isEmpty && projected.suffix(latest.count).elementsEqual(latest)
                        && (projected.count - latest.count) % 2 == 1
                }
                if leadingSpace == true && !projected.isEmpty { projected.insert(.spacer, at: 0) }
            }
            let next = TrayWarehouseScrollGeometry(slots: projected, cell: value.cell, gap: value.rowGap,
                padding: value.padding, compactEntryHeight: unfolded ? nil : value.compactEntryHeight,
                columns: value.columns)
            let changed = slots != projected
            pendingProjection = false
            // Appending in history already uses insertItems, preserving the
            // source and exposing the arrival without waiting for mouse-up.
            let extendsHistory = unfolded && !force && projected.starts(with: slots)
            if changed, !extendsHistory,
               let hit = value.module.pressedThumbnail, hit.enclosingScrollView === scroll,
               hit.hasLivePress, let row = hit.row, slots.contains(.shot(row.id)),
               value.slots.contains(.shot(row.id)),
               let current = value.module.displayedRow(row.id),
               current.image == row.image, current.visibilityRevision == row.visibilityRevision {
                // A folded [A B C D] becomes [B C D E]. Both a departing A
                // and a retained B would be recycled by reloadData. Keep just
                // this collection still; storage and the other panels stay live.
                pendingProjection = true
                return
            }
            scroll.setHistoryAvailable(!unfolded && projected.isEmpty && value.hasOverflow
                && !value.captureActive && !value.slots.isEmpty)
            let layoutChanged = force || changed || lastViewport != value.viewport || lastColumnGap != value.columnGap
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
            // The first native wheel movement can precede the taller SwiftUI
            // viewport. If the old top anchor would clamp to the newest end,
            // carry the actual distance scrolled instead of losing that input.
            // An anchor that still fits (or a changed collection) keeps its row.
            if unfolded, !force, !changed, value.viewport.height > lastViewport.height,
               let geometry, geometry.columns == next.columns,
               let top = next.offset(for: retained) {
                let end = next.captureOffset(viewport: value.viewport.height)
                if top >= end {
                    retained = next.anchor(at: max(0, end - distanceFromLatest(in: scroll)))
                }
            }
            slots = projected
            geometry = next
            if layoutChanged {
                layout.itemSize = value.cell
                layout.minimumInteritemSpacing = value.columnGap
                layout.minimumLineSpacing = value.rowGap
                layout.sectionInset = NSEdgeInsets(top: value.padding, left: value.padding,
                                                    bottom: value.padding, right: value.padding)
                scroll.frame.size = value.viewport
                let height = next.documentHeight(viewport: value.viewport.height, hasOverflow: value.hasOverflow)
                collection.frame = CGRect(origin: .zero, size: CGSize(width: value.viewport.width, height: height))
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
                    } else if !force, !unfolded, oldSlots.count == projected.count,
                              oldSlots.contains(where: projected.contains),
                              projected.filter(previous.contains) == oldSlots.filter(projected.contains) {
                        // Rolling recent shots off the front changes indices,
                        // not the identity of the surviving thumbnails. Keep
                        // their native views/decoded images mounted through a
                        // single no-animation collection update.
                        let retained = Set(projected)
                        let deleted = Set(oldSlots.enumerated().compactMap { index, slot in
                            retained.contains(slot) ? nil : IndexPath(item: index, section: 0)
                        })
                        let inserted = Set(projected.enumerated().compactMap { index, slot in
                            previous.contains(slot) ? nil : IndexPath(item: index, section: 0)
                        })
                        NSAnimationContext.runAnimationGroup { context in
                            context.duration = 0
                            context.allowsImplicitAnimation = false
                            collection.performBatchUpdates({
                                collection.deleteItems(at: deleted)
                                collection.insertItems(at: inserted)
                            }, completionHandler: nil)
                        }
                    } else { collection.reloadData() }
                }
                layout.invalidateLayout()
                collection.layoutSubtreeIfNeeded()
                let wanted = unfolded ? (next.offset(for: retained) ?? next.captureOffset(viewport: value.viewport.height))
                    : next.captureOffset(viewport: value.viewport.height)
                let offset = min(max(0, wanted), max(0, height - value.viewport.height))
                if abs(scroll.contentView.bounds.minY - offset) > 0.001 {
                    scroll.contentView.scroll(to: CGPoint(x: 0, y: offset))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                if value.captureActive { (scroll.contentView as? CaptureAwareClipView)?.captureOffset = offset }
                if unfolded { value.module.warehouseScrollAnchor = next.anchor(at: offset) }
                lastViewport = value.viewport
                lastColumnGap = value.columnGap
            }
            // A no-op redraw updates mode/cancel/feedback without touching the
            // clip origin, native momentum, or the collection's item identities.
            for index in collection.indexPathsForVisibleItems() where index.item < slots.count {
                (collection.item(at: index) as? WarehouseItem)?.configure(builder(slots[index.item], next.size(at: index.item)))
            }
            if value.captureActive {
                (scroll.contentView as? CaptureAwareClipView)?.captureOffset = scroll.contentView.bounds.minY
            }
        }

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { slots.count }
        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: WarehouseItem.identifier, for: indexPath)
            if let item = item as? WarehouseItem, indexPath.item < slots.count, let geometry {
                let slot = slots[indexPath.item]
                item.representedObject = slot == .spacer ? nil : String(describing: slot)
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
