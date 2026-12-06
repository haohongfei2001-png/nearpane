"""Read the persisted R4 journal and the exact final records of its original workers."""
import hashlib
import json
from pathlib import Path
import re
import uuid


def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


PUBLIC_HOST_EXECUTABLE = "/Applications/Nearpane.app/Contents/MacOS/NearpaneHost"
INSTALLED_WORKER = Path("Modules/Installed/com.holdsnow.nearpane.desktop/Spaces.nearmodule/Contents/Helpers/NearpaneSpacesEngine")


def installed_worker_binding(record, profile):
    """Separate an installed module record from the historical same-bundle helper."""
    schema = record.get("schema")
    if type(schema) is int and schema == 1 and record.get("installedWorkerSHA256") is None:
        return {}
    if type(schema) is not int or schema != 2:
        raise ValueError("unsupportedWorkerLifecycleSchema")
    host, worker = record["host"], record["worker"]
    environment = record["owner"]["environment"]
    pin = record["installedWorkerSHA256"]
    expected_path = profile.resolve(strict=True) / INSTALLED_WORKER
    host_path = Path(host["executable"])
    if (not host_path.is_absolute() or str(host_path) != host["executable"] or ".." in host_path.parts
            or len(host_path.parts) < 5 or host_path.parts[-3:] != ("Contents", "MacOS", "NearpaneHost")
            or host_path.parents[2].suffix.lower() != ".app" or worker["executable"] != str(expected_path)
            or host["pid"] == worker["pid"] or uuid.UUID(record["bootID"]).int == 0
            or not re.fullmatch(r"[0-9a-f]{64}", pin)
            or not re.fullmatch(r"[0-9a-f]{40}", environment["engineRevision"])
            or not re.fullmatch(r"[0-9a-fA-F]{40}", environment["hostCDHash"])):
        raise ValueError("installedWorkerOrHostMismatch")
    # A completed older worker can have been uninstalled. Preserve its original
    # seal, but a physical release gate also needs the current matching bytes.
    measured = None
    try:
        resolved = expected_path.resolve(strict=True)
    except FileNotFoundError:
        if expected_path.is_symlink():
            raise ValueError("installedWorkerSymlink")
    else:
        if resolved != expected_path or not expected_path.is_file():
            raise ValueError("installedWorkerPathChanged")
        measured = digest(expected_path)
        if measured != pin:
            raise ValueError("installedWorkerBytesChanged")
    return dict(lifecycleSchema=2, bootID=str(uuid.UUID(record["bootID"])), installedWorkerSHA256=pin, measuredWorkerSHA256=measured,
                sourceRevision=environment["engineRevision"], hostCDHash=environment["hostCDHash"].lower())


def worker_returns(directory, lifecycles, required=True):
    # A Host release flag cannot substitute for the exact worker's terminal
    # ownership record. Match every lifecycle association, never an arbitrary
    # closed line from another generation or an earlier point in the log.
    failures, workers = [], []
    if required and not lifecycles:
        failures.append("workerLifecycleMissing")
    for path in lifecycles:
        try:
            record = json.loads(path.read_text())
            nonce = str(uuid.UUID(record["nonce"]))
            generation = str(uuid.UUID(record["owner"]["generation"]))
            diagnostic = path.parent / ("spaces-worker-" + nonce + ".jsonl")
            if (path.is_symlink() or not path.resolve().is_relative_to(directory.resolve())
                    or record["owner"].get("backend") != "spaces"
                    or path.name != "spaces-lifecycle-" + generation + ".json"
                    or record.get("diagnostic") != diagnostic.name or diagnostic.is_symlink()
                    or not diagnostic.resolve().is_relative_to(directory.resolve())):
                raise ValueError("workerLifecycleIdentity")
            binding = installed_worker_binding(record, path.parent)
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
            # ENOENT is independent evidence that this exact worker no longer
            # owes its original application's visibility. A dangling symlink,
            # unreadable marker or terminal from a different nonce cannot repay it.
            marker = path.parent / ("spaces-owner-visibility-" + nonce + ".jsonl")
            try:
                marker.lstat()
            except FileNotFoundError:
                pass
            else:
                failures.append("originalOwnerVisibilityNotReturned:" + str(marker.relative_to(directory)))
                continue
            workers.append({"path": str(path.relative_to(directory)), "sha256": digest(path),
                            "diagnostic": str(diagnostic.relative_to(directory)), "diagnosticSHA256": digest(diagnostic),
                            "nonce": nonce, "pid": worker["pid"], "birth": worker["birth"],
                            "hostPID": host["pid"], "hostBirth": host["birth"], "hostExecutable": host.get("executable"),
                            "workerExecutable": worker.get("executable"), "ownerVisibilityReturned": True, **binding})
        except (OSError, ValueError, TypeError, KeyError, IndexError):
            failures.append("workerTerminalUnconfirmed:" + str(path.relative_to(directory)))
    return failures, workers


def profile_return(directory, profiles, required=True):
    failures = []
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
    for profile in profiles:
        for marker in profile.rglob("spaces-owner-visibility-*.jsonl"):
            failures.append("outstandingOwnerVisibility:" + str(marker.relative_to(directory)))
    lifecycles = [p for profile in profiles for p in profile.rglob("spaces-lifecycle-*.json")]
    worker_failures, workers = worker_returns(directory, lifecycles, required)
    failures.extend(worker_failures)
    return {"confirmed": not failures, "failures": failures,
            "workers": workers,
            "ledgers": [{"path": str(p.relative_to(directory)), "sha256": digest(p)} for p in ledgers
                        if p.is_file() and not p.is_symlink() and p.resolve().is_relative_to(directory.resolve())]}
