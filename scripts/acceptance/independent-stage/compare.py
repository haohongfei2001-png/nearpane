#!/usr/bin/env python3
"""Same-runner ABBA measurements through an explicit native R4 scenario.

Code comparisons retain each donor's clean source pin and embedded worker.
Instrumentation comparisons run one identical sealed donor with diagnostic then
production trace policies. The current checkout supplies one common external
harness. Original failures remain failures; no result grants qualification.
"""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import plistlib
import re
import statistics
import subprocess
import sys
import uuid

from run import ROOT, TRACE_VARIABLES, atomic, runtime_checks, select_toolchain
from selection_timing import METRICS as SELECTION_METRICS

MEASUREMENT_SOURCE = "Sources/NearpaneUI/IndependentStageAcceptance.swift"
TRACE_POLICIES = {"code": {"A": "diagnostic", "B": "diagnostic"},
                  "instrumentation": {"A": "diagnostic", "B": "production"}}


def validate_comparison(bundles, comparison_kind, product_scenario, order="ABBA"):
    if comparison_kind not in TRACE_POLICIES: raise ValueError("unknownComparisonKind")
    if comparison_kind == "code":
        if bundles["A"]["revision"] == bundles["B"]["revision"]:
            raise ValueError("distinctBaselineAndCandidateRequired")
    else:
        donor = bundles["A"]
        if order != "ABBA": raise ValueError("instrumentationRequiresABBAOrder")
        if product_scenario != "switching": raise ValueError("instrumentationRequiresSwitchingMeasurement")
        if (donor != bundles["B"] or not Path(donor.get("app", "")).is_absolute()
                or not re.fullmatch(r"[0-9a-f]{40}", donor.get("revision", ""))
                or any(not re.fullmatch(r"[0-9a-f]{64}", donor.get(key, ""))
                       for key in ("hostSHA256", "workerSHA256", "infoSHA256"))):
            raise ValueError("instrumentationRequiresIdenticalSealedDonor")
    return dict(TRACE_POLICIES[comparison_kind])


def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def command(*arguments):
    return subprocess.check_output(arguments, cwd=ROOT, text=True).strip()


def host_identity():
    return {"boot": command("sysctl", "-n", "kern.bootsessionuuid"),
            "osBuild": command("sw_vers", "-buildVersion"), "architecture": platform.machine(),
            "hardware": command("sysctl", "-n", "hw.model"), "sip": command("csrutil", "status")}


def bundle_identity(app, revision):
    if not re.fullmatch(r"[0-9a-f]{40}", revision):
        raise ValueError("exactCommitSHARequired")
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if (info.get("NearpaneStageEngineSourceRevision") != revision
            or info.get("NearpaneStageEngineSourceState") != "clean"
            or info.get("NearpaneReadOnlyGuardianProtocol") is not None
            or info.get("NearpaneNativeMergeFixtureProtocol") is not None):
        raise ValueError("donorSourcePinOrProductKindMismatch")
    host = app / "Contents/MacOS" / info.get("CFBundleExecutable", "")
    worker = app / "Contents/Helpers/NearpaneSpacesEngine"
    if (host.parent != app / "Contents/MacOS" or not host.is_file() or host != host.resolve()
            or not worker.is_file() or worker != worker.resolve()
            or digest(worker) != info.get("NearpaneSpacesEngineSHA256")):
        raise ValueError("donorExecutableOrEmbeddedWorkerSealMismatch")
    if not all((app / "Contents/Resources" / resource).is_dir() for resource in
               ("Nearpane_SaytileKit.bundle", "Riftlet_RiftletAdapters.bundle")):
        raise ValueError("completeProductBundlesRequiredForComparison")
    return {"app": str(app), "revision": revision, "hostSHA256": digest(host),
            "workerSHA256": digest(worker), "infoSHA256": digest(app / "Contents/Info.plist")}


def finite_positive(value):
    return type(value) in (int, float) and math.isfinite(value) and value > 0


def singleton_samples(product, iterations):
    """Accept only matching externally pressed, double-confirmed cycle events."""
    expected = [f"singletonCycle/{index}" for index in range(1 + iterations * 3)]
    rows, rejected = {}, []
    events = product.get("events", [])
    if not isinstance(events, list): events = []
    events = [event for event in events if isinstance(event, dict)]
    for step in expected:
        pressed = [e for e in events if e.get("step") == step and e.get("phase") == "R4AccessibilityButton"]
        confirmed = [e for e in events if e.get("step") == step and e.get("phase") == "R4SwitchConfirmed"]
        if len(pressed) != 1 or len(confirmed) != 1:
            rejected.append(step); continue
        first, last = pressed[0], confirmed[0]
        observations = last.get("observations", [])
        if (first.get("route") != "externalAXPress" or first.get("window") != last.get("window")
                or not all(finite_positive(x) for x in
                           (first.get("inputUptime"), last.get("uptime"), last.get("pressToDoubleReadMS")))
                or last["uptime"] <= first["inputUptime"] or len(observations) != 2
                or any(not finite_positive(o.get("readStart")) or not finite_positive(o.get("readEnd"))
                       or o["readStart"] < first["inputUptime"] or o["readEnd"] < o["readStart"]
                       or o["readEnd"] > last["uptime"] for o in observations)
                or observations[1]["readStart"] <= observations[0]["readEnd"]):
            rejected.append(step); continue
        rows[step] = {"pressToDoubleReadMS": last["pressToDoubleReadMS"],
                      "inputUptime": first["inputUptime"], "confirmedUptime": last["uptime"]}
    return {"samples": rows, "missingOrInvalidSteps": rejected,
            "rawNearestRankSummary": product.get("switchLatencyMS")}


def selection_stage_comparison(runs, complete, comparison_kind="code"):
    """Missing stages stay missing; unmatched partial samples never claim a gain."""
    result = {"schema": 1, "qualificationGranted": False,
              "scope": "observation bounds from matching selectionTimingSchema=1 donors; no presented-frame claim",
              "metrics": {}}
    for metric in SELECTION_METRICS:
        stages = result["metrics"][metric] = {}
        for group in ("cold", "warm"):
            values = {"A": [], "B": []}
            available = True
            for run in runs:
                timing = run.get("selectionTiming") or {}
                rows = timing.get("samples", []) if timing.get("schema") == 1 else []
                wanted = {step for step in run["measurement"]["samples"]
                          if (step == "singletonCycle/0") == (group == "cold")}
                found = {}
                for row in rows:
                    entry = row.get("metrics", {}).get(metric, {})
                    duration = entry.get("durationMS")
                    if row.get("step") in wanted and entry.get("status") == "OBSERVED" and (
                            type(duration) in (int, float) and math.isfinite(duration) and duration >= 0):
                        if row["step"] in found:
                            available = False
                        found[row["step"]] = duration
                available = available and set(found) == wanted
                values[run["label"]].extend(found.values())
            stats = {label: distribution(values[label]) for label in "AB"}
            stats["status"] = "COMPARABLE" if complete and available and all(values.values()) else "INCOMPLETE"
            if stats["status"] == "COMPARABLE":
                if comparison_kind == "instrumentation":
                    stats["diagnosticMinusProductionMedianMS"] = stats["A"]["medianMS"] - stats["B"]["medianMS"]
                else:
                    stats["candidateMinusBaselineMedianMS"] = stats["B"]["medianMS"] - stats["A"]["medianMS"]
            stages[group] = stats
    return result


def cleanup_gate(result, directory):
    """A later run is never allowed to cover up an unresolved native return."""
    failures = []
    engine, product = result.get("engineReceipt") or {}, result.get("productReceipt") or {}
    workspace = result.get("ciWorkspaceCleanup") or {}
    if engine.get("cleanup") is not True: failures.append("engineCleanup")
    returned = product.get("shutdownReturnReadback") or {}
    if (product.get("cleanup") is not True or (product.get("stageWindowShutdown") or {}).get("released") is not True
            or returned.get("confirmed") is not True or len(returned.get("observations", [])) != 2):
        failures.append("productReleaseAndPhysicalReturn")
    if (workspace.get("status") != "READY" or workspace.get("cleanup") is not True
            or (workspace.get("process") or {}).get("exit") != 0):
        failures.append("workspaceCleanup")
    fixtures = result.get("fixtureCleanup") or []
    if len(fixtures) != 2 or any(type(f.get("exit")) is not int or f["exit"] != 0 for f in fixtures):
        failures.append("fixtureProcesses")
    for name, receipt in (("platformDiagnostic", result.get("platformDiagnosticReceipt")),
                          ("hostCrash", product.get("hostCrashReceipt")),
                          ("lifecycle", product.get("lifecycleReceipt"))):
        if receipt and receipt.get("status") != "NOT_RUN" and receipt.get("cleanup") is not True:
            failures.append(name + "Cleanup")
    # Include crash/restart and lifecycle profiles when those actual phases ran.
    profiles = [p / "profile" for p in directory.iterdir() if p.is_dir() and (p / "profile").is_dir()]
    ledgers = [p for profile in profiles for p in profile.rglob("stage-visibility-v1.json")]
    if not ledgers: failures.append("persistedLedgerMissing")
    for path in ledgers:
        try:
            data = json.loads(path.read_text())
            if (path.is_symlink() or not path.resolve().is_relative_to(directory.resolve())
                    or data.get("version") != 1 or data.get("owned") != []
                    or data.get("owner") is not None or data.get("pending") is not None
                    or data.get("activeScopes") or data.get("releases")):
                failures.append("persistedLedgerNotReleased:" + str(path.relative_to(directory)))
        except (OSError, ValueError):
            failures.append("persistedLedgerUnreadable:" + str(path.relative_to(directory)))
    # A Host release flag cannot substitute for the exact worker's terminal
    # ownership record. Match every lifecycle association, never an arbitrary
    # closed line from another generation or an earlier point in the log.
    workers = []
    lifecycles = [p for profile in profiles for p in profile.rglob("spaces-lifecycle-*.json")]
    if product.get("actualR4Inputs", 0) > 0 and not lifecycles:
        failures.append("workerLifecycleMissing")
    for path in lifecycles:
        try:
            record = json.loads(path.read_text())
            nonce = str(uuid.UUID(record["nonce"]))
            generation = str(uuid.UUID(record["owner"]["generation"]))
            diagnostic = path.parent / ("spaces-worker-" + nonce + ".jsonl")
            if (path.is_symlink() or not path.resolve().is_relative_to(directory.resolve())
                    or record.get("schema") != 1 or record["owner"].get("backend") != "spaces"
                    or path.name != "spaces-lifecycle-" + generation + ".json"
                    or record.get("diagnostic") != diagnostic.name or diagnostic.is_symlink()
                    or not diagnostic.resolve().is_relative_to(directory.resolve())):
                raise ValueError("workerLifecycleIdentity")
            with diagnostic.open("rb") as source:
                source.seek(max(0, diagnostic.stat().st_size - 65536))
                tail = source.read()
            if not tail.endswith(b"\n"): raise ValueError("workerTerminalIncomplete")
            terminal = json.loads(tail.splitlines()[-1])
            worker, host = record["worker"], record["host"]
            if (terminal.get("event") != "spacesWorker" or terminal.get("phase") not in ("closed", "released")
                    or str(uuid.UUID(terminal["lifecycleNonce"])) != nonce
                    or any(type(stamp.get(key)) is not int or stamp[key] <= 0
                           for stamp in (worker, host) for key in ("pid", "birth"))
                    or terminal.get("pid") != worker["pid"] or terminal.get("birth") != worker["birth"]
                    or terminal.get("parentPID") != host["pid"] or terminal.get("parentBirth") != host["birth"]
                    or terminal.get("transport") != 0 or terminal.get("status") != 0 or terminal.get("owned") != 0
                    or type(terminal.get("flags")) is not int or terminal["flags"] & 128
                    or terminal.get("engineDestroyed") is not True or terminal.get("pendingDrained") is not True):
                raise ValueError("workerTerminalNotReleased")
            workers.append({"path": str(path.relative_to(directory)), "sha256": digest(path),
                            "diagnostic": str(diagnostic.relative_to(directory)), "diagnosticSHA256": digest(diagnostic),
                            "nonce": nonce, "pid": worker["pid"], "birth": worker["birth"]})
        except (OSError, ValueError, TypeError, KeyError, IndexError):
            failures.append("workerTerminalUnconfirmed:" + str(path.relative_to(directory)))
    return {"confirmed": not failures, "failures": failures,
            "workers": workers,
            "ledgers": [{"path": str(p.relative_to(directory)), "sha256": digest(p)} for p in ledgers
                        if p.is_file() and not p.is_symlink() and p.resolve().is_relative_to(directory.resolve())]}


def fixture_conditions(directory):
    try:
        config = json.loads((directory / "config.json").read_text())
        fixtures = config["fixtures"]
        if [len(f["windows"]) for f in fixtures] != [2, 1]: return None
        return [[{k: w.get(k) for k in ("index", "frame", "visible", "fullScreen", "miniaturized")}
                 for w in f["windows"]] for f in fixtures]
    except (OSError, ValueError, KeyError, TypeError):
        return None


def distribution(values):
    ordered = sorted(values)
    if not ordered: return {"samples": 0}
    return {"samples": len(ordered), "medianMS": statistics.median(ordered),
            "nearestRankP50MS": ordered[math.ceil(len(ordered) * .5) - 1],
            "p95MS": ordered[math.ceil(len(ordered) * .95) - 1], "maxMS": ordered[-1]}


def comparison(runs, order, iterations, product_scenario="full", comparison_kind="code"):
    if comparison_kind not in TRACE_POLICIES: raise ValueError("unknownComparisonKind")
    policies = TRACE_POLICIES[comparison_kind]
    environments = {label: dict.fromkeys(TRACE_VARIABLES, "1") if policy == "diagnostic" else {}
                    for label, policy in policies.items()}
    expected = {f"singletonCycle/{index}" for index in range(1 + iterations * 3)}
    common = set.intersection(*(set(r["measurement"]["samples"]) for r in runs)) if runs else set()
    complete = ([r.get("label") for r in runs] == list(order) and common == expected and
                all(r.get("tracePolicy") == policies[r["label"]] and
                    r.get("traceEnvironment") == environments[r["label"]] for r in runs) and
                (comparison_kind != "instrumentation" or (product_scenario == "switching" and order == "ABBA")) and
                all(r["cleanup"]["confirmed"] and r.get("conditions") == runs[0].get("conditions") for r in runs)
                and bool(runs[0].get("conditions")) and product_scenario in ("full", "switching")
                and all(r.get("productScenario", "full") == product_scenario for r in runs)
                and (product_scenario == "full" or all(
                    r.get("productStatus") == "MEASUREMENT_COMPLETE" and r.get("actualR4Inputs") == len(expected)
                    and r.get("productQualificationGranted") is False for r in runs)))
    result = {"status": "COMPARABLE" if complete else "INCOMPLETE", "qualificationGranted": False,
              "productScenario": product_scenario, "comparisonKind": comparison_kind, "tracePolicies": dict(policies),
              "measurementScope": "same-code instrumentation overhead" if comparison_kind == "instrumentation" else "code revision comparison",
              "sharedSteps": sorted(common, key=lambda s: int(s.rsplit("/", 1)[1])),
              "expectedSamplesPerRun": len(expected), "completedRuns": len(runs),
              "statistics": "medianMS averages the two middle values for an even count; receipt p50 is nearest-rank",
              "limits": "Same runner and boot, fresh profiles/fixtures; OS caches and background load are not eliminated. "
                        "Later product failures remain failures. These timings end at double physical confirmation, not WAL settlement."}
    if comparison_kind == "instrumentation":
        result["limits"] += " The code is identical; a trace-policy difference is not a source-code speedup."
    for group, steps in (("cold", common & {"singletonCycle/0"}), ("warm", common - {"singletonCycle/0"})):
        values = {label: distribution([r["measurement"]["samples"][step]["pressToDoubleReadMS"]
                  for r in runs if r["label"] == label for step in steps]) for label in "AB"}
        if complete and all(values[label]["samples"] for label in "AB"):
            if comparison_kind == "instrumentation":
                delta = values["A"]["medianMS"] - values["B"]["medianMS"]
                values["diagnosticMinusProductionMedianMS"] = delta
                values["diagnosticMedianOverheadPercent"] = 100 * delta / values["B"]["medianMS"]
            else:
                delta = values["B"]["medianMS"] - values["A"]["medianMS"]
                values["candidateMinusBaselineMedianMS"] = delta
                values["candidateMedianChangePercent"] = 100 * delta / values["A"]["medianMS"]
        result[group] = values
    result["selectionStages"] = selection_stage_comparison(runs, complete, comparison_kind)
    return result


def collect(output, env, archive, bundles, order, iterations, initial_host, product_scenario="full", comparison_kind="code"):
    if product_scenario not in ("full", "switching"): raise ValueError("unknownProductScenario")
    policies = validate_comparison(bundles, comparison_kind, product_scenario, order)
    report = {"schema": 1, "order": order, "iterations": iterations, "qualificationGranted": False,
              "productScenario": product_scenario, "comparisonKind": comparison_kind, "tracePolicies": policies,
              "measurementScope": "same-code instrumentation overhead" if comparison_kind == "instrumentation" else "code revision comparison",
              "host": initial_host, "harnessRevision": bundles["B"]["revision"],
              "externalControllerArchiveSHA256": digest(archive), "bundles": bundles, "runs": [],
              "hostSampling": "disabledByRequest", "comparison": {"status": "NOT_RUN"}}
    for ordinal, label in enumerate(order, 1):
        donor = bundles[label]
        try:
            if host_identity() != initial_host:
                report["stoppedReason"] = "hostIdentityChanged"; break
            if bundle_identity(Path(donor["app"]), donor["revision"]) != donor:
                report["stoppedReason"] = "donorChangedAfterPreflight"; break
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            report["stoppedReason"] = type(error).__name__ + ": " + str(error); break
        directory = output / f"{ordinal:02d}-{label}-{donor['revision'][:8]}"
        policy = policies[label]
        print(f"comparison {ordinal}/{len(order)} {label} {donor['revision']} trace={policy}", flush=True)
        try:
            result = runtime_checks(directory, env, archive, Path(donor["app"]), iterations,
                                    donor["revision"], host_sampling=False, product_scenario=product_scenario,
                                    trace_policy=policy)
            product = result.get("productReceipt") or {}
            gate = cleanup_gate(result, directory)
            run = {"ordinal": ordinal, "label": label, "revision": donor["revision"], "directory": directory.name,
                   "runtimeSummarySHA256": digest(directory / "summary.json"),
                   "productStatus": product.get("status"), "productReason": product.get("reason"),
                   "productScenario": product.get("productScenario", "full"),
                   "tracePolicy": result.get("tracePolicy"), "traceEnvironment": result.get("traceEnvironment"),
                   "actualR4Inputs": product.get("actualR4Inputs"), "productQualificationGranted": product.get("qualificationGranted"),
                   "originalOverall": result.get("overall"), "cleanup": gate, "conditions": fixture_conditions(directory),
                   "measurement": singleton_samples(product, iterations),
                   "selectionTiming": product.get("selectionTiming")}
            atomic(directory / "comparison-run.json", run)
            report["runs"].append(run)
            report["comparison"] = comparison(report["runs"], order, iterations, product_scenario, comparison_kind)
            atomic(output / "comparison.json", report)
            if not gate["confirmed"]:
                report["stoppedReason"] = "cleanupUnconfirmed"; break
            expected_environment = dict.fromkeys(TRACE_VARIABLES, "1") if policy == "diagnostic" else {}
            if run["tracePolicy"] != policy or run["traceEnvironment"] != expected_environment:
                report["stoppedReason"] = "tracePolicyUnconfirmed"; break
            if run["productScenario"] != product_scenario:
                report["stoppedReason"] = "productScenarioMismatch"; break
        except (OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError) as error:
            report["stoppedReason"] = type(error).__name__ + ": " + str(error)
            # runtime_checks owns native cleanup. Never issue another run after
            # an exception whose cleanup outcome this orchestrator cannot prove.
            break
    report["comparison"] = comparison(report["runs"], order, iterations, product_scenario, comparison_kind)
    atomic(output / "comparison.json", report)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    for label in ("baseline", "candidate"):
        parser.add_argument("--" + label + "-app", type=Path, required=True)
        parser.add_argument("--" + label + "-revision", required=True)
    parser.add_argument("--archive", type=Path, required=True, help="common external harness archive; products keep their own worker")
    parser.add_argument("--order", choices=("ABBA", "BAAB", "AB", "BA"), default="ABBA")
    parser.add_argument("--comparison-kind", choices=("code", "instrumentation"), default="code",
                        help="instrumentation requires one identical sealed donor; A=diagnostic, B=production")
    parser.add_argument("--product-scenario", choices=("full", "switching"), default="full",
                        help="same explicit scenario for both donors; switching grants measurement only")
    parser.add_argument("--iterations", type=int, choices=range(1, 11), default=3)
    args = parser.parse_args()
    os.umask(0o077)
    output = args.output.resolve(); output.mkdir(parents=True, exist_ok=False)
    try:
        env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
        if (platform.system() != "Darwin" or env.get("GITHUB_ACTIONS") != "true"
                or env.get("GITHUB_REPOSITORY") != "haohongfei2001-png/nearpane"
                or env.get("RUNNER_ENVIRONMENT") == "self-hosted"):
            raise ValueError("disposableNearpaneMacOSActionsRunnerRequired")
        if (command("git", "rev-parse", "HEAD") != args.candidate_revision
                or command("git", "status", "--porcelain", "--untracked-files=no")):
            raise ValueError("cleanCandidateHarnessCheckoutRequired")
        if args.comparison_kind == "code" and args.baseline_revision == args.candidate_revision:
            raise ValueError("distinctBaselineAndCandidateRequired")
        blobs = [command("git", "rev-parse", revision + ":" + MEASUREMENT_SOURCE)
                 for revision in (args.baseline_revision, args.candidate_revision)]
        if blobs[0] != blobs[1]: raise ValueError("productMeasurementSourceChanged")
        bundles = {label: bundle_identity(app.resolve(strict=True), revision) for label, app, revision in
                   (("A", args.baseline_app, args.baseline_revision), ("B", args.candidate_app, args.candidate_revision))}
        validate_comparison(bundles, args.comparison_kind, args.product_scenario, args.order)
        archive = args.archive.resolve(strict=True)
        toolchain = select_toolchain(env)
        if toolchain["status"] != "AVAILABLE": raise ValueError("installedCargoUnavailable")
        report = collect(output, env, archive, bundles, args.order, args.iterations, host_identity(), args.product_scenario,
                         args.comparison_kind)
        return 0 if report["comparison"]["status"] == "COMPARABLE" else 1
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        atomic(output / "comparison.json", {"schema": 1, "status": "BLOCKED", "qualificationGranted": False,
               "comparisonKind": args.comparison_kind,
               "reason": type(error).__name__ + ": " + str(error)})
        return 2


if __name__ == "__main__":
    sys.exit(main())
