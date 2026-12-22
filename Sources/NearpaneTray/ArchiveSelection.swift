import AppKit
import Foundation

/// Identity-based selection shared by both archives. Sorting/filtering changes
/// the visible range, never which surviving records the user selected.
struct ArchiveSelection {
    var ids: Set<UUID> = []
    var anchor: UUID?

    mutating func select(_ id: UUID, in order: [UUID], extending: Bool, toggling: Bool) {
        if extending, let anchor, let start = order.firstIndex(of: anchor), let end = order.firstIndex(of: id) {
            let range = Set(order[min(start, end)...max(start, end)])
            ids = toggling ? ids.union(range) : range
        } else if toggling {
            if !ids.insert(id).inserted { ids.remove(id) }
            anchor = id
        } else {
            ids = [id]
            anchor = id
        }
    }

    mutating func retain(_ existing: Set<UUID>) {
        ids.formIntersection(existing)
        if let anchor, !existing.contains(anchor) { self.anchor = nil }
    }
}


/// Only a pointer event owned by the active archive window can extend a
/// selection. Semantic and keyboard activation never read hardware state.
@MainActor enum ArchiveSelectionInput {
    static func modifiers(for event: NSEvent?, in surface: NSView?) -> NSEvent.ModifierFlags {
        guard let event, event.type == .leftMouseDown || event.type == .leftMouseUp,
              let surface, let window = surface.window, window.isVisible,
              !surface.isHiddenOrHasHiddenAncestor, event.window === window,
              surface.visibleRect.contains(surface.convert(event.locationInWindow, from: nil))
        else { return [] }
        return event.modifierFlags.intersection([.shift, .command])
    }

    static func currentModifiers() -> NSEvent.ModifierFlags {
        // Both archive pages are hosted in the normal main window, not the
        // nonactivating edge panels. Never inherit an event from another window.
        guard let event = NSApp?.currentEvent, let window = event.window,
              window.isKeyWindow || window.isMainWindow else { return [] }
        return modifiers(for: event, in: window.contentView)
    }
}
