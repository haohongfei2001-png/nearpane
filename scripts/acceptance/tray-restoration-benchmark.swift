// Isolated order/visibility benchmark. No files, windows or real library involved.
// xcrun swiftc -O Sources/NearpaneTray/TraySequence.swift \
//   scripts/acceptance/tray-restoration-benchmark.swift -o "$TMPDIR/np-restoration"
import Foundation

@main
private enum RestorationBenchmark {
    // 134 retained each restored item individually. Keep the pre-change
    // sequence computation here for same-process comparisons on shallow clones.
    static func previous(_ current: [UUID], _ restored: [UUID], _ all: [UUID],
                         _ visible: Set<UUID>) -> [UUID] {
        var ids = current
        for id in restored where visible.contains(id) {
            let retained = Set(ids).union([id])
            ids = Array(all.filter { retained.contains($0) }.suffix(4))
        }
        return ids
    }

    static func sample(_ count: Int, _ batch: Int, oldest: Bool = false) -> [String: Any] {
        let all = (0..<count).map { _ in UUID() }
        let candidates = oldest ? all.prefix(batch) : all.dropLast().suffix(batch)
        let restored = Array(candidates.reversed())
        let newest = [all[count - 1]]
        let visible = Set(restored + newest)
        let expected = Array(all.filter { visible.contains($0) }.suffix(4))
        var initial = TraySequence()
        initial.update(chronology: all, eligible: Set(newest))
        func measure(_ operation: () -> [UUID]) -> UInt64 {
            let start = DispatchTime.now().uptimeNanoseconds
            let result = operation()
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            precondition(result == expected, "Restoration returned different files or order")
            return elapsed
        }
        var before = [UInt64](), after = [UInt64]()
        for iteration in 0..<33 {
            // Alternate order and discard the warm-up pair.
            for old in [iteration.isMultiple(of: 2), !iteration.isMultiple(of: 2)] {
                let elapsed = measure {
                    if old { return previous(initial.defaultIDs, restored, all, visible) }
                    var sequence = initial
                    sequence.retainAfterFailures(Set(restored), chronology: all, eligible: visible)
                    return sequence.defaultIDs
                }
                if iteration > 0 {
                    if old { before.append(elapsed) } else { after.append(elapsed) }
                }
            }
        }
        func stats(_ observations: [UInt64]) -> [String: UInt64] {
            let sorted = observations.sorted()
            return ["p50_ns": sorted[15], "p95_ns": sorted[30]]
        }
        return ["items": count, "restored": batch, "oldest": oldest, "repetitions": before.count,
                "previous": stats(before), "batched": stats(after)]
    }

    static func main() throws {
        let samples = [16, 1_000, 10_000].flatMap { count in
            [sample(count, 1), sample(count, min(128, count - 1)),
             sample(count, 1, oldest: true), sample(count, min(128, count - 1), oldest: true)]
        }
        let output: [String: Any] = ["operation": "tray-sequence-retention-only",
                                     "os": ProcessInfo.processInfo.operatingSystemVersionString,
                                     "measurements": samples]
        let data = try JSONSerialization.data(withJSONObject: output, options: [.sortedKeys, .prettyPrinted])
        print(String(decoding: data, as: UTF8.self))
    }
}
