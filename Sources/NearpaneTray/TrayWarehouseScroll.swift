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
    var compactEntryHeight: CGFloat? = nil
    var pitch: CGFloat { cell.height + gap }
    var rowCount: Int { (slots.count + 1) / 2 }
    var firstRowHeight: CGFloat { compactEntryHeight ?? cell.height }
    func rowTop(_ index: Int) -> CGFloat {
        padding + (index == 0 ? 0 : firstRowHeight + gap + CGFloat(index - 1) * pitch)
    }
    func size(at index: Int) -> CGSize {
        CGSize(width: cell.width, height: index < 2 ? firstRowHeight : cell.height)
    }
    var contentHeight: CGFloat {
        guard rowCount > 0 else { return 2 * padding }
        return rowTop(rowCount - 1) + (rowCount == 1 ? firstRowHeight : cell.height) + padding
    }
    func documentHeight(viewport: CGFloat, hasOverflow: Bool) -> CGFloat {
        // The final history row may align with the top inset. This is essential
        // when one old screenshot expands an otherwise empty 52pt board: a
        // taller viewport must not clamp it to zero and immediately collapse it.
        let lastRowAlignment = hasOverflow && rowCount > 1 ? rowTop(rowCount - 1) - padding + viewport : viewport
        return max(contentHeight, viewport, lastRowAlignment)
    }
    func captureOffset(viewport: CGFloat) -> CGFloat {
        guard let index = slots.firstIndex(of: .camera) else { return 0 }
        return max(0, rowTop(index / 2) + size(at: index).height + padding - viewport)
    }
    func anchor(at offset: CGFloat) -> TrayWarehouseAnchor? {
        guard offset > 0.5, pitch > 0, !slots.isEmpty else { return nil }
        let afterFirst = offset - padding - firstRowHeight - gap
        var row = min(rowCount - 1, afterFirst < 0 ? 0 : 1 + Int(floor(afterFirst / pitch)))
        // In a row gap the preceding image is already offscreen. Anchor the
        // first visible row instead, retaining its small negative inset so a
        // promoted/returning image above it cannot pull the viewport elsewhere.
        if row + 1 < rowCount, offset >= rowTop(row) + size(at: row * 2).height { row += 1 }
        let index = row * 2
        let chosen = slots[index] == .spacer && index + 1 < slots.count ? index + 1 : index
        return .init(slot: slots[chosen], offsetWithinRow: offset - rowTop(row))
    }
    func offset(for anchor: TrayWarehouseAnchor?) -> CGFloat? {
        guard let anchor, let index = slots.firstIndex(of: anchor.slot) else { return nil }
        return max(0, rowTop(index / 2) + anchor.offsetWithinRow)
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
    let compactEntryHeight: CGFloat?
    let hasOverflow: Bool
    let captureActive: Bool
    let content: (TrayContentSlot, CGSize) -> AnyView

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
        context.coordinator.scroll = scroll
        let coordinator = context.coordinator
        for name in [NSScrollView.willStartLiveScrollNotification, NSScrollView.didLiveScrollNotification,
                     NSScrollView.didEndLiveScrollNotification] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: scroll, queue: .main) { [weak coordinator] note in
                let name = note.name
                MainActor.assumeIsolated {
                    guard let coordinator, let scroll = coordinator.scroll else { return }
                    switch name {
                    case NSScrollView.willStartLiveScrollNotification: coordinator.startedLiveScroll()
                    case NSScrollView.didEndLiveScrollNotification: coordinator.endedLiveScroll()
                    default: coordinator.userScrolled(in: scroll)
                    }
                }
            }
            coordinator.observers.append(observer)
        }
        return scroll
    }
    func updateNSView(_ scroll: CaptureAwareScrollView, context: Context) { context.coordinator.update(self, in: scroll) }
    static func dismantleNSView(_ scroll: CaptureAwareScrollView, coordinator: Coordinator) {
        for observer in coordinator.observers { NotificationCenter.default.removeObserver(observer) }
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
        // AppKit can replace an explicitly selected overlay style when input
        // devices or the system scroll-bar preference change. A legacy gutter
        // steals 17pt and wraps these two normal-size columns into one, hiding
        // the file entry in the compact row. Keep this board's indicator over
        // its content; wheel, trackpad and native scrollbar access remain intact.
        override var scrollerStyle: NSScroller.Style {
            get { super.scrollerStyle }
            set { super.scrollerStyle = .overlay }
        }
        override func scrollWheel(with event: NSEvent) {
            // The same visible cancel cover must remain reachable throughout a shot.
            guard !captureActive else { return }
            deliveringWheel = true
            defer { deliveringWheel = false }
            if event.momentumPhase.isEmpty && (event.phase == .mayBegin ||
                (event.scrollingDeltaY == 0 && (event.phase == .began || event.phase.isEmpty))) {
                super.scrollWheel(with: event)
                return
            }
            coordinator?.willHandleWheel(event)
            super.scrollWheel(with: event)
            coordinator?.didHandleWheel(event, in: self)
        }
    }
    final class CaptureAwareClipView: NSClipView {
        var captureOffset: CGFloat?
        var captureX: CGFloat = 0
        override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
            var constrained = super.constrainBoundsRect(proposedBounds)
            if let captureOffset { constrained.origin = CGPoint(x: captureX, y: captureOffset) }
            return constrained
        }
    }

    /// FlowLayout wraps using the scroll view's visible width even when its
    /// document is wider. Under horizontal pressure, retain the board's two
    /// columns explicitly so the camera and the scroll anchor share one geometry.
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
            attributes.frame = CGRect(x: geometry.padding + CGFloat(indexPath.item % 2) * (geometry.cell.width + columnGap),
                y: geometry.rowTop(indexPath.item / 2), width: geometry.cell.width, height: geometry.size(at: indexPath.item).height)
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
            return (first * 2..<min(geometry.slots.count, (last + 1) * 2)).compactMap { index in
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
        private var wheelActive = false
        private var liveScrollerActive = false
        private var wheelTowardHistory = false
        private var unphasedWheel = false
        private var resizedUnphasedViewport = false
        private var settleTimer: Timer?
        private var interacting: Bool { wheelActive || liveScrollerActive }
        private(set) var updating = false
        private var updateGeneration: UInt64 = 0
        private var slots: [TrayContentSlot] = []
        private var geometry: TrayWarehouseScrollGeometry?
        private var builder: (TrayContentSlot, CGSize) -> AnyView = { _, _ in AnyView(EmptyView()) }
        private var suspendedAnchor: TrayWarehouseAnchor?
        private var suspendedX: CGFloat?
        private var documentHeight: CGFloat?
        private var lastColumnGap: CGFloat?
        private var hasOverflow: Bool?

        func willHandleWheel(_ event: NSEvent) {
            if !wheelActive { wheelTowardHistory = false }
            if !event.phase.isEmpty && event.momentumPhase.isEmpty { cancelSettle() }
            wheelActive = true
            unphasedWheel = event.phase.isEmpty && event.momentumPhase.isEmpty
            if !unphasedWheel { resizedUnphasedViewport = false }
            // In the flipped collection AppKit's effective negative delta moves toward
            // older rows. Only use intent to reject elastic rebound at the latest edge.
            // AppKit alone applies movement, system direction and momentum.
            if event.scrollingDeltaY != 0 { wheelTowardHistory = event.scrollingDeltaY < 0 }
        }

        func didHandleWheel(_ event: NSEvent, in scroll: CaptureAwareScrollView) {
            userScrolled(in: scroll)
            let phase = event.momentumPhase.isEmpty ? event.phase : event.momentumPhase
            if phase.isEmpty || !phase.intersection([.ended, .cancelled]).isEmpty {
                // A finger-up can precede the first momentum sample; unphased wheels
                // need the same short quiet interval to group adjacent events.
                scheduleSettle()
            } else if !event.momentumPhase.isEmpty {
                // Inertia has no finger on the surface. Recover even if the last
                // momentum event is delivered elsewhere. New samples extend one timer.
                scheduleSettle(after: 0.25)
            } else {
                // Never time out a finger held still between phases.
                cancelSettle()
            }
        }

        func startedLiveScroll() {
            // Wheel tracking is already bracketed by scrollWheel, including mayBegin.
            guard scroll?.deliveringWheel != true else { return }
            cancelScrollInteraction()
            liveScrollerActive = true
        }

        func endedLiveScroll() {
            guard interacting else { return }
            scheduleSettle()
        }

        private func cancelSettle() {
            settleTimer?.invalidate()
            settleTimer = nil
        }

        func cancelScrollInteraction() {
            cancelSettle()
            wheelActive = false
            liveScrollerActive = false
            wheelTowardHistory = false
            unphasedWheel = false
            resizedUnphasedViewport = false
        }

        private func scheduleSettle(after delay: TimeInterval = 0.12) {
            let deadline = Date(timeIntervalSinceNow: delay)
            if let settleTimer {
                settleTimer.fireDate = deadline
                return
            }
            let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.settlePosition() }
            }
            settleTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        private func settlePosition() {
            let recoverResizedRange = resizedUnphasedViewport
            cancelScrollInteraction()
            guard let scroll, let module, !scroll.captureActive else { return }
            // A rebound that never entered history must not open the empty row.
            let offset = documentOffset(in: scroll)
            // A legacy wheel has no ended phase for AppKit to finish a deferred
            // resize adjustment. Once this burst is quiet, recover only an origin
            // outside the new document range. Ordinary motion and phased rebound
            // remain native; this is never a per-event scroll-position rewrite.
            if recoverResizedRange, abs(scroll.contentView.bounds.minY - offset) > 0.5 {
                scroll.contentView.scroll(to: CGPoint(x: scroll.contentView.bounds.minX, y: offset))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            let browsing = module.browsingWarehouse && offset > 0.5
            if !browsing {
                module.warehouseScrollAnchor = nil
            } else if let geometry {
                // An arrival can move the retained image to the other column in this row.
                let retained = geometry.offset(for: module.warehouseScrollAnchor)
                if retained.map({ abs($0 - offset) > 0.5 }) ?? true {
                    module.warehouseScrollAnchor = geometry.anchor(at: offset)
                }
            }
            module.recordScrollOffset(offset, browsing: browsing)
        }

        private func documentOffset(in scroll: CaptureAwareScrollView) -> CGFloat {
            let viewport = scroll.contentView.bounds
            let maximum = max(0, (documentHeight ?? 0) - viewport.height)
            return min(max(0, viewport.minY), maximum)
        }

        func userScrolled(in scroll: CaptureAwareScrollView) {
            guard !updating, !scroll.captureActive, let geometry, let module else { return }
            updateGeneration &+= 1 // A pending layout completion cannot rewind newer user input.
            let offset = documentOffset(in: scroll)
            let awayFromLatest = offset > 0.5
            var browsing = awayFromLatest
            if interacting {
                if module.browsingWarehouse {
                    browsing = true
                } else if geometry.compactEntryHeight != nil {
                    // The compact first row contains entry controls. Historical content
                    // begins in the next row; padding and elastic displacement are not a visit.
                    let firstHistoryTop = geometry.rowTop(1)
                    browsing = hasOverflow == true && awayFromLatest &&
                        firstHistoryTop < offset + scroll.contentView.bounds.height - 0.5 &&
                        (!wheelActive || wheelTowardHistory)
                }
            }
            module.warehouseScrollAnchor = browsing ? geometry.anchor(at: offset) : nil
            module.recordScrollOffset(offset, browsing: browsing)
        }

        func update(_ value: TrayWarehouseScroll, in scroll: CaptureAwareScrollView) {
            guard let collection = scroll.documentView as? NSCollectionView else { return }
            updating = true
            defer { updating = false }

            scroll.coordinator = self
            let moduleChanged = module !== value.module
            if moduleChanged { suspendedAnchor = nil; suspendedX = nil }
            let oldOffset = scroll.contentView.bounds.minY
            var horizontalOffset = scroll.contentView.bounds.minX
            let previousGeometry = geometry
            let next = TrayWarehouseScrollGeometry(slots: value.slots, cell: value.cell, gap: value.rowGap,
                padding: value.padding, compactEntryHeight: value.compactEntryHeight)
            let documentWidth = max(value.viewport.width, 2 * value.padding + 2 * value.cell.width + value.columnGap)
            let height = next.documentHeight(viewport: value.viewport.height, hasOverflow: value.hasOverflow)
            let needsNaturalColumns = documentWidth > value.viewport.width + 0.5
            let layoutReplaced = needsNaturalColumns
                ? !(collection.collectionViewLayout is NaturalColumnsLayout)
                : !(collection.collectionViewLayout is NSCollectionViewFlowLayout)
            let slotsChanged = slots != value.slots
            let columnGapChanged = lastColumnGap != value.columnGap
            let geometryChanged = (previousGeometry.map {
                $0.cell != next.cell || $0.gap != next.gap || $0.padding != next.padding ||
                $0.compactEntryHeight != next.compactEntryHeight
            } ?? true) || columnGapChanged
            let viewportChanged = scroll.frame.size != value.viewport
            let captureTransition = scroll.captureActive != value.captureActive
            let overflowChanged = hasOverflow != value.hasOverflow

            // Only native user input chooses a new anchor. Re-deriving it from
            // a row after an insertion would replace an image in column two
            // with its new row mate. A hidden surface shares this same anchor.
            var anchor = value.module.warehouseScrollAnchor
            let endedCapture = !value.captureActive && scroll.captureActive
            if value.captureActive && !scroll.captureActive {
                suspendedAnchor = value.module.warehouseScrollAnchor
                suspendedX = horizontalOffset
            }
            if endedCapture {
                anchor = suspendedAnchor
                suspendedAnchor = nil
                horizontalOffset = suspendedX ?? horizontalOffset
                suspendedX = nil
            }

            // If an explicitly deleted item was the anchor, retain the nearest
            // surviving neighbour instead of jumping to the camera/latest end.
            if let saved = anchor, !value.slots.contains(saved.slot), let old = slots.firstIndex(of: saved.slot) {
                let neighbours = Array(slots.dropFirst(old + 1)) + Array(slots.prefix(old).reversed())
                anchor = neighbours.first(where: value.slots.contains).map {
                    .init(slot: $0, offsetWithinRow: saved.offsetWithinRow)
                }
            }
            // A height change between native scroll samples can arrive after
            // the clip has moved but before the next stored anchor. With the
            // same rows and geometry, the live clip is the user's position.
            let viewportOnly = viewportChanged && !slotsChanged && !geometryChanged && !moduleChanged &&
                !overflowChanged && !captureTransition && !value.captureActive
            if viewportOnly && interacting && unphasedWheel { resizedUnphasedViewport = true }
            if viewportOnly, !interacting, let previousGeometry, let saved = anchor,
               let savedOffset = previousGeometry.offset(for: saved), abs(savedOffset - oldOffset) > 0.5 {
                anchor = previousGeometry.anchor(at: oldOffset)
            }
            if !value.captureActive { value.module.warehouseScrollAnchor = anchor }

            let layoutChanged = slotsChanged || geometryChanged || viewportChanged || moduleChanged || overflowChanged || layoutReplaced
            let restoreOffset = (layoutChanged || captureTransition) && !(viewportOnly && interacting)
            if layoutChanged || captureTransition { updateGeneration &+= 1 }
            let generation = updateGeneration
            builder = { slot, size in AnyView(value.content(slot, size)
                .environment(\.accessibilityEnabled, value.accessibilityEnabled)
                .environment(\.colorScheme, value.colorScheme).id(slot)) }
            module = value.module
            lastColumnGap = value.columnGap
            hasOverflow = value.hasOverflow
            // Pressure changes the viewport, not the two natural columns. Keep
            // main's native momentum and retained history anchor on both axes.
            let maximumX = max(0, documentWidth - value.viewport.width)
            if value.captureActive, let camera = value.slots.firstIndex(of: .camera) {
                let x = CGFloat(camera % 2) * (value.cell.width + value.columnGap)
                horizontalOffset = min(x, max(horizontalOffset, x + value.cell.width + 2 * value.padding - value.viewport.width))
            }
            horizontalOffset = min(max(0, horizontalOffset), maximumX)
            if layoutChanged || captureTransition {
                scroll.hasHorizontalScroller = maximumX > 0.5 && !value.captureActive
            }
            if captureTransition {
                cancelScrollInteraction()
                scroll.captureActive = value.captureActive
                scroll.hasVerticalScroller = !value.captureActive
            }
            if restoreOffset {
                (scroll.contentView as? CaptureAwareClipView)?.captureOffset = nil
            }

            if viewportChanged { scroll.frame.size = value.viewport }
            let layout: NSCollectionViewLayout
            if needsNaturalColumns {
                let natural = collection.collectionViewLayout as? NaturalColumnsLayout ?? NaturalColumnsLayout()
                if layoutChanged || documentHeight != height {
                    natural.configure(geometry: next, columnGap: value.columnGap,
                                      contentSize: CGSize(width: documentWidth, height: height))
                }
                layout = natural
            } else {
                let flow = collection.collectionViewLayout as? NSCollectionViewFlowLayout ?? NSCollectionViewFlowLayout()
                if geometryChanged || slotsChanged || layoutReplaced {
                    flow.itemSize = value.cell
                    flow.minimumInteritemSpacing = value.columnGap
                    flow.minimumLineSpacing = value.rowGap
                }
                if layoutChanged || documentHeight != height {
                    flow.sectionInset = NSEdgeInsets(top: value.padding, left: value.padding,
                        bottom: value.padding + max(0, height - next.contentHeight), right: value.padding)
                }
                layout = flow
            }
            if layoutReplaced { collection.collectionViewLayout = layout }
            if layoutChanged || documentHeight != height {
                collection.frame = CGRect(origin: .zero, size: CGSize(width: documentWidth, height: height))
                documentHeight = height
            }
            geometry = next
            if layoutChanged && !slotsChanged {
                layout.invalidateLayout()
                collection.layoutSubtreeIfNeeded()
            }
            if slotsChanged && (slots.isEmpty || anchor != nil) {
                // History changes are applied synchronously at the retained
                // image. A deferred animation completion must not compete
                // with a trackpad gesture already in progress.
                slots = value.slots
                collection.reloadData()
                layout.invalidateLayout()
                collection.layoutSubtreeIfNeeded()
                configureVisibleItems(in: collection)
                if restoreOffset {
                    self.restoreOffset(anchor: anchor, geometry: next, oldOffset: oldOffset,
                                       height: height, viewport: value.viewport.height,
                                       captureActive: value.captureActive, horizontalOffset: horizontalOffset, scroll: scroll,
                                       generation: generation)
                }
            } else if slotsChanged {
                let changes = value.slots.difference(from: slots).inferringMoves()
                // AppKit's NSCollectionView batch API does not reliably account
                // for moveItem(at:to:) when a move and a net insertion share the
                // same transaction. Represent inferred moves as a paired delete
                // and insert; stable slot identity keeps all unaffected cells.
                let deletions = changes.compactMap { change -> Int? in
                    guard case .remove(let offset, _, _) = change else { return nil }
                    return offset
                }.sorted(by: >)
                let insertions = changes.compactMap { change -> Int? in
                    guard case .insert(let offset, _, _) = change else { return nil }
                    return offset
                }.sorted()
                slots = value.slots
                NSAnimationContext.runAnimationGroup({ context in
                    // Unchanged cells (including the camera) move naturally
                    // as new screenshots enter. History updates stay stationary.
                    context.duration = anchor == nil && scroll.window?.isVisible == true &&
                        !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.18 : 0
                    collection.performBatchUpdates({
                        if !deletions.isEmpty {
                            collection.deleteItems(at: Set(deletions.map { IndexPath(item: $0, section: 0) }))
                        }
                        if !insertions.isEmpty {
                            collection.insertItems(at: Set(insertions.map { IndexPath(item: $0, section: 0) }))
                        }
                    }, completionHandler: { [weak self, weak collection] finished in
                        guard let self, let collection, self.updateGeneration == generation else { return }
                        if !finished { collection.reloadData() }
                        collection.collectionViewLayout?.invalidateLayout()
                        collection.layoutSubtreeIfNeeded()
                        self.configureVisibleItems(in: collection)
                        if restoreOffset {
                            self.restoreOffset(anchor: anchor, geometry: next, oldOffset: oldOffset,
                                               height: height, viewport: value.viewport.height,
                                               captureActive: value.captureActive, horizontalOffset: horizontalOffset, scroll: scroll,
                                               generation: generation)
                        }
                    })
                }, completionHandler: nil)
            } else {
                // Controls also observe capture mode, consent and transfer state;
                // these do not necessarily increment the archive revision.
                configureVisibleItems(in: collection)
            }

            // A scroll update with no changed data or geometry must never write
            // back to NSClipView: that fights native wheel/trackpad momentum.
            if restoreOffset && !slotsChanged {
                self.restoreOffset(anchor: anchor, geometry: next, oldOffset: oldOffset,
                              height: height, viewport: value.viewport.height,
                              captureActive: value.captureActive, horizontalOffset: horizontalOffset, scroll: scroll,
                              generation: generation)
            }
        }
        private func restoreOffset(anchor: TrayWarehouseAnchor?, geometry: TrayWarehouseScrollGeometry,
                                   oldOffset: CGFloat, height: CGFloat, viewport: CGFloat,
                                   captureActive: Bool, horizontalOffset: CGFloat, scroll: CaptureAwareScrollView, generation: UInt64) {
            let requested = captureActive || anchor == nil
                ? geometry.captureOffset(viewport: viewport) : (geometry.offset(for: anchor) ?? oldOffset)
            let offset = min(max(0, requested), max(0, height - viewport))
            if let clip = scroll.contentView as? CaptureAwareClipView {
                clip.captureX = horizontalOffset
                clip.captureOffset = captureActive ? offset : nil
            }
            // Reposting an unchanged origin can interrupt AppKit's momentum.
            if abs(scroll.contentView.bounds.minY - offset) > 0.001 ||
                abs(scroll.contentView.bounds.minX - horizontalOffset) > 0.001 {
                scroll.contentView.scroll(to: CGPoint(x: horizontalOffset, y: offset))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            DispatchQueue.main.async { [weak self, weak scroll] in
                guard let self, self.updateGeneration == generation, let scroll else { return }
                guard !self.interacting, let module = self.module else { return }
                let offset = module.warehouseScrollAnchor == nil ? 0 : self.documentOffset(in: scroll)
                module.recordScrollOffset(offset, browsing: offset > 0.5)
            }
        }

        private func configureVisibleItems(in collection: NSCollectionView) {
            guard let geometry else { return }
            for index in collection.indexPathsForVisibleItems() where index.item < slots.count {
                (collection.item(at: index) as? WarehouseItem)?.configure(builder(slots[index.item], geometry.size(at: index.item)))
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
                            sizeForItemAt indexPath: IndexPath) -> NSSize {
            geometry?.size(at: indexPath.item) ?? .zero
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
