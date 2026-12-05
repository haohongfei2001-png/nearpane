#!/usr/bin/env python3
"""Package already-rendered PNGs into ICNS and record their approved provenance."""
import hashlib
import json
from pathlib import Path
import struct

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "design/assets/brand-20261205"
PRODUCTION = ASSETS / "production"
SIZES = {"icp4": 16, "ic11": 32, "icp5": 32, "ic12": 64, "ic07": 128,
         "ic13": 256, "ic08": 256, "ic14": 512, "ic09": 512, "ic10": 1024}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def png_record(path, role):
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"Not a PNG: {path}")
    width, height = struct.unpack(">II", data[16:24])
    return dict(file=str(path.relative_to(ASSETS)), role=role, byteLength=len(data),
                pixelWidth=width, pixelHeight=height, sha256=digest(data))


def main():
    authority = json.loads((ASSETS / "manifest.json").read_text())
    reference = ASSETS / "brand-reference-approved.png"
    expected = next(a for a in authority["artifacts"]
                    if a["role"] == "current_authoritative_centered_reference")
    if digest(reference.read_bytes()) != expected["sha256"]:
        raise ValueError("Approved brand authority changed; resolve its provenance first")
    members, payload = [], bytearray()
    for kind, size in SIZES.items():
        png = (PRODUCTION / f"nearpane-app-icon-{size}.png").read_bytes()
        if png[:8] != b"\x89PNG\r\n\x1a\n" or struct.unpack(">II", png[16:24]) != (size, size):
            raise ValueError(f"Wrong PNG for {kind}")
        payload.extend(kind.encode("ascii") + struct.pack(">I", len(png) + 8) + png)
        members.append(dict(type=kind, pixelWidth=size, pixelHeight=size, sha256=digest(png)))
    icns = b"icns" + struct.pack(">I", len(payload) + 8) + payload
    (ROOT / "Resources/Nearpane.icns").write_bytes(icns)
    source = PRODUCTION / "nearpane-app-icon-1024.png"
    assets = [png_record(reference, "authoritative-brand-reference"),
              png_record(PRODUCTION / "nearpane-symbol.png", "approved-symbol-crop"),
              png_record(PRODUCTION / "nearpane-logo.png", "approved-logo-crop"),
              png_record(source, "production-app-icon")]
    manifest = dict(schemaVersion=1, revision="brand-20261205", authority="design/NEARPANE-BRAND-AUTHORITY.md",
                    assets=assets, derivation=dict(symbolCrop=[147, 252, 414, 327], logoCrop=[720, 348, 736, 112],
                    source="brand-reference-approved.png", method="Pixel crops; near-white background transparency; uniform size export.",
                    appSymbolScale=1.6, appSymbolCenter=[512, 512],
                    container="White native-size container following the reference; transparent outside with a restrained shadow.",
                    svgSource="production/nearpane-app-icon.svg", svgContainsRaster=True),
                    packagedIcon=dict(bundleResource="Nearpane.icns", source=str(source.relative_to(ASSETS)),
                    sourceSHA256=digest(source.read_bytes()), byteLength=len(icns), sha256=digest(icns), members=members))
    (ASSETS / "production-manifest.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")
    print(json.dumps(dict(revision=manifest["revision"], representations=len(members), icnsBytes=len(icns))))


if __name__ == "__main__":
    main()
