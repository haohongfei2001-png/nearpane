"""Review an original upgrade stopped only by the empty recovery journal's JSON key order."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import zipfile

import r4_install_upgrade as upgrade


def replay(archive, sha256, package):
    upgrade.require(re.fullmatch(upgrade.HEX, sha256) and upgrade.artifact_hash(archive) == sha256,
                    "Original Actions artifact digest differs")
    with zipfile.ZipFile(archive) as retained:
        names = retained.namelist()
        upgrade.require(len(names) == len(set(names)) and "installed.json" not in names, "Expected an original incomplete installation")
        hashes = {}
        def read(name):
            item = retained.getinfo(name)
            upgrade.require(0 < item.file_size <= 1024 * 1024, "Invalid original receipt size")
            data = retained.read(item)
            hashes[name] = hashlib.sha256(data).hexdigest()
            return json.loads(data)
        failure, = [name for name in names if re.fullmatch(r"failure-[0-9]{16,20}\.json", name)]
        stamp = failure.removeprefix("failure-")
        reason = read(failure)
        upgrade.require((reason["phase"], reason["status"], reason["error"], reason["reason"]) ==
                        ("installed", "HOLD", "ValueError", "Original profile changed: data"),
                        "Original upgrade stopped at a different observation")
        base = read("before.json")
        cycles = [read(f"cycle-{index}-{stamp}") for index in (1, 2)]
        after, restart = [read(f"stopped-profile-{index}-{stamp}") for index in (1, 2)]
        sparkle = base["kind"] in ("sparkle-engineering", "sparkle-public")
        receipt = dict(base, status="PASS", cycles=cycles, after=after, restart=restart,
                       sparkle=read("sparkle-ready.json") if sparkle else None,
                       installation=None if sparkle else read("install-dmg.json"))
        changed = [(a,b) for a,b in ((base["before"],after),(after,restart)) if a["data"] != b["data"]]
        upgrade.require(changed and all(upgrade.empty_journal_reordering(a,b,base["run"]) for a,b in changed),
                        "The key order of the empty format-1 recovery journal must explain every changed aggregate")
        upgrade.verify_run(receipt, package, sparkle=sparkle)
        if sparkle:
            delivery = read("measurement-status.json")
            upgrade.require(delivery["status"] == "HOLD" and delivery["stage"] == "restart-and-profile-continuity"
                            and delivery["source"] == package["sourceRevision"] and
                            type(delivery["originalZIP"]) is int and delivery["originalZIP"] > 0 and
                            delivery["archiveSHA256"] == receipt["sparkle"]["archiveSHA256"], "Different original Sparkle measurement")
        else:
            upgrade.require(base["prior"]["build"] in (101,105) and read("failure.json")["phase"] == "installed"
                            and base["before"]["data"]["personalFiles"] > 0, "Different public predecessor measurement")
            if base["prior"]["build"] == 105:
                upgrade.verify_public_105(base["prior"])
            else:
                upgrade.require(base["before"]["moduleState"]["removed"] == [upgrade.TRAY], "Original 101 deletion missing")
    receipt["offlineReview"] = {"originalStatus":"HOLD","originalArtifactSHA256":sha256,"originals":hashes,
                                "changedFile":upgrade.BOUNDARY_JOURNAL,"outstandingWindows":0}
    return receipt


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, required=True)
    parser.add_argument("--archive-sha256", required=True)
    parser.add_argument("--package", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    upgrade.dump(args.output, replay(args.archive.resolve(strict=True), args.archive_sha256, upgrade.document(args.package)))
