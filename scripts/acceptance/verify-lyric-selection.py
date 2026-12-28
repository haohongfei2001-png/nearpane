"""Verify the native reader separately from Music transport (NP-011-LYRICS-RANGE-001)."""
import json
from pathlib import Path
import sys


def verify(receipt):
    def require(condition, message):
        if not condition:
            raise ValueError(message)

    stages = receipt["stages"]

    def one(name, **fields):
        hits = [s for s in stages if s["stage"] == name and all(s.get(k) == v for k, v in fields.items())]
        require(len(hits) == 1, f"Expected one {name} {fields}, got {len(hits)}")
        return hits[0]

    reader = receipt.get("fullLyrics")
    require(isinstance(reader, dict), "No native reader observation: " + str(receipt.get("reason") or "missing fullLyrics"))
    require(isinstance(reader.get("checks"), dict), "No native reader checks: " + str(reader.get("reason") or "incomplete run"))
    require(reader["checks"].get("nativeLyricLineSeek") and reader["checks"].get("seekPreservesPause")
            and reader["checks"].get("pausedCurrentLineAfterScrollReturn"), "Seek or return was not verified")
    song = reader["musicAfter"]
    target = reader["lineSeek"]["targetSeconds"]
    lines = [f"PATROL LINE {i:02d}" for i in range(80)]

    def copy(row, label):
        text = row.get("copied")
        require(text and len(text) == row["length"] and not row.get("unchanged"), f"{label}: Copy failed")
        music = row["music"]
        require(music["state"] == "paused" and music["title"] == song["title"]
                and abs(float(music["seconds"]) - target) < 1, f"{label}: playback moved")
        return text

    # The first drag starts exactly where the seek menu was opened. A single
    # space is a valid substring of the LRC but cannot be a two-line selection.
    first = one("lyrics-copy-result")
    a, b = first["cues"]
    require(one("lyrics-copy-drag")["posted"] and b == a + 1 and a >= 0 and b < len(lines), "Missing adjacent drag")
    pair = lines[a] + "\n" + lines[b]
    initial = copy(first, "after seek")
    require(initial in pair and initial.count("\n") == 1 and all(t.strip() for t in initial.split("\n")),
            f"After seek: expected both lyrics, got {initial!r}")

    trials = {}
    for label in ("single-a", "single-b", "forward", "backward", "forward-repeat", "last-line-reselect"):
        row = one("range-result", trial=label)
        require(row["posted"], f"{label}: drag missing")
        trials[label] = copy(row, label)
    forward = trials["forward"]
    require(forward == trials["backward"] == trials["forward-repeat"] and forward in pair
            and forward.count("\n") == 1, "Forward, reverse and repeat must select the same two rows")
    left, right = forward.split("\n")
    require(trials["single-a"] in left and trials["single-b"] in right
            and trials["last-line-reselect"] == trials["single-b"]
            and "LINE" in trials["single-a"] and "LINE" in trials["single-b"], "Truncated or stale row selection")

    document = "\n".join(lines)
    lengths = {}
    for direction in ("down", "up"):
        row = one("edge-result", direction=direction)
        start = one("edge-drag-start", direction=direction)
        text = copy(row, direction)
        visible = row["initialRange"]
        require(row["posted"] and row["crossedInitialRange"] and text in document
                and start["cue"] in visible, f"{direction}: failed to extend the selection outside the viewport")
        boundary = max(visible) + 1 if direction == "down" else min(visible) - 1
        anchor = text.split("\n")[0 if direction == "down" else -1]
        position = document.index(text) + (0 if direction == "down" else len(text) - 1)
        require(0 <= boundary < len(lines) and lines[boundary] in text and anchor.strip()
                and document.count("\n", 0, position) == start["cue"],
                f"{direction}: drag lost the starting or next offscreen line")
        lengths[direction] = len(text)
    returned = one("fullLyrics-viewport", snapshot="lyrics-edge-return")
    require(lines[int(target)] in [s.strip().upper() for s in returned["visibleCueRows"]], "Did not return to cue")
    return {"source": receipt["source"], "cues": [a, b], "first": initial, "forward": forward,
            "reselect": trials["last-line-reselect"], "edgeLengths": lengths}


if __name__ == "__main__":
    print(json.dumps(verify(json.loads(Path(sys.argv[1]).read_text()))))
