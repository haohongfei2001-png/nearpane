// Postmortem metadata only. No pixels, window titles, AX actions, permission
// prompts, activation or classification. This observation never grants a PASS.
// xcrun swift ci-system-surfaces.swift > system-surfaces.json
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import Security

private typealias Fields = [String: Any]
private let limit = 12

private func rectangle(_ frame: CGRect) -> Fields {
    ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height]
}

private struct Surface: Equatable {
    let number: UInt32, pid: Int32, layer: Int
    let alpha: Double?, sharing: Int?, onscreen: Bool?
    let frame: CGRect
    init?(_ row: Fields) {
        guard let number = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
              let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
              let layer = (row[kCGWindowLayer as String] as? NSNumber)?.intValue, layer > 0,
              let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds),
              [frame.minX, frame.minY, frame.width, frame.height].allSatisfy({ $0.isFinite }),
              frame.width > 0, frame.height > 0 else { return nil }
        let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue
        if let alpha, !alpha.isFinite || alpha <= 0 { return nil }
        self.number = number; self.pid = pid; self.layer = layer; self.frame = frame
        self.alpha = alpha; sharing = (row[kCGWindowSharingState as String] as? NSNumber)?.intValue
        onscreen = (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue
    }
    var fields: Fields {
        ["windowID": number, "ownerPID": pid, "layer": layer, "frame": rectangle(frame),
         "alpha": alpha as Any? ?? NSNull(), "sharing": sharing as Any? ?? NSNull(),
         "onscreen": onscreen as Any? ?? NSNull()]
    }
}

private struct KernelImage: Equatable {
    let pid: Int32, birth: UInt64, path: String
}

private func kernelImage(_ pid: Int32) -> (KernelImage?, Fields) {
    var info = proc_bsdinfo()
    let expected = Int32(MemoryLayout<proc_bsdinfo>.size)
    let read = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, expected)
    var result: Fields = ["pid": pid, "bsdInfoBytes": read, "expectedBSDInfoBytes": expected]
    guard pid > 1, read == expected, info.pbi_pid == UInt32(pid), info.pbi_start_tvsec > 0 else {
        result["errno"] = errno; return (nil, result)
    }
    let birth = info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    result["birthMicroseconds"] = birth; result["uid"] = info.pbi_uid
    var bytes = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
    let length = proc_pidpath(pid, &bytes, UInt32(bytes.count))
    result["pathBytes"] = length
    guard length > 0 else { result["errno"] = errno; return (nil, result) }
    let path = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    result["executablePath"] = path
    return (.init(pid: pid, birth: birth, path: path), result)
}

private func liveSigning(_ pid: Int32) -> Fields {
    var live: SecCode?, image: SecStaticCode?, info: CFDictionary?, requirement: SecRequirement?
    let guest = SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &live)
    var result: Fields = ["guestStatus": guest]
    guard guest == errSecSuccess, let live else { return result }
    let staticStatus = SecCodeCopyStaticCode(live, [], &image)
    result["liveStaticCodeStatus"] = staticStatus
    if staticStatus == errSecSuccess, let image {
        let status = SecCodeCopySigningInformation(image, .init(rawValue: kSecCSSigningInformation), &info)
        result["signingInformationStatus"] = status
        if status == errSecSuccess, let fields = info as? Fields {
            result["identifier"] = fields[kSecCodeInfoIdentifier as String] as? String
        }
    }
    result["liveValidityStatus"] = SecCodeCheckValidity(live, [], nil)
    let requirementStatus = SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement)
    result["appleRequirementStatus"] = requirementStatus
    if requirementStatus == errSecSuccess, let requirement {
        let status = SecCodeCheckValidity(live, [], requirement)
        result["liveAppleValidityStatus"] = status
        result["liveAppleRequirementPassed"] = status == errSecSuccess
    }
    return result
}

private func axString(_ element: AXUIElement, _ key: String, deadline: Double) -> Fields {
    guard ProcessInfo.processInfo.systemUptime < deadline else { return ["read": "budgetExceeded"] }
    var value: CFTypeRef?
    let status = AXUIElementCopyAttributeValue(element, key as CFString, &value)
    var result: Fields = ["status": status.rawValue]
    if status == .success, let value, CFGetTypeID(value) == CFStringGetTypeID(), let text = value as? String {
        result["value"] = String(text.prefix(128))
        result["truncated"] = text.count > 128
    }
    return result
}

private func axNode(_ element: AXUIElement, deadline: Double) -> Fields {
    guard ProcessInfo.processInfo.systemUptime < deadline else { return ["read": "budgetExceeded"] }
    let timeout = AXUIElementSetMessagingTimeout(element, 0.06)
    var pid: pid_t = 0
    let ownerStatus = AXUIElementGetPid(element, &pid)
    var result: Fields = ["timeoutStatus": timeout.rawValue, "ownerStatus": ownerStatus.rawValue, "ownerPID": pid]
    guard timeout == .success else { return result }
    result["role"] = axString(element, kAXRoleAttribute, deadline: deadline)
    result["subrole"] = axString(element, kAXSubroleAttribute, deadline: deadline)
    result["identifier"] = axString(element, kAXIdentifierAttribute, deadline: deadline)
    return result
}

private func accessibility(_ pid: Int32, deadline: Double) -> Fields {
    guard AXIsProcessTrusted() else { return ["read": "existingPermissionUnavailable"] }
    guard ProcessInfo.processInfo.systemUptime < deadline else { return ["read": "budgetExceeded"] }
    let root = AXUIElementCreateApplication(pid)
    var result = axNode(root, deadline: deadline)
    guard result["timeoutStatus"] as? Int32 == AXError.success.rawValue else { return result }
    for name in [kAXWindowsAttribute, kAXChildrenAttribute] {
        guard ProcessInfo.processInfo.systemUptime < deadline else { result["budgetExceeded"] = true; break }
        var count = 0
        let status = AXUIElementGetAttributeValueCount(root, name as CFString, &count)
        var field: Fields = ["status": status.rawValue]
        if status == .success {
            field["count"] = count
            if name == kAXChildrenAttribute, count >= 0 {
                field["limit"] = limit; field["truncated"] = count > limit
                if count == 0 { field["nodes"] = [Fields]() }
                else if ProcessInfo.processInfo.systemUptime < deadline {
                    var raw: CFArray?
                    let copied = AXUIElementCopyAttributeValues(root, name as CFString, 0, min(count, limit), &raw)
                    field["copyStatus"] = copied.rawValue
                    if copied == .success, let nodes = raw as? [AXUIElement] {
                        field["nodes"] = nodes.prefix(limit).map { axNode($0, deadline: deadline) }
                    }
                }
            }
        }
        result[name == kAXWindowsAttribute ? "windows" : "children"] = field
    }
    return result
}

private func inventory() -> [Surface]? {
    guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [Fields] else { return nil }
    return rows.compactMap(Surface.init)
}

private func observe() -> Fields {
    let began = ProcessInfo.processInfo.systemUptime
    var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
    let displayStatus = CGGetActiveDisplayList(UInt32(ids.count), &ids, &count)
    let displays = displayStatus == .success ? Array(ids.prefix(min(Int(count), ids.count))) : []
    let frames = displays.map { ($0, CGDisplayBounds($0)) }
    let before = inventory()
    // Covering surfaces come first, then other positive layers (including menu
    // surfaces) in their original front-to-back order. Neither is admitted.
    func covers(_ surface: Surface) -> [UInt32] { frames.filter { surface.frame.contains($0.1) }.map { $0.0 } }
    let candidates = before ?? []
    let ordered = candidates.filter { !covers($0).isEmpty } + candidates.filter { covers($0).isEmpty }
    let selected = Array(ordered.prefix(limit))
    var owners: [Int32: Fields] = [:]
    for surface in selected where owners[surface.pid] == nil {
        let (first, beforeFields) = kernelImage(surface.pid)
        let signing = liveSigning(surface.pid)
        let ax = accessibility(surface.pid, deadline: min(began + 8, ProcessInfo.processInfo.systemUptime + 2))
        let (last, afterFields) = kernelImage(surface.pid)
        owners[surface.pid] = ["kernelBefore": beforeFields, "kernelAfter": afterFields,
            "sameKernelImageDuringOwnerRead": first != nil && first == last,
            "signing": signing, "accessibility": ax]
    }
    let after = inventory()
    let surfaces = selected.map { surface -> Fields in
        var row = surface.fields
        row["coversDisplayIDs"] = covers(surface)
        row["owner"] = owners[surface.pid]
        let matching = after?.filter { $0.number == surface.number && $0.pid == surface.pid }
        row["sameCGSurfaceAfterOwnerRead"] = matching.map { $0.count == 1 && $0.first == surface } as Any? ?? NSNull()
        return row
    }
    return ["schemaVersion": 1, "qualification": "DIAGNOSTIC_ONLY_NOT_ACCEPTANCE",
        "kind": "readOnlyPostmortemSystemSurfaces", "dateUTC": ISO8601DateFormatter().string(from: Date()),
        "systemVersion": ProcessInfo.processInfo.operatingSystemVersionString,
        "existingAccessibilityPermission": AXIsProcessTrusted(), "axTimeoutSeconds": 0.06,
        "surfaceLimit": limit, "childLimitPerOwner": limit, "axGlobalBudgetSeconds": 8,
        "inventoryBeforeAvailable": before != nil, "inventoryAfterAvailable": after != nil,
        "positiveLayerCountBefore": candidates.count, "positiveLayerCountAfter": after?.count as Any? ?? NSNull(),
        "omittedPositiveLayerCount": max(0, candidates.count - selected.count),
        "positiveInventoriesMatch": before != nil && before == after,
        "displayReadStatus": displayStatus.rawValue,
        "displays": frames.map { ["id": $0.0, "frame": rectangle($0.1)] as Fields },
        "surfaces": surfaces, "elapsedSeconds": ProcessInfo.processInfo.systemUptime - began,
        "pixelsRetained": false, "titlesRetained": false, "permissionPrompts": false, "displayStateChanged": false]
}

do {
    let data = try JSONSerialization.data(withJSONObject: observe(), options: [.prettyPrinted, .sortedKeys])
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data([10]))
} catch {
    FileHandle.standardError.write(Data("System-surface diagnostic could not encode its metadata.\n".utf8))
    exit(1)
}
