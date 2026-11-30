"""Join a read-only same-app yellow observation to the real Host's single original operation 14."""
import json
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
