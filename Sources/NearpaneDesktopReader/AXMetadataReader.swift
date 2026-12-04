import AppKit
import ApplicationServices
import WindowGeometryCore

struct MetadataIssue { let field, code: String }
struct AXFullscreenToolbar: Equatable {
    let element: UUID
    let frame: Rect
}

// P1-C ReadOnlyWindowObserver, scoped to the selected PIDs and one total sample deadline.
// Titles are compared only as session-salted equality tokens and never enter the exported model.
final class AXMetadataReader {
    private var retainedElements: [(UUID, AXUIElement)] = []
    private let windowLimit = 64
    private let timeout: Float = 0.08
    let titleToken: (String) -> String?
    var fullScreen: [UUID: Bool] = [:]
    var fullscreenToolbars = [UUID: [AXFullscreenToolbar]]()
    private let cgWindows: [CGWindowMetadata]
    private let nestedPresentationToolbars: Bool
    init(titleToken: @escaping (String) -> String?, cgWindows: [CGWindowMetadata] = [],
         nestedPresentationToolbars: Bool = false) {
        self.titleToken = titleToken; self.cgWindows = cgWindows
        self.nestedPresentationToolbars = nestedPresentationToolbars
    }

    private func token(for element: AXUIElement) -> UUID {
        if let existing = retainedElements.first(where: { CFEqual($0.1, element) }) { return existing.0 }
        let token = UUID(); retainedElements.append((token, element)); return token
    }

    func read(_ process: ProcessIdentity, deadline: Double, issues: inout [MetadataIssue]) -> [AXWindowMetadata] {
        let app = AXUIElementCreateApplication(process.pid)
        guard AXUIElementSetMessagingTimeout(app, timeout) == .success else {
            issues.append(.init(field: "AX.timeout", code: "unavailable")); return []
        }
        return readAX(app, process: process, deadline: deadline, issues: &issues)
    }
    private func value(_ element: AXUIElement, _ attribute: CFString, deadline: Double,
                       issues: inout [MetadataIssue]) -> CFTypeRef? {
        guard ProcessInfo.processInfo.systemUptime < deadline else {
            issues.append(MetadataIssue(field: "AX", code: "budgetExceeded")); return nil
        }
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute, &value)
        if error == .success { return value }
        // Optional/unexposed attributes remain nil, never empty strings or false.
        if error != .attributeUnsupported && error != .noValue {
            issues.append(MetadataIssue(field: attribute as String, code: "AXError:\(error.rawValue)"))
        }
        return nil
    }

    func readAX(_ app: AXUIElement, process: ProcessIdentity, deadline: Double,
                        issues: inout [MetadataIssue]) -> [AXWindowMetadata] {
        guard ProcessInfo.processInfo.systemUptime < deadline else {
            issues.append(MetadataIssue(field: "AXWindows", code: "budgetExceeded")); return []
        }
        var array: CFArray?
        let error = AXUIElementCopyAttributeValues(app, kAXWindowsAttribute as CFString, 0, windowLimit + 1, &array)
        guard error == .success, let elements = array as? [AXUIElement] else {
            issues.append(MetadataIssue(field: "AXWindows", code: "AXError:\(error.rawValue)")); return []
        }
        guard elements.count <= windowLimit else {
            issues.append(MetadataIssue(field: "AXWindows", code: "windowLimit")); return []
        }
        var result: [AXWindowMetadata] = []
        for element in elements {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                issues.append(MetadataIssue(field: "AXWindows", code: "budgetExceeded")); break
            }
            guard AXUIElementSetMessagingTimeout(element, timeout) == .success else {
                issues.append(MetadataIssue(field: "AX.timeout", code: "unavailable")); break
            }
            // Equal AX objects share a token so duplicate rows remain ambiguous.
            let token = token(for: element)
            let title = (value(element, kAXTitleAttribute as CFString, deadline: deadline, issues: &issues) as? String).flatMap(titleToken)
            let role = value(element, kAXRoleAttribute as CFString, deadline: deadline, issues: &issues) as? String
            let subrole = value(element, kAXSubroleAttribute as CFString, deadline: deadline, issues: &issues) as? String
            let minimized = (value(element, kAXMinimizedAttribute as CFString, deadline: deadline, issues: &issues) as? NSNumber)?.boolValue
            if let full = value(element, "AXFullScreen" as CFString, deadline: deadline, issues: &issues),
               CFGetTypeID(full) == CFBooleanGetTypeID(), let flag = full as? Bool {
                fullScreen[token] = flag
            }
            let position = value(element, kAXPositionAttribute as CFString, deadline: deadline, issues: &issues)
            let size = value(element, kAXSizeAttribute as CFString, deadline: deadline, issues: &issues)
            var point = CGPoint.zero, dimensions = CGSize.zero
            var rect: Rect?
            if let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() {
                let p = position as! AXValue, s = size as! AXValue
                if AXValueGetType(p) == .cgPoint, AXValueGetType(s) == .cgSize,
                   AXValueGetValue(p, .cgPoint, &point), AXValueGetValue(s, .cgSize, &dimensions) {
                    let candidate = Rect(point.x, point.y, dimensions.width, dimensions.height)
                    if candidate.isValid { rect = candidate }
                }
            }
            if rect == nil || role == nil {
                issues.append(MetadataIssue(field: "AXWindow", code: "missingRequiredMetadata"))
            }
            let standard = role == kAXWindowRole && subrole == kAXStandardWindowSubrole && fullScreen[token] != nil
            let number = standard ? AdmissionAXRead.windowNumber(element) : nil
            result.append(AXWindowMetadata(process: process, elementToken: token, identifier: nil,
                                           title: title, role: role, subrole: subrole, frame: rect, minimized: minimized,
                                           standardWindowNumber: number))
            if fullScreen[token] == true, minimized == false, let number, let rect {
                let candidates = cgWindows.filter { $0.process == process && $0.windowID != number }.map(\.frame)
                if !candidates.isEmpty {
                    let toolbars = readToolbars(of: element, process: process, frame: rect,
                                               candidates: candidates, deadline: deadline)
                    if !toolbars.isEmpty { fullscreenToolbars[token] = toolbars }
                }
            }
        }
        return result
    }

    /// Read only the native toolbar relationship of an already-standard window.
    /// No title, size threshold, application allowlist or hit-test guesses a role.
    /// An unavailable optional relationship leaves the CG surface unmatched.
    private func readToolbars(of window: AXUIElement, process: ProcessIdentity, frame: Rect,
                              candidates: [Rect], deadline: Double) -> [AXFullscreenToolbar] {
        func owned(_ element: AXUIElement) -> Bool {
            var pid: pid_t = 0
            return AXUIElementGetPid(element, &pid) == .success && pid == process.pid &&
                AXUIElementSetMessagingTimeout(element, timeout) == .success
        }
        func optional(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
        }
        func pointsTo(_ element: AXUIElement, _ attribute: String, _ target: AXUIElement) -> Bool {
            guard let value = optional(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
            return CFEqual(value, target)
        }
        func rectangle(_ element: AXUIElement) -> Rect? {
            guard let position = optional(element, kAXPositionAttribute), let size = optional(element, kAXSizeAttribute),
                  CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
            var point = CGPoint.zero, dimensions = CGSize.zero
            guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
                  AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
            let rect = Rect(point.x, point.y, dimensions.width, dimensions.height)
            return rect.isValid && rect != frame && frame.intersection(rect) == rect && candidates.contains(rect) ? rect : nil
        }
        guard owned(window), let children = optional(window, kAXChildrenAttribute) as? [AXUIElement], children.count <= 32 else { return [] }
        var result = [AXFullscreenToolbar]()
        func append(_ toolbar: AXUIElement, parent: AXUIElement) {
            guard result.count < 8, owned(toolbar), optional(toolbar, kAXRoleAttribute) as? String == kAXToolbarRole,
                  pointsTo(toolbar, kAXParentAttribute, parent), pointsTo(toolbar, kAXWindowAttribute, window),
                  pointsTo(toolbar, kAXTopLevelUIElementAttribute, window), let rect = rectangle(toolbar) else { return }
            result.append(.init(element: token(for: toolbar), frame: rect))
        }
        if nestedPresentationToolbars {
            // Native layout groups can cover the whole window and wrap several
            // levels. Only a toolbar's final rectangle identifies a CG surface;
            // intermediate groups are followed by their explicit owner links.
            // Experimental Space inventory retains its original traversal below.
            var visited = 0
            func visit(_ child: AXUIElement, parent: AXUIElement, depth: Int) {
                guard depth <= 6, visited < 120, ProcessInfo.processInfo.systemUptime < deadline else { return }
                visited += 1
                guard owned(child), pointsTo(child, kAXParentAttribute, parent) else { return }
                let role = optional(child, kAXRoleAttribute) as? String
                if role == kAXToolbarRole { append(child, parent: parent); return }
                guard role == kAXGroupRole,
                      pointsTo(child, kAXWindowAttribute, window),
                      pointsTo(child, kAXTopLevelUIElementAttribute, window),
                      let nested = optional(child, kAXChildrenAttribute) as? [AXUIElement], nested.count <= 32 else { return }
                for descendant in nested { visit(descendant, parent: child, depth: depth + 1) }
            }
            for child in children { visit(child, parent: window, depth: 1) }
            return ProcessInfo.processInfo.systemUptime <= deadline ? result : []
        }
        for child in children {
            guard owned(child), pointsTo(child, kAXParentAttribute, window), rectangle(child) != nil else { continue }
            let role = optional(child, kAXRoleAttribute) as? String
            if role == kAXToolbarRole { append(child, parent: window) }
            else if role == kAXGroupRole,
                    let nested = optional(child, kAXChildrenAttribute) as? [AXUIElement], nested.count <= 16 {
                for toolbar in nested { append(toolbar, parent: child) }
            }
        }
        return ProcessInfo.processInfo.systemUptime <= deadline ? result : []
    }
}
