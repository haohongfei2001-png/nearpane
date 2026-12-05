"""Check original hosted lifecycle receipts before the next, independent measurement."""
import json
import os
from pathlib import Path
import sys

from evaluate import LIFECYCLE_CHECKS, SYSTEM_CHECKS, attach_lifecycle, full_singleton_series, lifecycle_baseline_verified
from host_crash import full_product_handoff


def observed_overview(event, config):
    tree = event.get("dockOverviewTree") or {}
    reading = event.get("overviewReading") or {}
    if (event.get("reason") != "appExposeSubtypeUnconfirmed" or event.get("appExposeSubtypeConfirmed") is not False
            or event.get("nativeOverviewObserved") is not True or event.get("realWindowsReturned") is not True
            or event.get("focusedGroupAutomaticallyResumed") is not True or reading.get("mode") != 1
            or not reading.get("evidence") or tree.get("status") != "OBSERVED" or tree.get("ownerUnchanged") is not True
            or tree.get("subtype") != "UNKNOWN" or tree.get("subtypeClassificationAttempted") is not False):
        return False
    owners = {w["number"]: f["pid"] for f in config["fixtures"] for w in f["windows"]}
    focused = event.get("focusedWindow")
    if focused not in owners:
        return False
    for key in ("entryObservations", "resumeObservations"):
        reads = event.get(key) or []
        if len(reads) != 2 or not 0 < reads[0]["readEnd"] < reads[1]["readStart"]:
            return False
        for row in reads:
            windows = row["windows"]
            if (len(windows) != len(owners) or {w["number"]: w["pid"] for w in windows} != owners
                    or any(w["framePreserved"] is not True or w["visibilityMatched"] is not True for w in windows)):
                return False
            if key == "entryObservations":
                if any(w["homeRequired"] is not True or w["space"] != w["home"] for w in windows):
                    return False
            else:
                focus = row["focus"]
                if (focus.get("verified") is not True or focus.get("focusedWindow") != focused
                        or focus.get("frontPID") != owners[focused]):
                    return False
    return True


def verify_measurement_source(raw, summary, app, revision, outcome):
    def read(name):
        return json.loads((raw / name).read_bytes())

    runtime = summary["runtime"]
    expected = dict.fromkeys(SYSTEM_CHECKS, "PASS")
    # The hosted runner sends native shortcuts. Physical gestures have a separate operator receipt.
    expected["desktopGestures"] = "NOT_RUN"
    if outcome == "failure":
        expected["appExpose"] = "UNKNOWN"
    if (outcome not in ("success", "failure") or "status" in summary or summary["revision"] != revision or summary["source"] != "NOT_RUN"
            or summary["candidate"] != {"status": "SUPPLIED", "completeApp": app}
            or summary["productScenario"] != "full" or summary["hostSampling"] != "disabledByRequest"
            or "status" in runtime or runtime.get("platformForeignMechanism") != "NOT_RUN"
            or runtime != read("summary.json") or any(runtime.get(k) != v for k, v in expected.items())):
        raise ValueError("Full runtime contains a missing or additional unresolved result")

    product = read("product/product-result.json")
    config = read("product/config.json")
    combined = runtime["productReceipt"]
    normal = set(SYSTEM_CHECKS) - {"hostCrashRecovery", *LIFECYCLE_CHECKS}
    if (not full_product_handoff(product, read("product.json"), config) or product["nonce"] != combined["nonce"]
            or any(product.get(k) != expected[k] for k in normal) or product["events"] != combined["events"]
            or combined != read("product-with-lifecycle.json")):
        raise ValueError("Original full Host result or handoff differs")
    if outcome == "failure":
        events = [e for e in product["events"] if e.get("phase") == "appExpose"]
        if len(events) != 1 or not observed_overview(events[0], config):
            raise ValueError("Original App Exposé overview, return or subtype receipt is incomplete")

    crash = read("product-crash/host-crash-result.json")
    restart = read("product-crash/restart-product-result.json")
    if crash != combined["hostCrashReceipt"] or restart != combined["lifecycleReceipt"]:
        raise ValueError("Original crash or restart receipt differs")
    process = {"exit": crash["restartReceipt"]["hostExit"]}
    verified = attach_lifecycle(combined, restart, process)
    if (crash["restartReceipt"].get("status") != "PASS" or crash["restartReceipt"].get("originalLedgerUnchanged") is not True
            or restart.get("status") != "PRODUCT_LIFECYCLE_PASS" or restart["hostPID"] != crash["restartReceipt"].get("hostPID")
            or process["exit"] != 0 or process != combined["lifecycleProcess"] or any(verified[k] != "PASS" for k in LIFECYCLE_CHECKS)
            or crash["crashRecovery"]["status"] != "PASS" or crash["crashedWorkerTerminal"]["confirmed"] is not True
            or runtime["fixtureCleanup"] != read("fixture-cleanup.json")
            or runtime["ciWorkspaceCleanup"] != read("ci-workspace-cleanup-receipt.json")
            or runtime["ciWorkspaceCleanup"]["process"]["exit"] != 0):
        raise ValueError("Original crash, restart, lifecycle or cleanup receipts differ")


def verify_lifecycle(path, app, revision, outcome):
    summary = json.loads(path.read_text())
    runtime = summary['runtime']
    product = runtime.get('productReceipt') or {}
    required = ('R4ProductPath', 'groupMergeSplit', 'yellowButtonRouting', 'hostCrashRecovery', *LIFECYCLE_CHECKS)
    missing = [name for name in required if runtime.get(name) != 'PASS']
    raw = path.parent / 'runtime'
    controller = json.loads((raw / 'engine-result.json').read_bytes())
    config = json.loads((raw / 'config.json').read_bytes())
    if (runtime.get('engine') != 'NOT_RUN' or runtime.get('productLifecycleBaseline') != 'OBSERVED'
            or runtime.get('engineReceipt') != controller or not lifecycle_baseline_verified(controller, config)
            or product.get('nonce') != controller['nonce'] or product.get('productScenario') != 'full'
            or product.get('actualR4Inputs', 0) < 1 + 3 * config['iterations']):
        missing.append('originalReadOnlyBaselineOrFullProductSeries')
    if not full_singleton_series(product, config):
        missing.append('completeSingletonCycle')
    crash = product.get('hostCrashReceipt') or {}
    if product.get('sameProfileRestart') != 'PASS' or crash.get('status') != 'PASS' or crash.get('cleanup') is not True:
        missing.append('sameProfileRestart')
    # The singly enrolled fixture already exited during original-PID lifecycle verification.
    children = runtime.get('fixtureCleanup') or []
    if (sorted(row.get('command', '') for row in children) != ['alreadyExited', 'ownedWindowQuit']
            or any(row.get('exit') != 0 for row in children)):
        missing.append('fixtureCleanup')
    workspace = runtime.get('ciWorkspaceCleanup') or runtime.get('ciWorkspaceCleanupBeforeFixtures') or {}
    if workspace.get('status') != 'READY' or workspace.get('cleanup') is not True:
        missing.append('ciWorkspaceCleanup')
    if missing:
        raise SystemExit('Incomplete lifecycle receipts: ' + ', '.join(missing))
    if app:
        verify_measurement_source(raw, summary, app, revision, outcome)


if __name__ == "__main__":
    verify_lifecycle(Path(sys.argv[1]), os.environ["LOCAL_CANDIDATE"], os.environ["GITHUB_SHA"], os.environ["RUNTIME_OUTCOME"])
