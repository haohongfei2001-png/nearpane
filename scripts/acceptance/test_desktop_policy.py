import unittest
from unittest.mock import patch
import desktop_policy as policy


class DesktopTests(unittest.TestCase):
    @patch.object(policy, "shared_mac", return_value=True)
    def test_audited_background_and_listing_only_on_shared_desktop(self, _):
        policy.check_swift(["--no-parallel", "--filter", policy.BACKGROUND])
        policy.check_swift(["--list-tests"])
        policy.check_swift(["--filter", "CopyBetweenModulesTests|QuickNotesShutdownTests"])
        policy.check_swift(["--filter", "LaunchRecoveryTests"])
        policy.check_swift(["--filter", "ManualVoiceInsertionTests|VoiceArchiveUndoTests"])
        for args in ([], ["--filter", "NearpaneUITests"], ["--filter", "VoiceArchiveTests"], ["--filter", "ScreenshotArchiveScrollTests"], ["--filter", "CopyBetweenModulesTests|.*"], ["--filter", "CopyBetweenModulesTests|"], ["-Xswiftc", "-h"], ["--", "--list-tests"], ["--filter", policy.BACKGROUND, "--filter=Other"]):
            with self.assertRaises(SystemExit) as stopped:
                policy.check_swift(args)
            self.assertEqual(stopped.exception.code, policy.DEFERRED)

    @patch.object(policy, "shared_mac", return_value=False)
    def test_hosted_display_keeps_original_suite(self, _):
        policy.check_swift([])
        policy.require_isolated()

    def test_resume_and_display_loss(self):
        watch = object.__new__(policy.SecondarySession)
        watch.started = 10
        watch.clock = lambda: 12
        watch.layout = (1, 2)
        watch.current = lambda: (1, 2)
        watch.idle = lambda *_: 8
        self.assertFalse(watch.resumed())
        watch.idle = lambda *_: 1
        self.assertTrue(watch.resumed())
        watch.idle = lambda *_: 8
        watch.current = lambda: (2, 1)
        self.assertTrue(watch.resumed())
        watch.current = lambda: watch.layout
        watch.idle = lambda *_: float("nan")
        self.assertTrue(watch.resumed())


if __name__ == "__main__":
    unittest.main()
