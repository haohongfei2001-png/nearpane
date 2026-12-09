import Foundation
for size in [2_000, 8_000, 16_000] {
    let base = Array(String(repeating: "abcdefgh ", count: size / 9).unicodeScalars)
    let latest = Array(String(repeating: "UVWXYZ01 ", count: size / 9).unicodeScalars)
    let start = ContinuousClock.now
    let change = latest.difference(from: base)
    let elapsed = start.duration(to: .now)
    print("scalars=\(base.count), changes=\(change.count), elapsed=\(elapsed)")
    fflush(stdout)
    if elapsed > .seconds(1) { break }
}
