"""Synthetic process observations only. Never launch, inspect or stop a player."""
import signal
import subprocess
import unittest
from unittest.mock import patch

import native_player as probe


class PlayerExitTests(unittest.TestCase):
    def test_missing_or_ambiguous_setup_cannot_prove_exit(self):
        for owned in (set(), {42, 73}):
            result = {"status": "BLOCKED"}
            with patch.object(probe, "music_pids") as inspect, patch.object(probe.os, "kill") as kill:
                probe.finish_player(result, owned)
                inspect.assert_not_called()
                kill.assert_not_called()
            self.assertIsNone(result["musicExited"])

    def test_clean_exit_and_replacement_are_distinct(self):
        for live in (set(), {73}):
            result = {"status": "PASS"}
            with patch.object(probe, "music_pids", return_value=live), patch.object(probe.os, "kill") as kill:
                probe.finish_player(result, {42})
                kill.assert_not_called()
            self.assertEqual(result["musicExited"], not live)
            self.assertEqual(result["status"], "FAIL" if live else "PASS")
            self.assertEqual(result["otherMusicObserved"], bool(live))

    def test_cleanup_never_counts_as_normal_exit_or_signals_a_peer(self):
        result = {"status": "FAIL", "reason": "Player exit blocked"}
        with patch.object(probe, "music_pids", side_effect=[{42, 73}, {73}, {73}]), patch.object(probe.os, "kill") as kill:
            probe.finish_player(result, {42})
            kill.assert_called_once_with(42, signal.SIGTERM)
        self.assertTrue(result["originalMusicGoneAfterCleanup"])
        self.assertTrue(result["originalMusicStillRunning"])
        self.assertFalse(result["musicExited"])
        self.assertEqual(result["reason"], "Player exit blocked")

    def test_invalid_census_does_not_look_like_an_empty_desktop(self):
        for code, output in ((2, ""), (0, ""), (0, "not-a-pid"), (0, "0"), (1, "42")):
            with patch.object(probe.subprocess, "run", return_value=subprocess.CompletedProcess([], code, output)):
                with self.assertRaises(RuntimeError):
                    probe.music_pids()
        with patch.object(probe.subprocess, "run", return_value=subprocess.CompletedProcess([], 1, "")):
            self.assertEqual(probe.music_pids(), set())


if __name__ == "__main__":
    unittest.main()
