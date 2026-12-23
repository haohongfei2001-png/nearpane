#!/usr/bin/env python3
"""Offline fixtures. No host, GUI, Swift tools or kernel access required."""
from argparse import Namespace
import json
from pathlib import Path
import runpy
import unittest

tool = runpy.run_path(str(Path(__file__).with_name("resource-budget.py")))
MIB = tool["MIB"]
Meter = tool["Meter"]


def row(pid, cpu, ram, reaped=0, birth=101, exit_mach=0):
    return dict(pid=pid, parent=1 if pid == 2 else 2, uid=501, birthSec=birth,
                birthUsec=20, startMach=birth, exitMach=exit_mach,
                executable="/Users/private/NearpaneHost" if pid == 2 else
                "/Users/private/Nearpane Dot.app/Contents/MacOS/Electron",
                userTicks=cpu, systemTicks=0, reapedChildUserTicks=reaped,
                reapedChildSystemTicks=0, footprintBytes=ram * MIB, residentBytes=ram * MIB)


def snapshot(second, *rows):
    ticks = second * 10**9
    return dict(beginMach=ticks - 1, endMach=ticks, timebaseNumerator=1,
                timebaseDenominator=1, retries=0, processes=list(rows))


def energy(second, nj, pid=2):
    return second, dict(pid=pid, start=101000020, energyNanojoules=nj)


def check(report, **limits):
    args = dict.fromkeys(tool["BUDGETS"])
    args.update(limits)
    return tool["judge"](report, Namespace(**args))


class ResourceBudgetTests(unittest.TestCase):
    def test_reaped_child_peak_and_privacy(self):
        m = Meter()
        m.add(snapshot(1, row(2, 0, 40)))
        m.add(snapshot(2, row(2, 10000000, 45), row(3, 80000000, 80)))
        m.add(snapshot(3, row(2, 20000000, 55, reaped=80000000)))
        report = m.report(energy(1, 100), energy(3, 8000100))
        self.assertEqual(report["hostCPUPercent"], 1)
        self.assertAlmostEqual(report["familyCPUPercent"], 5)
        self.assertEqual(report["hostEstimatedMilliwatts"], 4)
        self.assertEqual(report["familyGrowthMiB"], 15)
        self.assertEqual(report["familyPeakMiB"], 125)
        self.assertEqual(report["embeddedDotSamples"], 1)
        self.assertEqual(report["embeddedDotPeakMiB"], 80)
        self.assertEqual(report["maxLiveChildren"], 1)
        self.assertEqual(check(report), 0)
        self.assertEqual(report["status"], "MEASURED")
        self.assertEqual(check(report, max_cpu=4, max_footprint_mib=124, max_host_mw=3), 1)
        self.assertEqual(len(report["exceeded"]), 3)
        self.assertEqual(check(report, max_growth_mib=15), 0)
        self.assertEqual(report["status"], "PASS")
        for forbidden in ("pid", "private", "executable", "birth", "Users", "uid"):
            self.assertNotIn(forbidden, json.dumps(report))

    def test_unclassified_child_cannot_meet_no_embedded_dot_budget(self):
        m = Meter()
        m.add(snapshot(1, row(2, 1, 30)))
        unknown = row(3, 1, 20)
        unknown.pop("executable")
        m.add(snapshot(2, row(2, 2, 40), unknown))
        report = m.report(energy(1, 1), energy(2, 2))
        self.assertEqual(check(report, max_dot_mib=0), 2)
        self.assertEqual(report["unavailable"], ["embeddedDotPeakMiB"])
        self.assertEqual(check(report, max_footprint_mib=60), 0)

    def test_unreaped_exit_excludes_stale_memory(self):
        m = Meter()
        m.add(snapshot(1, row(2, 1, 50)))
        m.add(snapshot(2, row(2, 2, 40), row(3, 1, 150, exit_mach=44)))
        report = m.report(energy(1, 0), energy(2, 0))
        self.assertEqual(report["familyPeakMiB"], 50)
        self.assertEqual(report["embeddedDotSamples"], 0)
        self.assertEqual(report["familyGrowthMiB"], -10)
        self.assertIsNone(report["hostEstimatedMilliwatts"])
        self.assertEqual(check(report, max_host_mw=8), 2)
        self.assertEqual(report["status"], "INCOMPLETE")

    def test_rejects_pid_reuse_counter_loss_and_short_run(self):
        for changed in (row(2, 10, 20, birth=102), row(2, 4, 20), row(2, 10, 20, exit_mach=2)):
            m = Meter()
            m.add(snapshot(1, row(2, 5, 20)))
            with self.assertRaises(ValueError):
                m.add(snapshot(2, changed))
            with self.assertRaises(ValueError):
                m.report(energy(1, 2), energy(2, 3))
        m.add(snapshot(2, row(2, 7, 20)))
        for last in (energy(2, 0), energy(2, 5, 3), energy(1, 3)):
            with self.assertRaises(ValueError):
                m.report(energy(1, 1), last)


if __name__ == "__main__":
    unittest.main()
