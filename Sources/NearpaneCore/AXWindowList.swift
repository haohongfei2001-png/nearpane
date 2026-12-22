import ApplicationServices
import Foundation

/// One complete AXWindows value supplies both the elements and their count.
/// A separate count query can race ordinary window creation or closure and is
/// not evidence about the identity of a retained window in this returned list.
public struct AXWindowList {
    public let windows: [AXUIElement]?
    public let arrayStatus: AXError?
    public let actualCount: Int?

    public static func read(_ app: AXUIElement, limit: Int, canRead: () -> Bool = { true }) -> Self {
        collect(limit: limit, array: {
            guard canRead() else { return (.cannotComplete, nil) }
            var value: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
            return (status, value)
        })
    }

    static func collect(limit: Int, array: () -> (AXError, CFTypeRef?)) -> Self {
        guard limit > 0 else {
            return Self(windows: nil, arrayStatus: nil, actualCount: nil)
        }
        let (status, raw) = array()
        guard status == .success, let raw, CFGetTypeID(raw) == CFArrayGetTypeID() else {
            return Self(windows: nil, arrayStatus: status, actualCount: nil)
        }
        let length = CFArrayGetCount(unsafeBitCast(raw, to: CFArray.self))
        let valid = (0...limit).contains(length)
        let rows = valid ? raw as? [AnyObject] : nil
        let windows = rows.flatMap { values -> [AXUIElement]? in
            guard values.allSatisfy({ CFGetTypeID($0) == AXUIElementGetTypeID() }) else { return nil }
            return values.map { unsafeBitCast($0, to: AXUIElement.self) }
        }
        return Self(windows: windows, arrayStatus: status, actualCount: length)
    }
}
