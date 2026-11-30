"""Join an original full-path yellow notice to its prepared command, worker and physical samples."""
import json
import math
import uuid


def number(value):
    return type(value) in (float, int) and math.isfinite(value)


def original_focus(row, first):
    # The raw original-owner AX error is evidence even when another app became front.
    for name in ("ownerContextOpen", "ownerContextClose"):
        context = row.get(name, {})
        if (context.get("ownerPID") != first["pid"] or context.get("ownerBirth") != first["birth"]
                or type(context.get("frontPID")) is not int or type(context.get("frontBirth")) is not int
                or type(context.get("ownerFocusAXError")) is not int):
            return False
    start, end = row["ownerContextOpen"], row["ownerContextClose"]
    return all(start[k] == end[k] for k in ("frontPID", "frontBirth"))


def at_original_hidden(row, first, peer, hidden, command):
    fixture, surface = row.get("fixture", {}), row.get("a0Surface", {})
    sibling = row.get("a1Surface", {})
    return (row.get("originalReceivers") is True and row.get("homeCurrent") is True and original_focus(row, first)
            and row.get("a0AXMin") is False and row.get("a1AXMin") is False and row.get("a0HomeListed") is False
            and row.get("a0Spaces") == [hidden] and row.get("a1Spaces") == [peer["hiddenSpace"]]
            and surface.get("confirmed") is True and surface.get("onscreen") is False
            and sibling.get("confirmed") is True and sibling.get("onscreen") is False
            and row.get("originalDockTileCount") == 0 and fixture.get("a0Mini") is False
            and fixture.get("a1Mini") is False and fixture.get("command") == command)


def ticket_proof(product, path):
    proof = product.get("lastVisibleYellow") or {}
    out = {"confirmed": False, "operation14": "UNOBSERVED", "firstFailure": product.get("reasonBeforeCleanup")}
    try:
        begin = proof["yellowRequested"]
        end = proof.get("restoreRequested", (product.get("stageWindowShutdown") or {}).get("start"))
        if not number(begin) or not number(end) or begin >= end:
            return out
        enrolled = proof["enrolled"]
        first, sibling, bystander = enrolled
        identity = {k: first[k] for k in ("pid", "birth", "window")}
        owner = str(uuid.UUID(proof["ownerGeneration"])).upper()
        if (len({r["window"] for r in enrolled}) != 3 or len({r["group"] for r in enrolled}) != 3
                or first["pid"] != sibling["pid"] or first["birth"] != sibling["birth"] or bystander["pid"] == first["pid"]
                or proof["originalVisibleAlternates"] != [] or proof["keyboardInputs"] != 0):
            return out
        records = []
        earlier_worker = False
        with path.open() as source:
            for line in source:
                try:
                    row = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(row, dict) or not number(row.get("uptime")):
                    continue
                if begin <= row["uptime"] <= end:
                    records.append(row)
                elif row["uptime"] < begin and row.get("event") == "spacesHostLifecycle" and row.get("phase") == "worker-request-enter":
                    earlier_worker = True

        def select(event, phase, **facts):
            return [r for r in records if r.get("event") == event and r.get("phase") == phase
                    and all(r.get(k) == v for k, v in facts.items())]

        native = select("independentStageProduct", "minimize-window-notice", key=identity, notification="AXWindowMiniaturized")
        notices = select("independentStageProduct", "minimize-notice-confirmed", key=identity, generation=owner)
        rejects = select("independentStageProduct", "minimize-drain-rejected", key=identity, generation=owner)
        hides = select("spacesHostLifecycle", "worker-request-enter", operation=14)
        # An empty or production-policy trace cannot establish non-dispatch.
        # A positive refusal on this original notice before command preparation
        # can do so if the same run actually emitted the transport entry stream.
        prepared = select("stageEngineLifecycle", "minimized-original-command", **identity, generation=owner)
        not_prepared = (earlier_worker and len(native) == len(notices) == len(rejects) == 1 and not prepared
                        and native[0]["uptime"] <= notices[0]["uptime"] <= rejects[0]["uptime"])
        out.update(nativeNoticeTimes=[r["uptime"] for r in native], notices=[r.get("noticeID") for r in notices],
                   rejections=[{"time": r["uptime"], "error": r.get("error")} for r in rejects],
                   operation14=("REQUESTED" if hides else "NOT_DISPATCHED" if not_prepared else "NO_MATCHING_REQUEST_IN_TRACE"),
                   hideCount=len(hides), earlierWorkerTrace=earlier_worker)
        if len(hides) != 1:
            return out
        enter, = hides
        intent, epoch = enter["intent"], enter["epoch"]
        uuid.UUID(intent)
        same = {"intent": intent, "epoch": epoch}
        exits = select("spacesHostLifecycle", "worker-request-exit", operation=14, **same)
        out.update(intent=intent, epoch=epoch, hideExits=exits)
        if len(exits) != 1:
            return out
        hide, = exits
        out["operation14"] = "RETURNED" if hide.get("terminalReceipt") is True else "UNCONFIRMED"
        reads = select("spacesHostLifecycle", "worker-request-exit", operation=2, **same)
        out["readbackExits"] = reads
        native_notice, = native
        notice, = notices
        notice_id = notice["noticeID"]
        uuid.UUID(notice_id)
        pending, = select("independentStageProduct", "minimize-notice-pending", key=identity, generation=owner, noticeID=notice_id)
        bound, = select("stageEngineLifecycle", "minimized-original-command", **identity, generation=owner,
                        intent=intent, noticeID=notice_id, home=first["home"], group=first["group"],
                        member=first["member"], lifetime=first["lifetime"])
        read, = select("spacesHostLifecycle", "worker-request-enter", operation=2, **same)
        verified, = reads
        if not all(r.get("terminalReceipt") is True and r["status"] == 0 and r["cancelled"] is False
                   and r["flags"] & 174 == 174 for r in (hide, verified)):
            return out
        hidden = proof["hiddenSpace"]
        one, two = select("stageEngineLifecycle", "minimized-original-post", intent=intent, window=first["window"],
                          generation=owner, lifetime=first["lifetime"], hiddenSpace=hidden)
        retired, = select("independentStageProduct", "minimize-event-retired", key=identity, generation=owner)
        deadline = enter["requestStartUptime"] + enter["timeoutMilliseconds"] / 1000
        stamps = [begin, native_notice["uptime"], pending["uptime"], notice["uptime"], bound["uptime"],
                  enter["requestStartUptime"], hide["uptime"], read["requestStartUptime"], verified["uptime"],
                  one["uptime"], two["uptime"]]
        if stamps != sorted(stamps) or not (two["uptime"] <= deadline and two["uptime"] <= retired["uptime"] <= end
                and (one["index"], two["index"]) == (0, 1) and one["sequence"] < two["sequence"]):
            return out
        baseline = proof["beforeYellow"]
        native_command = baseline["fixture"]["command"] + 1
        rows = proof["samples"]
        native_min = [r for r in rows if r.get("originalReceivers") is True and r.get("a0AXMin") is True
                      and r.get("fixture", {}).get("a0Mini") is True and r["fixture"].get("command") == native_command
                      and r.get("a0Spaces") == [first["home"]] and r.get("a0HomeListed") is True
                      and r["fixture"]["uptime"] >= begin]
        dock_birth = baseline["dockBirth"]
        standalone = any(r.get("dockBirth") == dock_birth and r.get("originalDockTileCount") == 1 for r in native_min)
        icon = bool(native_min) and all(r.get("dockBirth") == dock_birth and r.get("dockApplicationMode") is True
            and r.get("originalApplicationDockItems") == 1 and r.get("originalDockTileCount") == 0 for r in [baseline, *rows])
        mode = "standaloneWindowTile" if standalone else "originalApplicationIcon" if icon else "unconfirmed"
        after = [r for r in rows if verified["uptime"] <= r["start"] < r["end"] <= deadline
                 and r.get("fixture", {}).get("uptime", 0) >= verified["uptime"]
                 and r.get("dockBirth") == dock_birth and at_original_hidden(r, first, sibling, hidden, native_command)]
        pair = next(([a["end"], b["end"]] for a, b in zip(after, after[1:]) if a["end"] <= b["start"]
                     and a["fixture"]["uptime"] < b["fixture"]["uptime"]), [])
        out.update(deadline=deadline, originalPostSequences=[one["sequence"], two["sequence"]],
                   originalNotice=notice_id, nativeMinimizedReads=len(native_min), dockMode=mode, independentPostEnds=pair)
        held = {r["window"]: r for r in proof["held"]}
        same_holds = len(held) == 3 and all(all(held[r["window"]][k] == r[k] for k in ("group", "member", "lifetime"))
                        and held[r["window"]]["hiddenSpace"] == (hidden if r is first else r["hiddenSpace"]) for r in enrolled)
        presses = [r for r in product.get("events", []) if r.get("phase") == "R4AccessibilityButton"]
        actual_restore = (len(presses) == 2 and [r.get("step") for r in presses] == ["lastVisiblePrepare", "yellowButtonRestore"]
            and all(r.get("group") == first["group"] and r.get("window") == first["window"]
                and r.get("newSelection") is True and r.get("route") == "externalAXPress" for r in presses)
            and presses[0]["inputUptime"] < begin and end <= presses[1]["inputUptime"]
            and presses[1].get("selectedIdentifier") in ("native-held-group:" + first["group"], "stage-group-select:" + first["group"]))
        out["actualHeldGroupPress"] = actual_restore
        out["confirmed"] = bool(actual_restore and proof["yellowAcknowledged"] is True and dock_birth and pair and mode != "unconfirmed"
            and native_min and same_holds and not rejects and proof["heldMember"] == first["member"]
            and proof["heldGroup"] == first["group"] and proof["originalMember"] == first["member"]
            and proof["originalGroup"] == first["group"] and proof["lifetime"] == first["lifetime"]
            and len(proof["heldPhysical"]) == 2 and at_original_hidden(proof["beforeRestore"], first, sibling, hidden, native_command))
    except (ValueError, KeyError, TypeError, OSError):
        pass
    return out
