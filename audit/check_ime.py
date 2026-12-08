#!/usr/bin/env python3
"""Score actual Pinyin composition and TextEdit controls, never merely a zero exit."""
import argparse
import json
from pathlib import Path
import re
import subprocess

SOURCE = "com.apple.inputmethod.SCIM.ITABC"


def composing(row, suffix):
    provisional = row.get(suffix, "")
    if re.sub(r"[\s'’]", "", provisional).lower() != "nihao":
        return False
    marked = re.fullmatch(r"\d+\+(\d+)", row.get("AXMarkedTextRangeBeforeFinal", ""))
    visible = any("inputmethod" in (w.get("bundle", "") + " " + w.get("owner", "")).lower()
                  and w.get("bounds", {}).get("Width", 0) > 40 and w.get("bounds", {}).get("Height", 0) > 10
                  for w in row.get("IMEWindowsDuring", []))
    return bool(marked and int(marked[1]) > 0) or visible or row.get("pixelCandidateObserved") is True


def candidate_pixels(readings):
    # Vision may OCR the highlighted first candidate as "•你好2" rather than
    # "1 你好". Detect the candidate and at least one known alternative on the
    # same rendered row; the fixture body never contains those alternatives.
    alternatives = ("你好吗", "你号", "你哈")
    first = [r for r in readings if "你好" in r.get("text", "")
             and not any(word in r.get("text", "") for word in alternatives)]
    other = [r for r in readings if any(word in r.get("text", "") for word in alternatives)]
    combined = [r for r in readings if "你好" in r.get("text", "")
                and any(word in r.get("text", "") for word in alternatives)]
    return bool(combined) or any(
        abs(a["cy"] - b["cy"]) < .025 and abs(a["cx"] - b["cx"]) > .035
        for a in first for b in other
    )

def attach_candidate_pixels(rows, out):
    for row in rows:
        if row.get("kind") == "trial":
            name = f'{row["index"]:02d}-{row["route"]}-before-commit'
        elif row.get("kind") == "textEditReference":
            name = f'textedit-{row["mode"]}-{row["beforeLength"]}-composition'
        else:
            continue
        image = out / (name + ".png")
        if not image.exists():
            continue
        try:
            result = subprocess.run(["/usr/bin/swift", str(Path(__file__).with_name("lyric_lines.swift")), str(image), "zh-Hans,en-US"], capture_output=True, text=True, timeout=40)
            if result.returncode == 0:
                readings = json.loads(result.stdout)
                (out / (name + "-ocr.json")).write_text(json.dumps(readings, ensure_ascii=False))
                row["pixelCandidateObserved"] = candidate_pixels(readings)
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            row["pixelObservationError"] = str(error)[:300]


def evaluate(rows, native_exit):
    trials = [r for r in rows if r.get("kind") == "trial"]
    refs = [r for r in rows if r.get("kind") == "textEditReference"]
    checks = []

    def record(name, observed, passed, detail):
        checks.append({"check": name, "status": "PASS" if observed and passed else "FAIL" if observed else "BLOCKED", "detail": detail})

    reference_switch = [r for r in refs if r.get("mode") == "switch"]
    reference_space = [r for r in refs if r.get("mode") == "space"]
    for mode, wanted, values in (("space", 1, reference_space), ("switch", 2, reference_switch)):
        observed = len(values) == wanted and all(r.get("verifiedGesture") is True and r.get("source") == SOURCE and composing(r, "during") for r in values)
        passed = all(r.get("after") == "你好" for r in values) if mode == "space" else len({r.get("after") for r in values}) == 1 and all(r.get("after") in ("nihao", "你好") for r in values)
        record("TextEdit-" + mode, observed, passed, [{"during": r.get("during"), "after": r.get("after")} for r in values])
    expected_blur = reference_switch[0].get("after") if reference_switch else None
    for route, wanted in (("space", 2), ("escape", 1), ("switch", 2), ("same-window-search", 2)):
        values = [r for r in trials if r.get("route") == route]
        observed = len(values) == wanted and all(r.get("source") == SOURCE and r.get("issuedFinalActionAndVerifiedNavigationWhenApplicable") is True and composing(r, "duringSuffix") for r in values)
        expected = "你好" if route == "space" else "" if route == "escape" else expected_blur
        if route in ("switch", "same-window-search"):
            observed = observed and checks[1]["status"] == "PASS"
        record("Nearpane-" + route, observed, expected is not None and all(r.get("afterSuffix") == expected for r in values),
               {"expected": expected, "trials": [{"during": r.get("duringSuffix"), "after": r.get("afterSuffix"), "pixelCandidateObserved": r.get("pixelCandidateObserved")} for r in values]})
    reopened = [r for r in rows if r.get("kind") == "reopenedComposition"]
    record("normal-exit-and-reopen", bool(reopened), len(reopened) == 1 and reopened[0].get("wholeTextEqualsBeforeQuit") is True,
           [{k: r.get(k) for k in ("previousPID", "newPID", "beforeLength", "afterLength")} for r in reopened])
    finish = next((r for r in reversed(rows) if r.get("kind") == "finish" and "actualRestored" in r), {})
    record("restore-input-source", bool(finish), finish.get("actualRestored") == finish.get("original") and finish.get("restoreStatus") == 0,
           {k: finish.get(k) for k in ("original", "actualRestored", "restoreStatus")})
    status = "PASS" if native_exit == 0 and checks and all(r["status"] == "PASS" for r in checks) else "FAIL" if any(r["status"] == "FAIL" for r in checks) else "BLOCKED"
    return {"status": status, "nativeExit": native_exit, "inputSource": SOURCE, "checks": checks,
            "scope": "Real Apple Simplified Pinyin on a disposable Mac, physical nihao keys, native candidate/marked composition, TextEdit comparison and Nearpane readback. Not a WeType result."}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("out", type=Path)
    p.add_argument("--native-exit", type=int, required=True)
    args = p.parse_args()
    log = args.out / "ime-events.jsonl"
    rows = [json.loads(line) for line in log.read_text().splitlines() if line.strip()] if log.exists() else []
    attach_candidate_pixels(rows, args.out)
    report = evaluate(rows, args.native_exit)
    (args.out / "receipt.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps(report, ensure_ascii=False))
    return 0 if report["status"] == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
