"""Verify the host artwork and resource provenance for the two embedded tool engines."""
import hashlib
from pathlib import Path


def verify_module_samples(resources):
    # These are Host assets. Never substitute files from the screenshot archive.
    source = Path(__file__).resolve().parents[1] / "Resources/ModuleSamples"
    folder = resources / "ModuleSamples"
    expected = {"Chart.png", "Print.png", "Lake.jpg", "Night.jpg"}
    if (folder.is_symlink() or not folder.is_dir()
            or {item.name for item in folder.iterdir()} != expected):
        raise ValueError("Incorrect module sample inventory")
    for name in expected:
        original, item = source / name, folder / name
        if (item.is_symlink() or not item.is_file() or original.is_symlink() or not original.is_file()
                or item.stat().st_size != original.stat().st_size or item.read_bytes() != original.read_bytes()):
            raise ValueError(f"Missing or modified module sample: {name}")


def source_receipt(pin):
    fields = ("repository", "commit", "treeSHA256", "notices", "releaseTag", "upstreamBuild", "latestStableRelease",
              "captureReadiness", "naturalParagraph", "draftWitness", "resourceRouting")
    return {key: pin[key] for key in fields if key in pin}



def host_capture_receipt(pin):
    """Host-only capture provenance; the published resource module stays immutable."""
    if "filteredCapture" not in pin:
        return None
    receipt = {"format": 1, "scope": "host-static-capture", "repository": pin["repository"],
               "commit": pin["commit"], "treeSHA256": pin["treeSHA256"], "filteredCapture": pin["filteredCapture"]}
    if "warehouseCore" in pin:
        receipt["warehouseCore"] = pin["warehouseCore"]
    return receipt


def verify_resources(root, name, pin):
    module, bundle = {"saytile": ("SaytileKit", "Nearpane_SaytileKit"),
                      "riftlet": ("RiftletAdapters", "Riftlet_RiftletAdapters")}[name]
    prefix = f"Sources/{module}/Resources/"
    folder = root.absolute() / (bundle + ".bundle") / "Contents/Resources"
    expected = {path[len(prefix):]: digest for path, digest in pin["files"].items() if path.startswith(prefix)}
    entries = list(folder.rglob("*"))
    if not expected or any(path.is_symlink() for path in entries) or folder.resolve() != folder:
        raise ValueError(f"Invalid {name} resource directory")
    actual = {path.relative_to(folder).as_posix() for path in entries if path.is_file()}
    if actual != set(expected):
        raise ValueError(f"{name} resource inventory differs from the lock: {sorted(actual ^ set(expected))}")
    for path, digest in expected.items():
        if hashlib.sha256((folder / path).read_bytes()).hexdigest() != digest:
            raise ValueError(f"Incorrect bundled {name} resource: {path}")
