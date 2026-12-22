"""Resume notarization of the exact R4 archives on the original Apple account."""
from contextlib import contextmanager
from datetime import datetime, timezone
import fcntl
import json
import os
from pathlib import Path
import tempfile
import uuid


def require(ok, message):
    if not ok:
        raise ValueError(message)


def save(path, value):
    with tempfile.NamedTemporaryFile(dir=path.parent, mode="w", delete=False) as out:
        temporary = Path(out.name)
        try:
            json.dump(value, out, indent=2, sort_keys=True)
            out.write("\n")
            out.flush()
            os.fsync(out.fileno())
            os.replace(temporary, path)
            folder = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
            try:
                os.fsync(folder)
            finally:
                os.close(folder)
        finally:
            temporary.unlink(missing_ok=True)


@contextmanager
def exclusive(candidate):
    with (candidate / ".r4-notarization.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield


def recover(intent, apple):
    """A lost submit response may be recovered only from Apple's matching file digest."""
    found = []
    for item in apple("history")["history"]:
        if item.get("name") != intent["archive"] or item.get("status") not in ("Accepted", "Invalid", "Rejected"):
            continue
        created = datetime.fromisoformat(item["createdDate"].replace("Z", "+00:00"))
        # Apple timestamps have second resolution.
        if int(created.timestamp()) < int(intent["startedAt"]):
            continue
        identifier = str(uuid.UUID(item["id"]))
        original = apple("log", identifier)
        if (original.get("jobId") == identifier and original.get("archiveFilename") == intent["archive"]
                and original.get("sha256") == intent["archiveSHA256"]):
            found.append(identifier)
    require(len(found) == 1, "Apple has not confirmed one matching original upload. Keep the recorded intent and resume this candidate after processing.")
    return found[0]


def submission(archive, record, profile, sha, command, revision):
    def apple(operation, *arguments):
        return json.loads(command("/usr/bin/xcrun", "notarytool", operation, *arguments,
                                  "--keychain-profile", profile, "--output-format", "json"))

    digest = sha(archive)
    intent_path = record.with_suffix(".submission-intent.json")
    saved = json.loads(record.read_bytes()) if record.is_file() else {}
    if saved:
        require(digest in {saved["archiveSHA256"], saved.get("stapledSHA256")}, "Notarization archive bytes changed")
        identifier = str(uuid.UUID(saved["id"]))
    else:
        if intent_path.exists():
            intent = json.loads(intent_path.read_bytes())
            require((intent["sourceRevision"], intent["archive"], intent["archiveSHA256"], intent["byteCount"]) ==
                    (revision, archive.name, digest, archive.stat().st_size), "Pending upload belongs to another candidate")
            identifier = recover(intent, apple)
        else:
            save(intent_path, dict(sourceRevision=revision, archive=archive.name, archiveSHA256=digest,
                                   byteCount=archive.stat().st_size, startedAt=datetime.now(timezone.utc).timestamp()))
            original = apple("submit", archive)
            identifier = str(uuid.UUID(original["id"]))
        saved = {"id": identifier, "archiveSHA256": digest, "status": "Submitted"}
        save(record, saved)
        require(sha(archive) == digest, "Archive changed during submission")
    result = apple("info", identifier)
    require(result["id"] == identifier, "Apple returned another submission")
    if result.get("status") == "In Progress":
        result = apple("wait", identifier)
        require(result["id"] == identifier, "Apple wait returned another submission")
    saved.update(result)
    save(record, saved)
    require(result.get("status") == "Accepted", "Apple did not accept " + archive.name)
    log = apple("log", identifier)
    require(log.get("jobId") == identifier and log.get("status") == "Accepted"
            and log.get("sha256") == saved["archiveSHA256"], "Apple's accepted log does not match the submitted bytes")
    require(sha(archive) == digest, "Archive changed while waiting for Apple")
    save(record.with_suffix(".apple-log.json"), log)
    return saved
