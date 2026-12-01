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
    }
}
""")
            binary = root / "test"
            subprocess.run(["xcrun", "swiftc", "-parse-as-library",
                            HERE.parents[2] / "Sources/NearpaneUI/WallpaperRevealMonitor.swift",
                            HERE / "wallpaper-input-probe.swift", test, "-o", binary], check=True)
            subprocess.run([binary], check=True)
