// Private snapshots and per-key compare-and-restore for the unchanged public App identity.
// Build: swiftc -parse-as-library public-000-preferences.swift -o public-000-preferences
// Usage: public-000-preferences snapshot /absolute/new-before.plist
//        public-000-preferences snapshot /absolute/new-after.plist
//        public-000-preferences restore /absolute/before.plist /absolute/after.plist
// Run with Nearpane normally exited and without home/preference environment overrides.
// Missing keys in each complete scope map mean absent values, not registration defaults.
// CFPreferences has no atomic cross-process CAS: keep all writers stopped throughout.
// Never prints values, replaces a whole domain, writes preference files, or resets TCC.
import AppKit
import CoreFoundation
import Darwin

private struct Refusal: Error { let reason: String; init(_ reason: String) { self.reason = reason } }

@main @MainActor struct PublicReleasePreferences {
    static let domain = "com.holdsnow.nearpane.alpha"
    static let maximumSnapshotBytes = 16 * 1024 * 1024

    enum Scope: String, CaseIterable {
        case anyHost, currentHost
        var host: CFString { self == .anyHost ? kCFPreferencesAnyHost : kCFPreferencesCurrentHost }
    }
    struct Snapshot {
        let createdAt: Date
        let values: [String: [String: Any]]
    }

    static func requireStopped() throws {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: domain).isEmpty else {
            throw Refusal("nearpaneMustBeNormallyExited")
        }
    }

    static func read(_ scope: Scope) throws -> [String: Any] {
        guard CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, scope.host),
              let values = CFPreferencesCopyMultiple(nil, domain as CFString,
                                                    kCFPreferencesCurrentUser, scope.host) as? [String: Any] else {
            throw Refusal("preferencesReadOrSynchronizeFailed")
        }
        return values
    }

    // Preserve absence and property-list types, including Bool versus numeric 0/1.
    static func equal(_ lhs: Any?, _ rhs: Any?) -> Bool {
        guard let lhs else { return rhs == nil }
        guard let rhs, CFGetTypeID(lhs as CFTypeRef) == CFGetTypeID(rhs as CFTypeRef) else { return false }
        if let left = lhs as? [String: Any], let right = rhs as? [String: Any] {
            guard left.count == right.count else { return false }
            for (key, value) in left { if !equal(value, right[key]) { return false } }
            return true
        }
        if let left = lhs as? [Any], let right = rhs as? [Any] {
            guard left.count == right.count else { return false }
            for index in left.indices { if !equal(left[index], right[index]) { return false } }
            return true
        }
        return CFEqual(lhs as CFTypeRef, rhs as CFTypeRef)
    }

    static func absolutePath(_ value: String) throws -> String {
        guard value.hasPrefix("/"), !value.utf8.contains(0) else { throw Refusal("absoluteSnapshotPathRequired") }
        return value
    }

    static func save(_ path: String, receipt: inout [String: Any]) throws {
        var scopes: [String: [String: Any]] = [:]
        var summary: [[String: Any]] = []
        for scope in Scope.allCases {
            let values = try read(scope)
            scopes[scope.rawValue] = values
            summary.append(["scope": scope.rawValue, "keys": values.keys.sorted(),
                            "count": values.count, "emptyOrAbsent": values.isEmpty])
        }
        let payload: [String: Any] = ["schema": 1, "domain": domain, "user": "currentUser",
            "uid": getuid(), "hostName": ProcessInfo.processInfo.hostName, "createdAt": Date(),
            "missingKeysAreAbsent": true, "scopeValues": scopes]
        let data = try PropertyListSerialization.data(fromPropertyList: payload, format: .binary, options: 0)
        guard data.count <= maximumSnapshotBytes else { throw Refusal("snapshotTooLarge") }
        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard fd >= 0 else { throw Refusal("snapshotMustBeNewPrivateFile") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        receipt["snapshotCreated"] = true
        guard fchmod(fd, mode_t(0o600)) == 0 else { throw Refusal("snapshotPermissionsFailed") }
        try file.write(contentsOf: data)
        guard fsync(fd) == 0 else { throw Refusal("snapshotFlushFailed") }
        receipt["snapshot"] = path
        receipt["scopes"] = summary
        receipt["mode"] = "0600"
    }

    static func load(_ path: String) throws -> Snapshot {
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Refusal("snapshotReadFailed") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var before = stat(), after = stat()
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
              before.st_uid == getuid(), before.st_nlink == 1, before.st_mode & 0o777 == 0o600,
              before.st_size > 0, before.st_size <= maximumSnapshotBytes else { throw Refusal("snapshotNotPrivateRegularFile") }
        let data = try file.read(upToCount: Int(before.st_size) + 1) ?? Data()
        guard data.count == before.st_size, fstat(fd, &after) == 0,
              before.st_dev == after.st_dev, before.st_ino == after.st_ino, before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
              before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else { throw Refusal("snapshotChangedWhileReading") }
        guard let payload = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              payload["schema"] as? Int == 1, payload["domain"] as? String == domain,
              payload["user"] as? String == "currentUser", (payload["uid"] as? NSNumber)?.uint32Value == getuid(),
              payload["hostName"] as? String == ProcessInfo.processInfo.hostName,
              payload["missingKeysAreAbsent"] as? Bool == true, let date = payload["createdAt"] as? Date,
              let scopes = payload["scopeValues"] as? [String: [String: Any]],
              Set(scopes.keys) == Set(Scope.allCases.map(\.rawValue)) else { throw Refusal("snapshotIdentityOrFormatMismatch") }
        return Snapshot(createdAt: date, values: scopes)
    }

    static func restore(_ before: Snapshot, _ after: Snapshot, receipt: inout [String: Any]) throws -> Int32 {
        guard before.createdAt <= after.createdAt else { throw Refusal("snapshotOrderInvalid") }
        var results: [[String: Any]] = []
        var issued = 0, restored = 0, conflicts = 0, failed = 0, unchanged = 0
        receipt["atomicCrossProcessCAS"] = false
        defer {
            receipt["results"] = results
            receipt["counts"] = ["unchanged": unchanged, "changedConsidered": results.count, "writesIssued": issued,
                                 "restored": restored, "conflicts": conflicts, "failed": failed]
        }
        for scope in Scope.allCases {
            let original = before.values[scope.rawValue]!, candidate = after.values[scope.rawValue]!
            for key in Set(original.keys).union(candidate.keys).sorted() {
                if equal(original[key], candidate[key]) { unchanged += 1; continue }
                try requireStopped()
                let current = try read(scope)
                if !equal(current[key], candidate[key]) {
                    conflicts += 1
                    results.append(["scope": scope.rawValue, "key": key, "result": "conflictSkipped"])
                    continue
                }
                try requireStopped()
                let value = original[key]
                results.append(["scope": scope.rawValue, "key": key, "result": "writeIssuedAwaitingReadback"])
                let resultIndex = results.count - 1
                if let value {
                    CFPreferencesSetValue(key as CFString, value as CFPropertyList, domain as CFString,
                                          kCFPreferencesCurrentUser, scope.host)
                } else {
                    CFPreferencesSetValue(key as CFString, nil, domain as CFString, kCFPreferencesCurrentUser, scope.host)
                }
                issued += 1
                receipt["writesIssued"] = issued
                let synchronized = CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, scope.host)
                if !synchronized {
                    failed += 1
                    results[resultIndex]["result"] = "synchronizeFailed"
                    throw Refusal("restoreSynchronizeFailedNoFurtherWrites")
                }
                let readback = try read(scope)
                if equal(readback[key], value) {
                    restored += 1
                    results[resultIndex]["result"] = value == nil ? "restoredAbsence" : "restoredValue"
                } else {
                    failed += 1
                    results[resultIndex]["result"] = "readbackMismatch"
                }
            }
        }
        return failed > 0 ? 4 : (conflicts > 0 ? 3 : 0)
    }

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        var receipt: [String: Any] = ["schema": 1, "domain": domain, "command": args.first ?? "",
            "startedAt": ISO8601DateFormatter().string(from: Date()), "writesIssued": 0]
        var status: Int32 = 2
        do {
            let environment = ProcessInfo.processInfo.environment
            guard getuid() == geteuid(), environment["CFFIXED_USER_HOME"] == nil,
                  environment["__CFPREFERENCES_AVOID_DAEMON"] == nil,
                  environment["CFPREFERENCES_AVOID_DAEMON"] == nil else { throw Refusal("unmodifiedPreferenceEnvironmentRequired") }
            try requireStopped()
            if args.count == 2, args[0] == "snapshot" {
                try save(absolutePath(args[1]), receipt: &receipt)
                status = 0
            } else if args.count == 3, args[0] == "restore" {
                let before = try load(absolutePath(args[1])), after = try load(absolutePath(args[2]))
                status = try restore(before, after, receipt: &receipt)
            } else { throw Refusal("arguments") }
        } catch { receipt["reason"] = (error as? Refusal)?.reason ?? "nativeErrorValuesOmitted" }
        receipt["ok"] = status == 0
        receipt["exitStatus"] = status
        receipt["finishedAt"] = ISO8601DateFormatter().string(from: Date())
        if let data = try? JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys]) {
            FileHandle.standardOutput.write(data + Data([10]))
        }
        exit(status)
    }
}
