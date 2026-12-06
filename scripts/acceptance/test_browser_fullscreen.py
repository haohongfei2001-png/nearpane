"""Offline cleanup regressions; no browser, desktop or permission changes."""
import errno
import importlib.util
import itertools
from pathlib import Path
import signal
import subprocess
import unittest
from unittest.mock import Mock, patch


spec = importlib.util.spec_from_file_location("browser_fullscreen", Path(__file__).with_name("browser-fullscreen.py"))
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


def process(pid, uid=501, state="S"):
    return {"pid": pid, "uid": uid, "state": state, "started": "Sun Dec  6 12:00:00 2026"}


class CleanupTests(unittest.TestCase):
    def setUp(self):
        self.child = Mock(pid=100)
        self.child.poll.return_value = 0
        for target, options in [
            ("geteuid", {"return_value": 501}),
            ("killpg", {"side_effect": AssertionError("Never signal or probe a whole group")}),
            ("kill", {}),
        ]:
            patcher = patch.object(runner.os, target, **options)
            setattr(self, target, patcher.start())
            self.addCleanup(patcher.stop)
        for name, options in [("monotonic", {"side_effect": itertools.count(0, 20)}), ("sleep", {})]:
            patcher = patch.object(runner.time, name, **options)
            patcher.start()
            self.addCleanup(patcher.stop)

    def test_no_child_needs_no_process_query(self):
        with patch.object(runner, "group_members") as inspect:
            self.assertTrue(runner.stop_owned(None)["groupExited"])
            inspect.assert_not_called()

    def test_parent_gets_normal_termination_before_helper_signals(self):
        alive = True

        def terminate():
            nonlocal alive
            alive = False

        self.child.poll.side_effect = lambda: None if alive else 0
        self.child.terminate.side_effect = terminate
        with patch.object(runner, "group_members", return_value=[process(101, state="Z")]):
            result = runner.stop_owned(self.child)
        self.child.terminate.assert_called_once()
        self.kill.assert_not_called()
        self.assertTrue(result["groupExited"])
        self.assertEqual(result["zombiePIDs"], [101])

    def test_exited_parent_does_not_leave_its_live_helper(self):
        members = [process(101)]
        self.kill.side_effect = lambda *_: members.clear()
        with patch.object(runner, "group_members", side_effect=lambda _: list(members)):
            result = runner.stop_owned(self.child)
        self.child.terminate.assert_not_called()
        self.kill.assert_called_once_with(101, signal.SIGTERM)
        self.assertTrue(result["groupExited"])

    def test_permission_denied_is_not_evidence_of_exit(self):
        self.kill.side_effect = PermissionError(errno.EPERM, "Operation not permitted")
        with patch.object(runner, "group_members", return_value=[process(101)]):
            result = runner.stop_owned(self.child)
        self.assertFalse(result["groupExited"])
        self.assertTrue(result["forced"])
        self.assertEqual([p["pid"] for p in result["remainingProcesses"]], [101])
        self.assertEqual([e["errno"] for e in result["signalErrors"]], [errno.EPERM, errno.EPERM])

    def test_signal_denial_can_be_followed_by_independently_verified_exit(self):
        members = [process(101)]

        def denied(*_):
            members.clear()
            raise PermissionError(errno.EPERM, "Operation not permitted")

        self.kill.side_effect = denied
        with patch.object(runner, "group_members", side_effect=lambda _: list(members)):
            result = runner.stop_owned(self.child)
        self.assertTrue(result["groupExited"])
        self.assertEqual(len(result["signalErrors"]), 1)

    def test_foreign_user_and_reused_leader_are_never_signalled(self):
        for members in ([process(101, uid=0)], [process(100)]):
            with self.subTest(members=members), patch.object(runner, "group_members", return_value=members):
                self.assertFalse(runner.stop_owned(self.child)["groupExited"])
        self.kill.assert_not_called()

    def test_pid_replacement_is_rechecked_before_signal(self):
        initial = process(101)
        replacement = dict(initial, started="Sun Dec  6 12:01:00 2026")
        with patch.object(runner, "group_members", side_effect=[
                [initial], [initial], [replacement], [], []]):
            result = runner.stop_owned(self.child)
        self.assertTrue(result["groupExited"])
        self.kill.assert_not_called()

    def test_process_inspection_failure_stays_failed(self):
        for error in (subprocess.TimeoutExpired("ps", 5), ValueError("malformed process row")):
            with self.subTest(error=error), patch.object(runner, "group_members", side_effect=error):
                result = runner.stop_owned(self.child)
            self.assertFalse(result["groupExited"])
            self.assertIn("inspectionError", result)

    def test_process_table_selects_only_the_exact_group(self):
        table = ("100 100 501 S Sun Dec  6 12:00:00 2026\n"
                 "101 100 501 Z Sun Dec  6 12:00:00 2026\n"
                 "200 200 501 S Sun Dec  6 12:00:00 2026\n")
        with patch.object(runner.subprocess, "check_output", return_value=table):
            self.assertEqual([p["pid"] for p in runner.group_members(100)], [100, 101])
        with patch.object(runner.subprocess, "check_output", return_value=""):
            with self.assertRaises(RuntimeError):
                runner.group_members(100)


if __name__ == "__main__":
    unittest.main()
