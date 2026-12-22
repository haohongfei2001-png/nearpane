import ApplicationServices
import Foundation

/// Focus needs seven properties. Placement can request two more from the same
/// retained AX element without changing what an ordinary focus read asks for.
package struct OrdinaryFocusAttributes {
    static let keys = [kAXRoleAttribute, kAXSubroleAttribute, kAXModalAttribute, kAXMinimizedAttribute,
                       "AXFullScreen", kAXPositionAttribute, kAXSizeAttribute]
    static let placementKeys = keys + ["AXSheets", "AXMinSize"]
    package let frame: CGRect
    package let minimized: Bool?
    package let hasSheets: Bool?
    package let minimumSize: CGSize?

    package init?(_ element: AXUIElement, retainedStandardWindow: Bool = false, includingPlacement: Bool = false) {
        self.init(batch: {
            var items: CFArray?
            let requested = includingPlacement ? Self.placementKeys : Self.keys
            guard AXUIElementCopyMultipleAttributeValues(element, requested as CFArray, [], &items) == .success else { return nil }
            return items as? [AnyObject]
        }, individual: { key in
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
        }, retainedStandardWindow: retainedStandardWindow, includingPlacement: includingPlacement)
    }

    init?(batch: () -> [AnyObject]?, individual: (String) -> AnyObject?,
          retainedStandardWindow: Bool = false, includingPlacement: Bool = false) {
        let values = batch()
        let expectedCount = includingPlacement ? Self.placementKeys.count : Self.keys.count
        func field(_ i: Int) -> AnyObject? {
            if let values, values.count == expectedCount {
                let item = values[i]
                if !(item is NSNull) && !(CFGetTypeID(item) == AXValueGetTypeID() && AXValueGetType(item as! AXValue) == .axError) {
                    return item
                }
            }
            return individual(Self.keys[i])
        }
        let mini = field(3) as? Bool, subrole = field(1) as? String
        // AppKit can report the original standard window as AXDialog while it is
        // miniaturized. Only an existing binding can retain that identity; a fresh
        // ordinary-window selection must still prove AXStandardWindow.
        guard field(0) as? String == kAXWindowRole,
              subrole == kAXStandardWindowSubrole ||
                  (retainedStandardWindow && mini == true && subrole == kAXDialogSubrole),
              field(2) as? Bool == false, field(4) as? Bool == false,
              let position = field(5), CFGetTypeID(position) == AXValueGetTypeID(),
              let dimensions = field(6), CFGetTypeID(dimensions) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &p),
              AXValueGetValue(dimensions as! AXValue, .cgSize, &s),
              p.x.isFinite, p.y.isFinite, s.width.isFinite, s.height.isFinite, s.width > 0, s.height > 0 else { return nil }
        frame = CGRect(origin: p, size: s)
        minimized = mini
        // Nil leaves the original scalar read at its own admission check.
        // In particular, an unsupported AXSheets is never proof of an empty list.
        guard includingPlacement, let values, values.count == expectedCount else {
            hasSheets = nil
            minimumSize = nil
            return
        }
        if CFGetTypeID(values[7]) == CFArrayGetTypeID(), let sheets = values[7] as? [AnyObject],
           sheets.allSatisfy({ CFGetTypeID($0) == AXUIElementGetTypeID() }) {
            hasSheets = !sheets.isEmpty
        } else { hasSheets = nil }
        var minimum = CGSize.zero
        if CFGetTypeID(values[8]) == AXValueGetTypeID(), AXValueGetType(values[8] as! AXValue) == .cgSize,
           AXValueGetValue(values[8] as! AXValue, .cgSize, &minimum),
           minimum.width.isFinite, minimum.height.isFinite, minimum.width > 0, minimum.height > 0 {
            minimumSize = minimum
        } else { minimumSize = nil }
    }
}
