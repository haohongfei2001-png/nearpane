// Run separately so the allocator high-water mark belongs only to this copy.
// swiftc -O Sources/NearpaneHost/PersonalArchive.swift scripts/acceptance/stable-maturity/archive-memory.swift -o .build/archive-memory && .build/archive-memory
import Darwin
import Foundation

@main
enum ArchiveMemory {
    static func peak() -> Int {
        var usage = rusage()
        precondition(getrusage(RUSAGE_SELF, &usage) == 0)
        return usage.ru_maxrss
    }

    static func main() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: base) }
        let source = base.appendingPathComponent("source")
        let target = base.appendingPathComponent("destination")
        let media = "Riftlet/media/大文件.bin"
        let archive = PersonalArchive(root: source.appendingPathComponent("Nearpane"))
        for dir in [archive.root, source.appendingPathComponent("Riftlet/media"), target] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let file = source.appendingPathComponent(media)
        try Data().write(to: file)
        let writer = try FileHandle(forWritingTo: file)
        let block = 1024 * 1024
        let count = 128
        for i in 0..<count {
            try autoreleasepool { try writer.write(contentsOf: Data(repeating: UInt8(i), count: block)) }
        }
        try writer.close()
        let baseline = peak()
        let backup = try archive.backup(to: target)
        let recovered = try archive.recover(backup, to: target)
        let growth = peak() - baseline
        for root in [source, backup, recovered] {
            let reader = try FileHandle(forReadingFrom: root.appendingPathComponent(media))
            defer { try? reader.close() }
            for i in 0..<count {
                let bytes = try autoreleasepool { try reader.read(upToCount: block) }
                precondition(bytes == Data(repeating: UInt8(i), count: block))
            }
            let tail = try reader.read(upToCount: 1)
            precondition(tail?.isEmpty != false)
        }
        // Each of four digest passes streams 1 MiB blocks. Even together
        // they must not keep a full input file resident.
        precondition(growth < count * block, "Peak grew by \(growth) bytes")
        print("PASS verified \(count) MiB x 3, peak growth \(growth) bytes")
    }
}
