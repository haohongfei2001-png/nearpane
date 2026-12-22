import AppKit
import CReadOnlySpaces
import NearpaneCore

/// The helper retains this AX object from its original list. An off-Space owner's AXWindows can be empty;
/// a fresh matching number alone can never recreate the binding. No title or document AX attributes.
/// This witness includes classic hidden Spaces (mask 15); the ordinary catalogue
/// intentionally keeps its separate managed-only membership view (mask 7).
enum StageWindowPhysicalReader {
    struct InventoryDifference {
        let paths: [String]
        let truncated: Bool
        let inspected: Int
    }

    /// Failure diagnostics for two already-read inventories. No native reads,
    /// values, titles or document contents leave this bounded in-memory walk.
    static func inventoryDifference(_ opening: NSArray, _ closing: NSArray) -> InventoryDifference {
        var paths = [String](), truncated = false, inspected = 0
        func note(_ path: String) { paths.append(path) }
        func visit(_ before: Any?, _ after: Any?, path: String, depth: Int) {
            guard paths.count < 12, inspected < 256, depth <= 8 else { truncated = true; return }
            inspected += 1
            guard let before, let after else { note(path); return }
            if let a = before as? NSArray {
                guard let b = after as? NSArray else { note(path); return }
                if a.count != b.count { note(path + ".count") }
                guard depth < 8 || min(a.count, b.count) == 0 else { truncated = true; return }
                for index in 0..<min(a.count, b.count) {
                    guard paths.count < 12, inspected < 256 else { truncated = true; break }
                    visit(a[index], b[index], path: path + "[\(index)]", depth: depth + 1)
                }
                return
            }
            if after is NSArray { note(path); return }
            if let a = before as? NSDictionary {
                guard let b = after as? NSDictionary else { note(path); return }
                guard depth < 8 || (a.count == 0 && b.count == 0) else { truncated = true; return }
                guard a.count <= 256, b.count <= 256 else { truncated = true; return }
                guard let aKeys = a.allKeys as? [String], let bKeys = b.allKeys as? [String] else {
                    note(path + ".<key-type>"); return
                }
                for key in Set(aKeys).union(bKeys).sorted() {
                    guard paths.count < 12, inspected < 256 else { truncated = true; break }
                    // Native field names are short ASCII constants. Redact other
                    // keys without ever formatting a value into a path.
                    let safe = key.utf8.prefix(65).count <= 64 && key.utf8.allSatisfy {
                        (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) ||
                        $0 == 32 || $0 == 45 || $0 == 95
                    }
                    visit(a[key], b[key], path: path + "." + (safe ? key : "<key>"), depth: depth + 1)
                }
                return
            }
            if after is NSDictionary { note(path); return }
            guard let a = before as? NSObject, let b = after as? NSObject else { note(path); return }
            if !a.isEqual(b) { note(path) }
        }
        visit(opening, closing, path: "$", depth: 0)
        return .init(paths: paths, truncated: truncated, inspected: inspected)
    }

    /// A managed-display roster omits classic hidden Spaces. Use the complete
    /// positive all-Space list, then an actual empty member read for any surviving
    /// former ID. Neither nil nor a missing managed row establishes destruction.
    static func hiddenSpacesReleased(_ hidden: [UInt64]) -> Bool {
        guard hidden.count <= 64, hidden.allSatisfy({ $0 > 0 }),
              NPProbeReadOnlyCatalog() == 1,
              let all = NPReadAllSpaceNumbers() as? [UInt64], !all.isEmpty,
              let managed = NPReadInventory() as? [[String: Any]], !managed.isEmpty else { return false }
        let present = Set(all)
        for display in managed {
            guard let spaces = display["Spaces"] as? [[String: Any]], !spaces.isEmpty else { return false }
            for space in spaces {
                guard let id = space["id64"] as? UInt64, id > 0, present.contains(id) else { return false }
            }
        }
        return hiddenSpacesReleased(hidden, inventory: all) { NPReadCatalogSpaceWindowNumbers($0) as? [UInt32] }
    }

    static func hiddenSpacesReleased(_ hidden: [UInt64], inventory: [UInt64]?,
                                    occupants: (UInt64) -> [UInt32]?) -> Bool {
        guard let inventory, !inventory.isEmpty, inventory.count <= 2048,
              inventory.allSatisfy({ $0 > 0 }), hidden.count <= 64, hidden.allSatisfy({ $0 > 0 }) else { return false }
        return hidden.allSatisfy { id in
            if !inventory.contains(id) { return true }
            guard let members = occupants(id) else { return false }
            return members.isEmpty
        }
    }

    /// A terminal former worker no longer owns the user's geometry. Cold cleanup
    /// pins the first current layout and requires the next observation to match;
    /// the ordinary return reader still proves identity and home membership.
    static func coldReturnFrame(_ frame: CGRect, matching previous: SurfaceRect?) -> SurfaceRect? {
        guard frame.width > 0, frame.height > 0,
              [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite) else { return nil }
        let current = SurfaceRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height)
        guard previous == nil || previous == current else { return nil }
        return current
    }

    /// Unlike admission and normal switching, this read does not require the home desktop to
    /// be current. It observes only the retained AX window and the real Space membership.
    static func returnedHome(_ id: ManagedWindowID, original: AXUIElement, home: OrdinaryDesktopIdentity,
                             frame: SurfaceRect, allowMinimized: Bool, retainedStandardWindow: Bool = false,
                             requireCGFrameMatch: Bool = false,
                             rejected: ((String, [String: Any]) -> Void)? = nil) throws -> Bool {
        var phase = "environment/home-number"
        func checked(_ value: Bool, _ step: String) -> Bool {
            if rejected != nil { phase = step }
            return value
        }
        func parseHomeNumber() -> UInt64? {
            if rejected != nil { phase = "environment/home-number" }
            return UInt64(home.record)
        }
        guard checked(AXIsProcessTrusted(), "environment/accessibility"),
              checked(NPProbeReadOnlyCatalog() == 1, "environment/catalog-probe"),
              let homeNumber = parseHomeNumber(), checked(homeNumber > 0, "environment/home-number") else {
            rejected?("physical/" + phase, [:])
            throw StageSwitchError.unavailable
        }
        var minimizedPairReturned = false
        func read(_ sample: Int) -> Bool {
            var pid: pid_t = 0
            var actualNumber: UInt32?, actualFrame: CGRect?, minimized: Bool?
            var inventoryCount: Int?, forward: [UInt64]?, reverseCount: Int?, reverseMatches: Int?, rowCount: Int?
            var reads = [String]()
            func observed<T>(_ step: String, _ value: T, capture: (T) -> Void) -> T {
                if rejected != nil { phase = step; reads.append(step); capture(value) }
                return value
            }
            func rejectRead() -> Bool {
                if let rejected {
                    var facts: [String: Any] = ["sample": sample, "actualAXPID": pid, "queriesCompleted": reads,
                        "actualAXNumber": actualNumber.map { $0 as Any } ?? NSNull(),
                        "actualMinimized": minimized.map { $0 as Any } ?? NSNull(),
                        "inventoryDisplayCount": inventoryCount.map { $0 as Any } ?? NSNull(),
                        "forwardMembership": forward.map { Array($0.prefix(16)) as Any } ?? NSNull(),
                        "forwardMembershipCount": forward.map { $0.count as Any } ?? NSNull(),
                        "forwardMembershipTruncated": forward.map { ($0.count > 16) as Any } ?? NSNull(),
                        "reverseMembershipCount": reverseCount.map { $0 as Any } ?? NSNull(),
                        "reverseHomeMatches": reverseMatches.map { $0 as Any } ?? NSNull(),
                        "cgRowCount": rowCount.map { $0 as Any } ?? NSNull()]
                    if let actualFrame { facts["actualAXFrame"] = returnFrameFacts(actualFrame) }
                    rejected("physical/" + phase, facts)
                }
                return false
            }
            // Each wrapper receives the result of the original query at the same
            // short-circuit position. Diagnostics never fetch a missing field.
            guard checked(AXUIElementGetPid(original, &pid) == .success, "ax-pid-read"),
                  checked(pid == id.pid, "ax-pid-match"),
                  observed("ax-number", number(original), capture: { actualNumber = $0 }) == id.number,
                  let fields = observed("ax-attributes", OrdinaryFocusAttributes(original, retainedStandardWindow: retainedStandardWindow),
                      capture: { actualFrame = $0?.frame; minimized = $0?.minimized }),
                  let inventory = observed("inventory", NPReadInventory() as? [[String: Any]], capture: { inventoryCount = $0?.count }),
                  let members = observed("forward-membership", NPReadWindowSpacesIncludingHidden(id.number) as? [UInt64], capture: { forward = $0 }),
                  let reverse = observed("reverse-membership", NPReadCatalogSpaceWindowNumbers(homeNumber) as? [UInt32],
                      capture: { reverseCount = $0?.count; reverseMatches = $0?.filter { $0 == id.number }.count }),
                  let rows = observed("cg-description", CGWindowListCopyWindowInfo(.optionIncludingWindow, id.number) as? [[String: Any]],
                      capture: { rowCount = $0?.count }) else { return rejectRead() }
            if sample == 1, rows.isEmpty, allowMinimized, retainedStandardWindow, fields.minimized == true {
                // A prepared, unissued retirement records the genuine minimized
                // original in its WAL. Only that original may return still minimized;
                // the retained AX receiver and two complete samples prove CG absence.
                let opening = MinimizedDescriptionSample(pid: pid, number: id.number, frame: fields.frame,
                    minimized: fields.minimized, descriptions: rows, onscreenNumbers: onscreenNumbers(),
                    forward: members, reverse: reverse, inventory: inventory,
                    launch: try? OrdinaryProcessImage.read(id.pid).launch)
                minimizedPairReturned = returnedMinimizedWithoutDescription(id, home: home, frame: frame,
                    allowMinimized: allowMinimized, retainedStandardWindow: retainedStandardWindow,
                    opening: opening, closing: {
                        var closingPID: pid_t = 0
                        guard AXIsProcessTrusted(), NPProbeReadOnlyCatalog() == 1,
                              AXUIElementGetPid(original, &closingPID) == .success,
                              let closingNumber = number(original),
                              let closingFields = OrdinaryFocusAttributes(original, retainedStandardWindow: true) else { return nil }
                        return .init(pid: closingPID, number: closingNumber, frame: closingFields.frame,
                            minimized: closingFields.minimized,
                            descriptions: CGWindowListCopyWindowInfo(.optionIncludingWindow, id.number) as? [[String: Any]],
                            onscreenNumbers: onscreenNumbers(),
                            forward: NPReadWindowSpacesIncludingHidden(id.number) as? [UInt64],
                            reverse: NPReadCatalogSpaceWindowNumbers(homeNumber) as? [UInt32],
                            inventory: NPReadInventory() as? [[String: Any]],
                            launch: try? OrdinaryProcessImage.read(id.pid).launch)
                    })
                if !minimizedPairReturned {
                    phase = "minimized-original-pair"
                    return rejectRead()
                }
                return true
            }
            guard checked(rows.count == 1, "cg-row-count"), let row = rows.first else { return rejectRead() }
            let matchRejected: ((String, [String: Any]) -> Void)?
            if let rejected {
                matchRejected = { step, facts in
                    var facts = facts
                    facts["sample"] = sample; facts["actualAXPID"] = pid
                    facts["actualAXNumber"] = actualNumber.map { $0 as Any } ?? NSNull()
                    rejected("physical/" + step, facts)
                }
            } else { matchRejected = nil }
            return returnedHomeMatches(id, home: home, expected: frame, frame: fields.frame, minimized: fields.minimized,
                allowMinimized: allowMinimized, inventory: inventory, forward: members, reverse: reverse, window: row,
                requireCGFrameMatch: requireCGFrameMatch, rejected: matchRejected)
        }
        // The two independent samples also reject a Space deletion or membership change
        // during the read. Neither sample changes focus, desktop, window order or geometry.
        return read(1) && (minimizedPairReturned || read(2))
    }

    private static func returnFrameFacts(_ frame: CGRect) -> [String: Any] {
        let values = [frame.minX, frame.minY, frame.width, frame.height]
        return ["values": values.map { $0.isFinite ? $0 as Any : NSNull() },
                "finite": values.allSatisfy(\.isFinite), "positiveSize": frame.width > 0 && frame.height > 0]
    }

    static func returnedHomeMatches(_ id: ManagedWindowID, home: OrdinaryDesktopIdentity, expected: SurfaceRect,
                                    frame: CGRect, minimized: Bool?, allowMinimized: Bool = false,
                                    inventory: [[String: Any]], forward: [UInt64], reverse: [UInt32],
                                    window: [String: Any], requireCGFrameMatch: Bool = false,
                                    rejected: ((String, [String: Any]) -> Void)? = nil) -> Bool {
        var phase = "home-number", checks = [String: Bool]()
        func checked(_ value: Bool, _ step: String) -> Bool {
            if rejected != nil { phase = step; checks[step] = value }
            return value
        }
        guard let record = UInt64(home.record),
              checked(OrdinaryDesktopMembership.restored(display: home.display, record: record, uuid: home.uuid,
                  inventory: inventory, members: forward), "home-membership"),
              checked(reverse.filter({ $0 == id.number }).count == 1, "reverse-home-membership"),
              checked(window[kCGWindowNumber as String] as? UInt32 == id.number, "cg-window-number"),
              checked(window[kCGWindowOwnerPID as String] as? Int32 == id.pid, "cg-window-pid"),
              checked(window[kCGWindowLayer as String] as? Int == 0, "cg-window-layer"),
              checked(minimized == false || (allowMinimized && minimized == true), "minimized"),
              checked(frame.width > 0, "frame-width"), checked(frame.height > 0, "frame-height"),
              checked([frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite), "frame-finite"),
              checked(frame == CGRect(x: expected.x, y: expected.y, width: expected.width, height: expected.height), "frame-match"),
              checked(!requireCGFrameMatch || (window[kCGWindowBounds as String] as? NSDictionary)
                  .flatMap({ CGRect(dictionaryRepresentation: $0) }) == frame, "cg-frame-match") else {
            if let rejected {
                var facts: [String: Any] = ["checks": checks, "actualMinimized": minimized.map { $0 as Any } ?? NSNull(),
                    "allowMinimized": allowMinimized, "actualAXFrame": returnFrameFacts(frame),
                    "frameMatchesExpected": frame == CGRect(x: expected.x, y: expected.y, width: expected.width, height: expected.height),
                    "forwardMembership": Array(forward.prefix(16)), "forwardMembershipCount": forward.count,
                    "forwardMembershipTruncated": forward.count > 16, "reverseMembershipCount": reverse.count,
                    "reverseHomeMatches": reverse.filter { $0 == id.number }.count, "inventoryDisplayCount": inventory.count,
                    "actualCGNumber": (window[kCGWindowNumber as String] as? UInt32).map { $0 as Any } ?? NSNull(),
                    "actualCGPID": (window[kCGWindowOwnerPID as String] as? Int32).map { $0 as Any } ?? NSNull(),
                    "actualCGLayer": (window[kCGWindowLayer as String] as? Int).map { $0 as Any } ?? NSNull(),
                    "actualCGOnscreen": (window[kCGWindowIsOnscreen as String] as? Bool).map { $0 as Any } ?? NSNull(),
                    "onscreenSource": "existing-exact-CG-description"]
                if let bounds = window[kCGWindowBounds as String] as? [String: Any],
                   let cgFrame = CGRect(dictionaryRepresentation: bounds as CFDictionary) {
                    facts["actualCGFrame"] = returnFrameFacts(cgFrame)
                }
                rejected(phase, facts)
            }
            return false
        }
        // Mission Control may transform CG bounds. The original AX frame is the layout
        // being restored; visibility and transformed screen geometry are not its identity.
        return true
    }

    struct MinimizedDescriptionSample {
        var pid: pid_t?
        var number: UInt32?
        var frame: CGRect?
        var minimized: Bool?
        var descriptions: [[String: Any]]?
        var onscreenNumbers: [UInt32]?
        var forward: [UInt64]?
        var reverse: [UInt32]?
        var inventory: [[String: Any]]?
        var launch: UInt64? = nil
    }

    private enum MinimizedDescriptionPurpose {
        case observation
        case returnedOriginal(CGRect)
    }

    /// An existing bound AX receiver can outlive its WindowServer description
    /// while genuinely minimized. Absence alone is never identity or visibility
    /// evidence: both complete samples must positively retain the exact original
    /// receiver, layout and home membership, with fresh on-screen number lists.
    static func confirmMinimizedWithoutDescription(_ id: ManagedWindowID, home: OrdinaryDesktopIdentity,
        allowed: Bool, opening: MinimizedDescriptionSample,
        closing: () -> MinimizedDescriptionSample?) -> MinimizedDescriptionSample? {
        guard allowed else { return nil }
        return confirmMinimizedDescriptionSamples(id, home: home, purpose: .observation, opening: opening, closing: closing)
    }

    /// This read-only return seam is unavailable to a newly rebound receiver and
    /// to an original recorded as visible. Home need not be the current desktop.
    static func returnedMinimizedWithoutDescription(_ id: ManagedWindowID, home: OrdinaryDesktopIdentity,
        frame: SurfaceRect, allowMinimized: Bool, retainedStandardWindow: Bool,
        opening: MinimizedDescriptionSample, closing: () -> MinimizedDescriptionSample?) -> Bool {
        guard allowMinimized, retainedStandardWindow else { return false }
        let expected = CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
        return confirmMinimizedDescriptionSamples(id, home: home, purpose: .returnedOriginal(expected),
            opening: opening, closing: closing) != nil
    }

    private static func confirmMinimizedDescriptionSamples(_ id: ManagedWindowID, home: OrdinaryDesktopIdentity,
        purpose: MinimizedDescriptionPurpose, opening: MinimizedDescriptionSample,
        closing: () -> MinimizedDescriptionSample?) -> MinimizedDescriptionSample? {
        guard let homeNumber = UInt64(home.record), homeNumber > 0 else { return nil }
        func matches(_ sample: MinimizedDescriptionSample) -> Bool {
            guard sample.pid == id.pid, sample.number == id.number, sample.minimized == true,
                  let frame = sample.frame, frame.width > 0, frame.height > 0,
                  [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite),
                  let descriptions = sample.descriptions, descriptions.isEmpty,
                  let onscreen = sample.onscreenNumbers, onscreen.count <= 16_384,
                  onscreen.allSatisfy({ $0 > 0 }), Set(onscreen).count == onscreen.count,
                  !onscreen.contains(id.number), sample.forward == [homeNumber],
                  let reverse = sample.reverse, reverse.filter({ $0 == id.number }).count == 1,
                  let inventory = sample.inventory else { return false }
            switch purpose {
            case .observation:
                return OrdinaryDesktopMembership.matches(display: home.display, record: homeNumber, uuid: home.uuid,
                    exclusive: true, inventory: inventory, members: [homeNumber])
            case .returnedOriginal(let expected):
                return sample.launch == id.launch && frame == expected &&
                    OrdinaryDesktopMembership.restored(display: home.display, record: homeNumber, uuid: home.uuid,
                        inventory: inventory, members: [homeNumber])
            }
        }
        guard matches(opening), let closing = closing(), matches(closing),
              opening.frame == closing.frame, let firstInventory = opening.inventory,
              let secondInventory = closing.inventory,
              firstInventory as NSArray == secondInventory as NSArray else { return nil }
        return closing
    }

    private static func onscreenNumbers() -> [UInt32]? {
        var numbers = [UInt32](repeating: 0, count: 16_384)
        let count = numbers.withUnsafeMutableBufferPointer { buffer in
            NPReadOnscreenWindowNumbers(buffer.baseAddress!, Int32(buffer.count))
        }
        guard count >= 0, Int(count) <= numbers.count else { return nil }
        return Array(numbers.prefix(Int(count)))
    }

    enum Purpose: Sendable {
        case management, groupProjection

        /// A transient change in an unrelated front app cannot invalidate a
        /// card. All management observations still bracket the physical read
        /// with the original focus sample and its continuity check.
        func openingFocus(_ read: () throws -> FrontFocus) throws -> FrontFocus? {
            switch self {
            case .management: return try read()
            case .groupProjection: return nil
            }
        }
    }

    static func read(_ id: ManagedWindowID, original: AXUIElement, home: OrdinaryDesktopIdentity,
                     purpose: Purpose = .management, retainedStandardWindow: Bool = false,
                     allowMinimizedWithoutDescription: Bool = false) throws -> StageWindowPhysicalObservation {
        var step = "environment", completed = false, frontPID: pid_t = 0
        var frontNumber: UInt32 = 0, frontHasElement = false, frontNumberReadAttempted = false
        var diagnosticFocus: AXUIElement?
        var finalNumber: UInt32?, finalNumberMatches: Bool?
        var finalForward: [UInt64]?, finalForwardMatches: Bool?
        var finalInventory: NSArray?, finalInventoryMatches: Bool?
        var rejectedInventory: (NSArray, NSArray)?
        var finalStageManager: Bool?, finalStageManagerAttempted = false
        defer {
            if !completed, ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil {
                var event: [String: Any] = ["event": "stagePhysicalReadRejected", "step": step,
                    "pid": id.pid, "window": id.number, "frontPID": frontPID,
                    "frontWindow": frontNumber, "frontHasElement": frontHasElement,
                    "frontNumberReadAttempted": frontNumberReadAttempted,
                    "uptime": ProcessInfo.processInfo.systemUptime]
                event["finalOriginalNumberMatches"] = finalNumberMatches.map { $0 as Any } ?? "NOT_RUN"
                if finalNumberMatches != nil { event["finalOriginalNumber"] = finalNumber.map { $0 as Any } ?? NSNull() }
                event["finalForwardMatches"] = finalForwardMatches.map { $0 as Any } ?? "NOT_RUN"
                if finalForwardMatches != nil {
                    event["finalForwardReadable"] = finalForward != nil
                    event["finalForwardCount"] = finalForward.map { $0.count as Any } ?? NSNull()
                }
                event["finalInventoryMatches"] = finalInventoryMatches.map { $0 as Any } ?? "NOT_RUN"
                if finalInventoryMatches != nil {
                    event["finalInventoryReadable"] = finalInventory != nil
                    event["finalInventoryDisplayCount"] = finalInventory.map { $0.count as Any } ?? NSNull()
                }
                if let (before, after) = rejectedInventory {
                    let difference = inventoryDifference(before, after)
                    event["inventoryDifferencePaths"] = difference.paths
                    event["inventoryDifferenceTruncated"] = difference.truncated
                    event["inventoryDifferenceInspected"] = difference.inspected
                }
                event["finalStageManager"] = finalStageManagerAttempted ?
                    finalStageManager.map { $0 ? "on" : "off" } ?? "unavailable" : "NOT_RUN"
                // These are additional read-only failure diagnostics, not the
                // observations that authorized a window action. Never read titles.
                if let diagnosticFocus {
                    for (name, key) in [("role", kAXRoleAttribute), ("subrole", kAXSubroleAttribute)] {
                        var value: CFTypeRef?
                        let error = AXUIElementCopyAttributeValue(diagnosticFocus, key as CFString, &value)
                        let text = value as? String
                        event["focusDiagnostic" + name + "Error"] = error.rawValue
                        event["focusDiagnostic" + name] = text.map { $0.hasPrefix("AX") && $0.count <= 64 ? $0 : "nonconstant" } ?? "unavailable"
                    }
                    var value: CFTypeRef?
                    let error = AXUIElementCopyAttributeValue(diagnosticFocus, "AXWindowNumber" as CFString, &value)
                    event["focusDiagnosticNumberAttributeError"] = error.rawValue
                    if let value = value as? NSNumber { event["focusDiagnosticNumberAttribute"] = value }
                    else { event["focusDiagnosticNumberAttribute"] = NSNull() }
                }
                if var data = try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]) {
                    data.append(0x0a); try? FileHandle.standardError.write(contentsOf: data)
                }
            }
        }
        // Validate the actual opening inventory instead of asking WindowServer
        // for a separate probe per window. Always read the closing inventory anew.
        guard AXIsProcessTrusted(), let homeNumber = UInt64(home.record), homeNumber > 0,
              StageManagerPreference.read() == false,
              let openingInventory = NPCopyValidatedCatalog(),
              let inventory = openingInventory as? [[String:Any]],
              OrdinaryDesktopMembership.matches(display:home.display,record:homeNumber,uuid:home.uuid,exclusive:true,
                  inventory:inventory,members:[homeNumber]) else { throw StageSwitchError.unavailable }
        step = "front-focus"
        let focus = try purpose.openingFocus { try FrontFocus() }
        frontPID = focus?.pid ?? 0; frontHasElement = focus?.element != nil; diagnosticFocus = focus?.element
        var pid: pid_t = 0
        step = "original-ax-attributes"
        guard AXUIElementGetPid(original,&pid) == .success, pid == id.pid, number(original) == id.number,
              let fields = OrdinaryFocusAttributes(original, retainedStandardWindow: retainedStandardWindow),
              let minimized = fields.minimized else { throw StageSwitchError.incomplete }
        step = "cg-identity-and-geometry"
        guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow,id.number) as? [[String:Any]] else {
            throw StageSwitchError.incomplete
        }
        let absentDescription = rows.isEmpty
        let cg: CGRect
        if absentDescription {
            guard allowMinimizedWithoutDescription, retainedStandardWindow, minimized else {
                throw StageSwitchError.incomplete
            }
            // This frame becomes evidence only after the second original AX
            // read and both positive absence/membership samples below agree.
            cg = fields.frame
        } else {
            guard rows.count == 1, let row = rows.first,
                  row[kCGWindowNumber as String] as? UInt32 == id.number, row[kCGWindowOwnerPID as String] as? Int32 == id.pid,
                  row[kCGWindowLayer as String] as? Int == 0,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary, let geometry = CGRect(dictionaryRepresentation:bounds),
                  geometry.width > 0, geometry.height > 0, [geometry.minX,geometry.minY,geometry.width,geometry.height].allSatisfy(\.isFinite),
                  geometry == fields.frame else { throw StageSwitchError.incomplete }
            cg = geometry
        }
        step = "bidirectional-membership"
        guard let forward = NPReadWindowSpacesIncludingHidden(id.number) as? [UInt64], forward.count == 1,
              let member = forward.first, member > 0, let reverse = NPReadCatalogSpaceWindowNumbers(member) as? [UInt32],
              reverse.filter({ $0 == id.number }).count == 1 else { throw StageSwitchError.incomplete }
        guard !absentDescription || member == homeNumber else { throw StageSwitchError.incomplete }
        if member != homeNumber {
            guard let atHome = NPReadCatalogSpaceWindowNumbers(homeNumber) as? [UInt32], !atHome.contains(id.number) else {
                throw StageSwitchError.incomplete
            }
        }
        // kCGWindowIsOnscreen is optional in window dictionaries. Missing is ambiguous for background members.
        step = "onscreen-observation"
        var enrolled = id.number
        guard let visible = NPReadVisibleWindowDescriptions(&enrolled,1) as? [[String:Any]], visible.count <= 1,
              visible.allSatisfy({ $0[kCGWindowNumber as String] as? UInt32 == id.number && $0[kCGWindowOwnerPID as String] as? Int32 == id.pid }) else {
            throw StageSwitchError.incomplete
        }
        let showing = visible.count == 1
        guard (rows.first?[kCGWindowIsOnscreen as String] as? Bool).map({ $0 == showing }) != false else { throw StageSwitchError.interrupted }
        let minimizedOpening: MinimizedDescriptionSample?
        if absentDescription {
            guard !showing else { throw StageSwitchError.interrupted }
            minimizedOpening = .init(pid: pid, number: id.number, frame: fields.frame, minimized: minimized,
                descriptions: rows, onscreenNumbers: onscreenNumbers(), forward: forward, reverse: reverse, inventory: inventory)
        } else { minimizedOpening = nil }
        if member == homeNumber, showing && !minimized {
            step = "original-ax-list-membership"
            let candidates = try windows(id.pid).filter { number($0) == id.number }
            guard candidates.count == 1, CFEqual(candidates[0],original) else { throw StageSwitchError.ownership }
        }
        let focused: NativeSpaceWindow?
        var desktopFocus = false
        step = "focused-window-identity"
        if let focus, let element = focus.element {
            var receiver: pid_t = 0
            let n = number(element); frontNumber = n ?? 0; frontNumberReadAttempted = true
            guard AXUIElementGetPid(element,&receiver) == .success, receiver == focus.pid else { throw StageSwitchError.incomplete }
            if let n {
                guard let birth = try? OrdinaryProcessImage.read(receiver).launch else { throw StageSwitchError.incomplete }
                focused = .init(pid:receiver,birth:birth,number:n)
                if receiver == id.pid, n == id.number, !CFEqual(element,original) { throw StageSwitchError.ownership }
            } else {
                guard focus.isFinderDesktop() else { throw StageSwitchError.incomplete }
                desktopFocus = true; focused = nil
            }
        } else { focused = nil }
        step = "final-focus-continuity"
        try focus?.check()
        step = "final-desktop-focus"
        guard !desktopFocus || focus?.isFinderDesktop() == true else { throw StageSwitchError.interrupted }
        // Retain the original order and short circuit: each authoritative read
        // runs once, and later checks remain NOT_RUN after an earlier rejection.
        if let minimizedOpening {
            guard let focus else { throw StageSwitchError.incomplete }
            step = "final-original-minimized-without-description"
            guard let closing = confirmMinimizedWithoutDescription(id, home: home,
                allowed: allowMinimizedWithoutDescription, opening: minimizedOpening, closing: {
                    var closingPID: pid_t = 0
                    guard AXUIElementGetPid(original, &closingPID) == .success,
                          let closingNumber = number(original),
                          let closingFields = OrdinaryFocusAttributes(original, retainedStandardWindow: true) else { return nil }
                    return .init(pid: closingPID, number: closingNumber, frame: closingFields.frame,
                        minimized: closingFields.minimized,
                        descriptions: CGWindowListCopyWindowInfo(.optionIncludingWindow, id.number) as? [[String: Any]],
                        onscreenNumbers: onscreenNumbers(),
                        forward: NPReadWindowSpacesIncludingHidden(id.number) as? [UInt64],
                        reverse: NPReadCatalogSpaceWindowNumbers(homeNumber) as? [UInt32],
                        inventory: NPReadInventory() as? [[String: Any]])
                }) else { throw StageSwitchError.interrupted }
            finalNumber = closing.number; finalNumberMatches = finalNumber == id.number
            finalForward = closing.forward; finalForwardMatches = finalForward == forward
            finalInventory = closing.inventory.map { $0 as NSArray }; finalInventoryMatches = finalInventory == inventory as NSArray
            step = "final-minimized-focus-continuity"
            try focus.check()
            guard !desktopFocus || focus.isFinderDesktop() else { throw StageSwitchError.interrupted }
        } else {
            step = "final-original-number"
            finalNumber = number(original); finalNumberMatches = finalNumber == id.number
            guard finalNumberMatches == true else { throw StageSwitchError.interrupted }
            step = "final-membership"
            finalForward = NPReadWindowSpacesIncludingHidden(id.number) as? [UInt64]
            finalForwardMatches = finalForward == forward
            guard finalForwardMatches == true else { throw StageSwitchError.interrupted }
            step = "final-inventory"
            finalInventory = NPReadInventory() as? NSArray
            finalInventoryMatches = finalInventory == openingInventory as NSArray
            guard finalInventoryMatches == true else {
                if let finalInventory { rejectedInventory = (openingInventory as NSArray, finalInventory) }
                throw StageSwitchError.interrupted
            }
        }
        step = "final-stage-manager"
        finalStageManagerAttempted = true; finalStageManager = StageManagerPreference.read()
        guard finalStageManager == false else { throw StageSwitchError.interrupted }
        if minimizedOpening != nil, ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil {
            let facts: [String: Any] = ["event": "stageMinimizedWithoutDescriptionConfirmed", "pid": id.pid,
                "window": id.number, "originalAXSamples": 2, "emptyCGDescriptionSamples": 2,
                "onscreenNumberSamples": 2, "homeMembershipSamples": 2, "uptime": ProcessInfo.processInfo.systemUptime]
            if var data = try? JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys]) {
                data.append(0x0a); try? FileHandle.standardError.write(contentsOf: data)
            }
        }
        let endpoint: StageNativeFocusEndpoint?
        if let focused { endpoint = .window(focused) }
        else if desktopFocus { endpoint = focus?.finderDesktopEndpoint }
        else { endpoint = focus?.focuslessApplication.map(StageNativeFocusEndpoint.noFocusedWindow) }
        completed = true
        return .init(id:id,frame:.init(x:cg.minX,y:cg.minY,width:cg.width,height:cg.height),membership:member,
                     onscreen:showing,minimized:minimized,focus:focused,focuslessApplication:focus?.focuslessApplication,
                     nativeFocusEndpoint:endpoint)
    }
}
