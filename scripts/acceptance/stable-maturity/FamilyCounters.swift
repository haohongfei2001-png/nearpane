// Read-only companion to ordinary-windows/ResourceCounters.swift.
// xcrun swiftc -O FamilyCounters.swift -o family-counters
// family-counters PID /exact/path/to/Host
// XNU kern_resource.c:update_rusage_info_child adds the reaped child's own AND
// its reaped descendants' CPU to the parent. task.c:task_power_info_locked uses
// rm_time_mach; report raw ticks and the actual machine timebase, not guessed ns.
// Sources: https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/kern_resource.c
//          https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/task.c
//          https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/proc_info.c
import Darwin
import Foundation

struct Reading: Codable {
    let pid: Int32, parent: Int32, uid: UInt32
    let birthSec: UInt64, birthUsec: UInt64, startMach: UInt64, exitMach: UInt64
    let executable: String?
    let userTicks: UInt64, systemTicks: UInt64
    let reapedChildUserTicks: UInt64, reapedChildSystemTicks: UInt64
    let residentBytes: UInt64, footprintBytes: UInt64
    func sameProcess(_ other: Self) -> Bool {
        pid == other.pid && parent == other.parent && uid == other.uid &&
        birthSec == other.birthSec && birthUsec == other.birthUsec && startMach == other.startMach
    }
}
enum Unstable: Error { case process, children, rollup }

func identity(_ pid: Int32) throws -> proc_bsdinfo {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout.size(ofValue: info))
    // XNU proc_info.c enables zombie lookup for this flavor when arg != 0.
    // An exited but unreaped child has final CPU, not yet in its parent's rollup.
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 1, &info, size) == size,
          info.pbi_pid == UInt32(pid) else { throw Unstable.process }
    return info
}
func reading(_ pid: Int32) throws -> Reading {
    let before = try identity(pid)
    var usage = rusage_info_v4()
    let rc = withUnsafeMutablePointer(to: &usage) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
        }
    }
    var path = [CChar](repeating: 0, count: 4096)
    let pathSize = proc_pidpath(pid, &path, UInt32(path.count))
    let after = try identity(pid)
    guard rc == 0, before.pbi_start_tvsec == after.pbi_start_tvsec,
          before.pbi_start_tvusec == after.pbi_start_tvusec,
          before.pbi_ppid == after.pbi_ppid, before.pbi_uid == after.pbi_uid
    else { throw Unstable.process }
    return Reading(pid: pid, parent: Int32(after.pbi_ppid), uid: after.pbi_uid,
                   birthSec: after.pbi_start_tvsec, birthUsec: after.pbi_start_tvusec,
                   startMach: usage.ri_proc_start_abstime, exitMach: usage.ri_proc_exit_abstime,
                   executable: pathSize > 0 ? String(cString: path) : nil,
                   userTicks: usage.ri_user_time, systemTicks: usage.ri_system_time,
                   reapedChildUserTicks: usage.ri_child_user_time,
                   reapedChildSystemTicks: usage.ri_child_system_time,
                   residentBytes: usage.ri_resident_size, footprintBytes: usage.ri_phys_footprint)
}
func children(_ pid: Int32) throws -> [Int32] {
    var pids = [Int32](repeating: 0, count: 256)
    // libproc's proc_listchildpids returns a PID COUNT; proc_listpids returns bytes.
    let count = proc_listchildpids(pid, &pids, Int32(pids.count * MemoryLayout<Int32>.size))
    guard count >= 0, count < pids.count else { throw Unstable.children }
    let result = pids.prefix(Int(count)).filter { $0 > 0 }.sorted()
    guard Set(result).count == result.count else { throw Unstable.children }
    return result
}
func family(_ pid: Int32, parent: Int32? = nil, depth: Int = 0) throws -> [Reading] {
    guard depth < 16 else { throw Unstable.children }
    let before = try reading(pid), initial = try children(pid)
    guard parent == nil || before.parent == parent else { throw Unstable.process }
    var descendants = [Reading]()
    for child in initial {
        descendants += try family(child, parent: pid, depth: depth + 1)
        guard descendants.count < 256 else { throw Unstable.children }
    }
    let final = try children(pid), after = try reading(pid)
    // Retry the entire tree if a child was reaped during traversal. Otherwise
    // counting its own CPU AND the parent's newer child rollup would double count.
    guard initial == final, before.sameProcess(after),
          before.reapedChildUserTicks == after.reapedChildUserTicks,
          before.reapedChildSystemTicks == after.reapedChildSystemTicks
    else { throw Unstable.rollup }
    return [after] + descendants
}
struct Snapshot: Codable {
    let beginMach: UInt64, endMach: UInt64
    let timebaseNumerator: UInt32, timebaseDenominator: UInt32
    let retries: Int
    let processes: [Reading]
}
let args = Array(CommandLine.arguments.dropFirst())
guard args.count == 2, let pid = Int32(args[0]), pid > 1, args[1].hasPrefix("/") else { exit(2) }
var timebase = mach_timebase_info_data_t()
guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0 else { exit(2) }
for retry in 0..<8 {
    let begin = mach_absolute_time()
    do {
        let rows = try family(pid)
        guard let host = rows.first, host.uid == getuid(), host.executable == args[1], host.exitMach == 0
        else { exit(2) }
        let snapshot = Snapshot(beginMach: begin, endMach: mach_absolute_time(),
                                timebaseNumerator: timebase.numer, timebaseDenominator: timebase.denom,
                                retries: retry, processes: rows)
        print(String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self))
        exit(0)
    } catch { usleep(1000) }
}
fputs("Process tree changed or a kernel read failed in all 8 attempts; no partial totals emitted.\n", stderr)
exit(3)
