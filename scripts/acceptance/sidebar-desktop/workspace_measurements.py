#!/usr/bin/env python3
"""Summarize the opt-in native workspace study without inferring any UI frames.

Capture on macOS:
  python3 scripts/acceptance/sidebar-desktop/run.py Candidate.app --workspace-study
For the existing restored, disposable CI desktop preparation, use environment.py
with the same arguments. Neither command changes the product's default layout.

Rebuild a summary from retained evidence:
  python3 scripts/acceptance/sidebar-desktop/workspace_measurements.py \
    build/sidebar-desktop-evidence/native/native-desktop-visual-receipt.json

Only geometry and observed appearance/environment are compared. Task completion,
misclick rate, compact layouts and readability still require separate observation.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import itertools
import json
import math
from pathlib import Path


SYSTEM_KEYS = ("reduceTransparency", "increaseContrast", "reduceMotion")


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def rect(value: object, label: str) -> dict:
    require(isinstance(value, dict), f"Missing observed {label}")
    require(all(type(value.get(key)) in (int, float) and math.isfinite(value[key])
                for key in ("x", "y", "width", "height")), f"Invalid observed {label}")
    require(value["width"] > 1 and value["height"] > 1, f"Empty observed {label}")
    return {key: value[key] for key in ("x", "y", "width", "height")}


def area(frame: dict) -> float:
    return frame["width"] * frame["height"]


def contains(parent: dict, child: dict) -> bool:
    # Native AX and AppKit coordinates may round independently by a point.
    return (child["x"] >= parent["x"] - 1 and child["y"] >= parent["y"] - 1
            and child["x"] + child["width"] <= parent["x"] + parent["width"] + 1
            and child["y"] + child["height"] <= parent["y"] + parent["height"] + 1)


def verified_image(value: object, directory: Path) -> str:
    require(isinstance(value, dict), "Missing actual screenshot receipt")
    name = value.get("file")
    require(isinstance(name, str) and bool(name) and Path(name).name == name,
            "Screenshot must name one file beside the native receipt")
    path = directory / name
    require(path.is_file(), f"Missing captured screenshot: {name}")
    require(hashlib.sha256(path.read_bytes()).hexdigest() == value.get("sha256"),
            f"Captured screenshot hash mismatch: {name}")
    return name


def summarize(native: dict, directory: Path) -> dict:
    require(native.get("status") == "PASS" and native.get("study") == "workspace-area",
            "Expected a passing opt-in native workspace study; a gallery is not a study")
    require(isinstance(native.get("fixtureSession"), str) and bool(native["fixtureSession"]),
            "Missing isolated fixture session identity")
    require(native.get("sourceCommit") not in (None, "", "unknown"), "Missing captured source identity")
    display = native.get("display", {})
    require(all(type(display.get(key)) in (int, float) and math.isfinite(display[key]) and display[key] > 0
                for key in ("width", "height", "scale")), "Missing native display dimensions/scale")
    require(type(native.get("fullDesktopCaptured")) is bool, "Missing screenshot scope")
    visible_display = rect(native.get("visibleDisplayFrame"), "visible display frame")
    rows = []
    for shot in native.get("screenshots", []):
        measurement = shot.get("workspaceMeasurement")
        require(isinstance(measurement, dict) and measurement.get("schema") == 1, "Missing native workspace observation")
        require(shot.get("measurementStableAcrossCapture") is True
                and shot.get("captureBoundary", {}).get("passed") is True,
                "Native geometry was not stable across its actual screenshot")
        domain = measurement.get("domain")
        require(isinstance(domain, str) and bool(domain) and shot.get("selectedDomain") == domain
                and shot.get("workspaceExposed") is True, "Observed workspace does not match the selected domain")
        kind = measurement.get("contentKind")
        require(kind in ("notebook", "screenshots"), "Missing observed content kind")
        screenshot_ids = shot.get("trayVisibleIDs", []) if kind == "screenshots" else []
        require(kind != "screenshots" or (isinstance(screenshot_ids, list)
                and all(isinstance(item, str) for item in screenshot_ids)
                and len(screenshot_ids) == len(set(screenshot_ids)) == 3),
                "The image workspace must contain the three imported samples")
        enabled = measurement.get("enabledModules", [])
        count = measurement.get("enabledEntryCount")
        require(type(count) is int and count in (1, 3, 5) and isinstance(enabled, list)
                and all(isinstance(item, str) for item in enabled)
                and len(enabled) == len(set(enabled)) == count and domain in enabled,
                "Observed direct-entry count does not match the declared module set")
        panel = rect(measurement.get("panelFrame"), "panel frame")
        workspace = rect(measurement.get("workspaceFrame"), "workspace frame")
        viewport = rect(measurement.get("contentViewportFrame"), "content viewport")
        control_bounds = rect(measurement.get("buttonControlUnionFrame"), "button control bounds")
        board = measurement.get("buttonBoardFrame")
        if board is not None:
            board = rect(board, "button board frame")
        require(all(contains(panel, value) for value in (workspace, viewport, control_bounds)),
                "An observed workspace/control viewport is outside its native panel")
        require(contains(visible_display, panel), "The native panel is outside the actual usable display")
        require(board is None or contains(panel, board), "Observed button board is outside its native panel")
        entries = measurement.get("entryFrames", [])
        require(isinstance(entries, list) and len(entries) == count
                and all(isinstance(item, dict) for item in entries)
                and [item.get("module") for item in entries] == enabled,
                "Direct-entry measurements do not match the enabled modules")
        for entry in entries:
            observed = rect(entry.get("frame"), "entry control frame")
            require(contains(control_bounds, observed), "Entry control is outside the observed control union")
            require(board is None or contains(board, observed), "Entry control is outside the observed button board")
        system = {key: measurement.get(key) for key in SYSTEM_KEYS}
        require(all(type(value) is bool for value in system.values()), "Missing observed system accessibility settings")
        appearance = shot.get("requestedAppearance")
        require(appearance in ("light", "dark"), "Missing requested application appearance")
        expected = ({"NSAppearanceNameDarkAqua", "NSAppearanceNameAccessibilityHighContrastDarkAqua"}
                    if appearance == "dark" else {"NSAppearanceNameAqua", "NSAppearanceNameAccessibilityHighContrastAqua"})
        require(shot.get("appearance") in expected, "Observed application appearance does not match the requested one")
        require(isinstance(measurement.get("settings"), str) and bool(measurement["settings"]), "Missing measurement settings")
        require(shot.get("noteFixtureLineCount") == 24 and isinstance(shot.get("noteFixtureSHA256"), str),
                "Missing declared long-note fixture identity")
        sidebar = verified_image(shot, directory)
        if native["fullDesktopCaptured"]:
            context = verified_image(shot.get("desktop"), directory)
        else:
            require("desktop" not in shot and "context" not in shot, "Unexpected local desktop capture")
            context = None
        rows.append({
            "scene": shot.get("scene"), "domain": domain, "contentKind": kind,
            "screenshotFixtureIDs": screenshot_ids, "entryCount": count, "appearance": appearance,
            "observedAppearance": shot["appearance"], "system": system, "settings": measurement["settings"],
            "panelFrame": panel, "workspaceFrame": workspace, "contentViewportFrame": viewport,
            "buttonBoardFrame": board, "buttonControlUnionFrame": control_bounds,
            "panelArea": area(panel), "workspaceArea": area(workspace), "contentViewportArea": area(viewport),
            "workspaceShareOfPanel": area(workspace) / area(panel),
            "contentViewportShareOfPanel": area(viewport) / area(panel),
            "buttonBoardShareOfPanel": area(board) / area(panel) if board is not None else None,
            "buttonControlBoundsShareOfPanel": area(control_bounds) / area(panel),
            "sidebarScreenshot": sidebar, "contextScreenshot": context,
            "noteFixtureSHA256": shot["noteFixtureSHA256"],
            "buttonBoardObservation": measurement.get("buttonBoardObservation"),
        })
    domains = sorted({row["domain"] for row in rows})
    actual = [(row["domain"], row["entryCount"], row["appearance"]) for row in rows]
    expected = set(itertools.product(domains, (1, 3, 5), ("light", "dark")))
    require(len(domains) == 2 and len(actual) == 12 and len(set(actual)) == len(actual) and set(actual) == expected,
            "The same-run 2-workspace × 1/3/5-entry × light/dark matrix is incomplete or duplicated")
    cohort = {(tuple(row["system"].values()), row["settings"], row["noteFixtureSHA256"]) for row in rows}
    require(len(cohort) == 1, "Environment, dimensions policy or note fixture changed within the comparison")
    require({row["contentKind"] for row in rows} == {"notebook", "screenshots"}
            and len({(row["domain"], row["contentKind"]) for row in rows}) == 2,
            "The study must keep one notebook domain and one screenshot domain")
    require(len({tuple(row["screenshotFixtureIDs"]) for row in rows if row["contentKind"] == "screenshots"}) == 1,
            "The screenshot samples changed within the comparison")
    rows.sort(key=lambda row: (row["domain"], row["appearance"], row["entryCount"]))
    comparisons = []
    for domain, appearance in itertools.product(domains, ("light", "dark")):
        group = [row for row in rows if row["domain"] == domain and row["appearance"] == appearance]
        baseline = group[0]
        for row in group[1:]:
            comparisons.append({"domain": domain, "appearance": appearance,
                "baselineScene": baseline["scene"], "comparedScene": row["scene"],
                "entryCounts": [1, row["entryCount"]],
                "panelAreaChange": row["panelArea"] - baseline["panelArea"],
                "contentViewportAreaChange": row["contentViewportArea"] - baseline["contentViewportArea"],
                "contentShareChange": row["contentViewportShareOfPanel"] - baseline["contentViewportShareOfPanel"]})
    return {"schema": 1, "status": "RECORDED", "sourceCommit": native["sourceCommit"],
        "fixtureSession": native["fixtureSession"], "platform": native.get("platform"),
        "display": display, "visibleDisplayFrame": visible_display, "system": rows[0]["system"],
        "fullDesktopCaptured": native["fullDesktopCaptured"], "rows": rows, "comparisons": comparisons,
        "units": "AppKit screen points and square points; screenshot pixels are not used for area ratios",
        "scope": "Same-session native geometry and raw screenshot references; source sample content is explicitly synthetic",
        "notMeasured": ["User task completion time or misclick rate", "Readability or preference judgement",
            "Compact or manual-size alternatives", "Changed system accessibility settings; only the observed configuration is recorded"],
        "missingBoardPolicy": "A missing AX board stays null; direct-button bounds never stand in for the full board"}


def build_report(path: Path) -> dict:
    data = path.read_bytes()
    report = summarize(json.loads(data), path.parent)
    report["nativeReceipt"] = path.name
    report["nativeReceiptSHA256"] = hashlib.sha256(data).hexdigest()
    return report


def write_report(report: dict, output: Path) -> None:
    output.mkdir(parents=True, exist_ok=True)
    (output / "workspace-area-study.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    fields = ["scene", "domain", "entryCount", "appearance", "panelWidth", "panelHeight", "workspaceWidth",
              "workspaceHeight", "viewportWidth", "viewportHeight", "contentViewportShareOfPanel",
              "buttonBoardShareOfPanel", "buttonControlBoundsShareOfPanel", *SYSTEM_KEYS,
              "sidebarScreenshot", "contextScreenshot"]
    with (output / "workspace-area-study.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields)
        writer.writeheader()
        for row in report["rows"]:
            result = {key: row[key] for key in fields if key in row}
            for prefix, key in (("panel", "panelFrame"), ("workspace", "workspaceFrame"), ("viewport", "contentViewportFrame")):
                result[prefix + "Width"] = row[key]["width"]
                result[prefix + "Height"] = row[key]["height"]
            writer.writerow(dict(result, **row["system"]))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("receipt", type=Path)
    parser.add_argument("--output", type=Path, help="Default: alongside the native receipt")
    args = parser.parse_args()
    try:
        report = build_report(args.receipt)
        output = args.output or args.receipt.parent
        write_report(report, output)
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f"Workspace study not summarized: {error}\n")
    print(json.dumps({"status": report["status"], "observations": len(report["rows"]), "output": str(output)}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
