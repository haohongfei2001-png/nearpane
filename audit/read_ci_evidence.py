"""Read an existing CI artifact; this does not rerun or reinterpret its checks."""
import base64
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import zipfile

SOURCE = "e1180795f388bce091b349bdb7a1e8d8b6417110"
ARTIFACT = 16257787262
DIGEST = "72a01be5c92b09ed908b0538d026138acaefd21204c6de138f5e0312e1f34948"


def main():
    assert os.environ.get("GITHUB_ACTIONS") == "true"
    repo = os.environ["GITHUB_REPOSITORY"]
    api = f"repos/{repo}/actions/artifacts/{ARTIFACT}"
    meta = json.loads(subprocess.check_output(["gh", "api", api], text=True))
    assert meta["workflow_run"]["head_sha"] == SOURCE and not meta["expired"]
    assert meta["digest"] == "sha256:" + DIGEST
    out = Path("evidence/prior-e118")
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        archive = Path(tmp) / "original.zip"
        with archive.open("wb") as target:
            subprocess.run(["gh", "api", api + "/zip"], stdout=target, check=True, timeout=150)
        actual = hashlib.file_digest(archive.open("rb"), "sha256").hexdigest()
        assert actual == DIGEST
        manifest = []
        with zipfile.ZipFile(archive) as package:
            names = [n for n in package.namelist() if "/boundary-native/" in n
                     and n.endswith((".json", ".jsonl", ".log", ".png"))]
            assert any(n.endswith("/receipt.json") for n in names)
            for name in names:
                relative = Path(name.split("/boundary-native/", 1)[1])
                assert not relative.is_absolute() and ".." not in relative.parts
                data = package.read(name)
                dest = out / relative
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_bytes(data)
                manifest.append({"path": str(relative), "bytes": len(data),
                                 "sha256": hashlib.sha256(data).hexdigest()})
                if relative.name == "receipt.json":
                    encoded = base64.b64encode(data).decode("ascii")
                    for offset in range(0, len(encoded), 8000):
                        print("EXACT_PRIOR_RECEIPT " + json.dumps({"offset": offset,
                              "content": encoded[offset:offset + 8000]}))
        report = {"artifact": ARTIFACT, "run": 48246897550, "source": SOURCE,
                  "archiveSHA256": actual, "files": manifest,
                  "scope": "Byte-identical extraction of already executed checks; no test rerun."}
        (out / "extraction.json").write_text(json.dumps(report, indent=2) + "\n")
        print("PRIOR_EXTRACTION " + json.dumps(report))


if __name__ == "__main__":
    main()
