"""Run the hover gate without creating an application or posting input."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


HERE = Path(__file__).resolve().parent


@unittest.skipUnless(sys.platform == "darwin", "AppKit types are required")
class WallpaperInputTests(unittest.TestCase):
    def test_original_window_pointer_and_verified_blank_are_all_required(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            test = root / "test.swift"
            test.write_text("""
import AppKit
@main struct Test {
    @MainActor static func main() {
        for original in [0, 37] {
            for current in [0, 37, 38] {
                for pointer in [false, true] {
                    for blank in [false, true] {
                        let sample = ["pointerAtPoint": pointer, "verifiedBlank": blank]
                        let result = WallpaperInputProbe.stableTarget(before: original, observed: current, sample: sample)
                        precondition(result == (original == 37 && current == 37 && pointer && blank))
                    }
                }
            }
        }
        precondition(!WallpaperInputProbe.stableTarget(before: 37, observed: 37, sample: [:]))
        let original: [String: Any] = ["read": true, "onscreen": true, "number": 37, "pid": pid_t(45),
                                        "layer": Int(CGWindowLevelForKey(.desktopIconWindow))]
        let surface = WallpaperInputProbe.Surface(original, birth: 1234)!
        precondition(WallpaperInputProbe.Surface(original, birth: 1234) == surface)
        precondition(WallpaperInputProbe.Surface(original, birth: 5678) != surface)
        precondition(WallpaperInputProbe.Surface(original, birth: nil) == nil)
        let uuid = UUID(), desktop: [String: Any] = ["id64": UInt64(12), "type": 0, "uuid": uuid.uuidString]
        precondition(WallpaperInputProbe.ordinaryDesktopUUID(current: desktop, record: desktop) == uuid)
        precondition(WallpaperInputProbe.ordinaryDesktopUUID(current: desktop, record: nil) == nil)
        for (key, value): (String, Any) in [("id64", UInt64(1)), ("type", 4), ("uuid", UUID().uuidString)] {
            var replaced = desktop
            replaced[key] = value
            precondition(WallpaperInputProbe.ordinaryDesktopUUID(current: desktop, record: replaced) == nil)
        }
        for (key, value): (String, Any) in [("number", 38), ("pid", pid_t(99)), ("onscreen", false),
                                            ("read", false), ("layer", 0)] {
            var changed = original
            changed[key] = value
            precondition(WallpaperInputProbe.Surface(changed, birth: 1234) != surface)
        }
        let point = CGPoint(x: 30, y: 30)
        let finder: [String: Any] = [kCGWindowOwnerPID as String: Int32(37), kCGWindowLayer as String: 0,
                                     kCGWindowBounds as String: CGRect(x: 10, y: 10, width: 50, height: 40).dictionaryRepresentation]
        precondition(!WallpaperRevealMonitor.finderDocumentsClear(nil, pid: 37, point: point))
        precondition(!WallpaperRevealMonitor.finderDocumentsClear([], pid: 37, point: point))
        precondition(!WallpaperRevealMonitor.finderDocumentsClear([finder], pid: 37, point: point))
        precondition(WallpaperRevealMonitor.finderDocumentsClear([finder], pid: 37, point: CGPoint(x: 120, y: 80)))
        precondition(!WallpaperRevealMonitor.finderDocumentsClear([[kCGWindowOwnerPID as String: Int32(37)]], pid: 37, point: point))
        precondition(WallpaperRevealMonitor.finderDocumentsClear([finder], pid: 38, point: point))
        for receiver: Int64 in [-1, 0, 37, 38, Int64(UInt32.max) + 1] {
            for underPointer: Int64 in [-1, 0, 37, 38, Int64(UInt32.max) + 1] {
                let original = WallpaperRevealMonitor.finderEventWindow(receiver: receiver, underPointer: underPointer)
                precondition(original == ((receiver == 37 || receiver == 38) && receiver == underPointer ? receiver : nil))
            }
        }
    }
}
""")
            binary = root / "test"
            subprocess.run(["xcrun", "swiftc", "-parse-as-library",
                            HERE.parents[2] / "Sources/NearpaneUI/WallpaperRevealMonitor.swift",
                            HERE / "wallpaper-input-probe.swift", test, "-o", binary], check=True)
            subprocess.run([binary], check=True)
