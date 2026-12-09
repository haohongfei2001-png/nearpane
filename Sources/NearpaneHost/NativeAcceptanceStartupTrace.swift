#if canImport(RiftletCore) && canImport(SaytileKit)
import Foundation
#if DEBUG
import Darwin
#endif

extension NativeAcceptanceSession {
    /// Called only after the executable-bound acceptance directory was validated.
    /// Diagnostics must survive a stalled AppKit launch and buffered stdout.
    func traceStartup(_ phase: StaticString) {
        #if DEBUG
        let row: [String: Any] = [
            "phase": String(describing: phase),
            "pid": getpid(),
            "isMainThread": Thread.isMainThread,
            "time": Date().timeIntervalSince1970,
            "uptime": ProcessInfo.processInfo.systemUptime
        ]
        let path = directory.appendingPathComponent("app-startup.jsonl").path
        let descriptor = open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else {
            FileHandle.standardError.write(Data("Native startup trace open failed (errno \(errno)).\n".utf8))
            return
        }
        let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? output.close() }
        do {
            let bytes = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
            try output.write(contentsOf: bytes + Data([10]))
            try output.synchronize()
        } catch {
            FileHandle.standardError.write(Data("Native startup trace write failed (code \((error as NSError).code)).\n".utf8))
        }
        #endif
    }
}
#endif
