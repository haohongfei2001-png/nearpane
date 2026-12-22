"""Join a read-only same-app yellow observation to the real Host's single original operation 14."""
import json
import math
import uuid


def ticket_proof(product, log):
    proof = product.get("naturalSibling") or {}
    wanted = proof.get("yellowRequested")
    result = {"confirmed": False}
    if type(wanted) not in (float, int):
        return result
    rows = []
    try:
        with log.open() as source:
            for line in source:
                try:
                    item = json.loads(line)
                except ValueError:
                    continue
                if (isinstance(item, dict) and item.get("event") == "spacesHostLifecycle" and
                        item.get("phase") in ("worker-request-enter", "worker-request-exit") and
                        item.get("operation") in (14, 2) and item.get("uptime", 0) >= wanted):
                    rows.append(item)
        entered, = [r for r in rows if r["operation"] == 14 and r["phase"] == "worker-request-enter"]
        intent = str(uuid.UUID(entered["intent"]))
        same = [r for r in rows if r.get("intent") == entered["intent"] and r.get("epoch") == entered["epoch"]]
        hide, = [r for r in same if r["operation"] == 14 and r["phase"] == "worker-request-exit"]
        read, = [r for r in same if r["operation"] == 2 and r["phase"] == "worker-request-enter"]
        verified, = [r for r in same if r["operation"] == 2 and r["phase"] == "worker-request-exit"]
        start = entered["requestStartUptime"]
        deadline = start + entered["timeoutMilliseconds"] / 1000
        result.update(intent=intent, epoch=entered["epoch"], start=start, deadline=deadline,
                      hideEnd=hide["uptime"], readbackEnd=verified["uptime"])
        typed = all(r["terminalReceipt"] is True and r["status"] == 0 and r["cancelled"] is False and
                    (r["flags"] & 174) == 174 for r in (hide, verified))
        original = wanted < proof["naturalReadEnd"] <= start <= hide["uptime"] <= read["requestStartUptime"] <= verified["uptime"] < deadline
        samples = [r for r in proof.get("samples", []) if r.get("removedFromDock") is True and
                   verified["uptime"] <= r["start"] < r["end"] <= deadline and
                   r.get("fixture", {}).get("uptime", 0) >= verified["uptime"]]
        pair = next(((a, b) for a,b in zip(samples,samples[1:]) if a["end"] <= b["start"] and
                     a["fixture"]["uptime"] < b["fixture"]["uptime"] and a["a0Spaces"] == b["a0Spaces"] == [proof["hiddenSpace"]]), None)
        result["postReadbacks"] = [r["end"] for r in pair] if pair else []
        result["confirmed"] = bool(typed and original and pair and proof["heldMember"] == proof["originalMember"] and
                                   proof["remainingGroup"] == proof["originalGroup"] and proof["heldGroup"] != proof["originalGroup"] and
                                   proof["remainingMember"] == proof["siblingMember"] and proof["restoredByHeldGroupPress"] is True and
                                   proof["siblingInput"]["confirmed"] is True and proof["siblingInput"]["posted"] >= pair[-1]["end"])
    except (ValueError, KeyError, TypeError, OSError):
        pass
    return result

def worker_focus_proof(product, ticket, path):
    """Read the original worker's decision and both post-clear confirmations within its HIDE."""
    result = {"confirmed": False, "route": "unconfirmed"}
    try:
        first = product["naturalSibling"]
        original, sibling = first["a0"], first["a1"]
        pid, birth = first["beforeYellow"]["pid"], first["beforeYellow"]["birth"]
        if any(type(v) is not int or v <= 0 for v in (original, sibling, pid, birth)) or original == sibling:
            return result
        tags = {"spacesMinimizedSiblingFocus", "spacesMinimizedSiblingRaise", "spacesMinimizedSiblingRaiseRefused"}
        decisions = []
        previous = ticket["start"]
        with path.open() as source:
            for line in source:
                try:
                    rec = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(rec, dict) or rec.get("event") not in tags:
                    continue
                stamp = rec["uptime"]
                if (type(stamp) not in (int, float) or not math.isfinite(stamp) or not previous <= stamp <= ticket["hideEnd"]
                        or (rec["pid"], rec["birth"], rec["original"], rec["sibling"]) != (pid, birth, original, sibling)):
                    return result
                previous = stamp
                if rec["event"] == "spacesMinimizedSiblingFocus":
                    if (rec["frontPID"], rec["frontBirth"]) != (pid, birth):
                        return result
                    disposition = rec["disposition"]
                    if (disposition, rec["actualFocus"]) not in ((1, sibling), (2, original)):
                        return result
                    decisions.append("sibling" if disposition == 1 else "original")
                elif rec["event"] == "spacesMinimizedSiblingRaise" and rec["axError"] == 0:
                    decisions.append("raise")
                else:
                    return result
        result["decisions"] = decisions
        # One pre-slot and one pre-clear original receiver, then two post-clear samples.
        if len(decisions) >= 4 and set(decisions) == {"sibling"}:
            return dict(result, confirmed=True, route="visibleSiblingRetained")
        if decisions.count("raise") == 1:
            i = decisions.index("raise")
            before, after = decisions[:i], decisions[i+1:]
            if before[:2] == ["sibling"] * 2 and "original" in before and len(after) >= 2 and set(after) == {"sibling"}:
                stolen = before.index("original")
                if set(before[stolen:]) == {"original"}:
                    return dict(result, confirmed=True, route="originalVisibleSiblingRaisedOnce")
    except (KeyError, ValueError, OSError, TypeError):
        pass
    return result
