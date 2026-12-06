import AppKit
import ApplicationServices
import NearpaneCore
import WindowGeometryCore

/// Roster evidence only. No title, document, child contents or action handle leaves this read.
struct OverviewWindowRole: Sendable {
    let ordinary: Bool?
    let minimized: Bool?
    let fullscreen: Bool?
    var frame: Rect? = nil

    struct Owner: Sendable {
        var windows: [UInt32: OverviewWindowRole] = [:]
        // AXWindows is enumerated once; role details are requested only for the
        // planned numbers. An unrequested number is not an absent window.
        var windowNumbers = Set<UInt32>()
        var everyNumberKnown = true
        var allRolesRead = true
        var birth: UInt64? = nil
    }

    static func classification(of number: UInt32, owner: Owner?, current: Bool) -> Bool? {
        if let row = owner?.windows[number] { return row.ordinary }
        // AXWindows may return a complete, empty list after the owner’s Space becomes inactive.
        return current && owner?.everyNumberKnown == true && owner?.windowNumbers.contains(number) == false ? false : nil
    }

    struct Target: Equatable, Sendable {
        let pid: Int32
        var numbers: Set<UInt32>
        var birth: UInt64? = nil
    }

    static func schedule(_ targets: [Target], deadline: Double, now: () -> Double,
                         readOwner: (Target, Double) -> Owner?) -> [Int32: Owner] {
        var result: [Int32: Owner] = [:]
        for (index, target) in targets.enumerated() {
            let start = now()
            guard start < deadline else { break }
            let slice = (deadline - start) / Double(targets.count - index)
            result[target.pid] = readOwner(target, start + slice)
        }
        return result
    }

    /// Different applications have independent AX connections. Read a bounded
    /// number together, keeping every connection and AX window on its own lane.
    /// The full opening and closing CG/Space boundaries still bracket all lanes.
    static func scheduleIndependentOwners(_ targets: [Target], deadline: Double,
        now: @escaping @Sendable () -> Double,
        readOwner: @escaping @Sendable (Target, Double) -> Owner?) -> [Int32: Owner] {
        guard targets.count > 1, Set(targets.map(\.pid)).count == targets.count else {
            return schedule(targets, deadline: deadline, now: now, readOwner: readOwner)
        }
        final class Results: @unchecked Sendable {
            private let lock = NSLock()
            private var owners = [Int32: Owner]()
            func merge(_ next: [Int32: Owner]) {
                lock.lock(); defer { lock.unlock() }
                owners.merge(next, uniquingKeysWith: { _, last in last })
            }
            func finish() -> [Int32: Owner] {
                lock.lock(); defer { lock.unlock() }
                return owners
            }
        }
        let result = Results(), lanes = min(4, targets.count)
        DispatchQueue.concurrentPerform(iterations: lanes) { lane in
            let assigned = stride(from: lane, to: targets.count, by: lanes).map { targets[$0] }
            let observed = autoreleasepool {
                schedule(assigned, deadline: deadline, now: now, readOwner: readOwner)
            }
            result.merge(observed)
        }
        return result.finish()
    }

    private static func rotated<T>(_ array: [T], revision: UInt64) -> [T] {
        guard array.count > 1 else { return array }
        let first = Int(revision % UInt64(array.count))
        return Array(array[first...]) + array[..<first]
    }

    static func read(targets: [Target], revision: UInt64, deadline: Double, frameNumbers: Set<UInt32> = []) -> [Int32: Owner] {
        let clock = ProcessInfo.processInfo
        return scheduleIndependentOwners(rotated(targets, revision: revision), deadline: deadline, now: { clock.systemUptime }) {
            readOwner($0, revision: revision, deadline: $1, includeFrame: !$0.numbers.isDisjoint(with: frameNumbers))
        }
    }

    private static func readOwner(_ target: Target, revision: UInt64, deadline: Double, includeFrame: Bool) -> Owner? {
        let clock = ProcessInfo.processInfo
        // Only the changed closing rows use this additional binding. Ordinary
        // reads already bracket AX with the two original CG owner generations.
        if let birth = target.birth, Reader.OwnerProcessRead.read(target.pid).liveBirth != birth { return nil }
        func setTimeout(_ element: AXUIElement, until limit: Double) -> Bool {
            let remaining = limit - clock.systemUptime
            guard remaining > 0 else { return false }
            return AXUIElementSetMessagingTimeout(element, Float(min(0.05, remaining))) == .success
        }

        let app = AXUIElementCreateApplication(target.pid)
        guard let windows = AXWindowList.read(app, limit: 128, canRead: { setTimeout(app, until: deadline) }).windows else { return nil }
        var attributes = [kAXRoleAttribute, kAXSubroleAttribute, kAXMinimizedAttribute, "AXFullScreen", kAXModalAttribute]
        if includeFrame { attributes += [kAXPositionAttribute, kAXSizeAttribute] }
        var result = readRows(rotated(windows, revision: revision), wanted: target.numbers, deadline: deadline,
                        now: { clock.systemUptime }, number: { window, limit in
            var pid: pid_t = 0
            guard setTimeout(window, until: limit), AXUIElementGetPid(window, &pid) == .success, pid == target.pid,
                  setTimeout(window, until: limit) else { return nil }
            return AdmissionAXRead.windowNumber(window, beforeFallback: { setTimeout(window, until: limit) })
        }, role: { window, limit in
            var values: CFArray?
            guard setTimeout(window, until: limit),
                  AXUIElementCopyMultipleAttributeValues(window, attributes as CFArray, [], &values) == .success,
                  let fields = values as? [Any], fields.count == attributes.count else { return nil }
            let role = fields[0] as? String, subrole = fields[1] as? String
            let ordinary: Bool?
            if (fields[4] as? Bool) == true { ordinary = false }
            else if let role, let subrole { ordinary = role == kAXWindowRole && subrole == kAXStandardWindowSubrole }
            else { ordinary = nil }
            var frame: Rect?
            if includeFrame, CFGetTypeID(fields[5] as CFTypeRef) == AXValueGetTypeID(),
               CFGetTypeID(fields[6] as CFTypeRef) == AXValueGetTypeID() {
                var origin = CGPoint.zero, size = CGSize.zero
                if AXValueGetValue(fields[5] as! AXValue, .cgPoint, &origin),
                   AXValueGetValue(fields[6] as! AXValue, .cgSize, &size) {
                    let rect = Rect(origin.x, origin.y, size.width, size.height)
                    if rect.isValid { frame = rect }
                }
            }
            return Self(ordinary: ordinary, minimized: fields[2] as? Bool, fullscreen: fields[3] as? Bool, frame: frame)
        })
        if let birth = target.birth, Reader.OwnerProcessRead.read(target.pid).liveBirth != birth { return nil }
        result.birth = target.birth
        return result
    }

    static func readRows<Row>(_ rows: [Row], wanted: Set<UInt32>, deadline: Double, now: () -> Double,
                              number: (Row, Double) -> UInt32?, role: (Row, Double) -> Self?) -> Owner {
        var snapshot = Owner()
        for (index, row) in rows.enumerated() {
            let start = now()
            guard start < deadline else { snapshot.everyNumberKnown = false; break }
            let limit = start + (deadline - start) / Double(rows.count - index)
            guard let n = number(row, limit) else { snapshot.everyNumberKnown = false; continue }
            guard snapshot.windowNumbers.insert(n).inserted else {
                snapshot.everyNumberKnown = false
                if wanted.contains(n) { snapshot.windows[n] = Self(ordinary: false, minimized: nil, fullscreen: nil) }
                continue
            }
            guard wanted.contains(n) else { continue }
            guard now() < limit, let result = role(row, limit), now() <= limit else {
                snapshot.allRolesRead = false
                snapshot.windows[n] = Self(ordinary: nil, minimized: nil, fullscreen: nil)
                continue
            }
            if result.ordinary == nil || (result.ordinary == true && result.minimized == nil) { snapshot.allRolesRead = false }
            snapshot.windows[n] = result
        }
        return snapshot
    }
}
