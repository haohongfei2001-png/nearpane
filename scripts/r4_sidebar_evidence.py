"""Read indexed native group, sidebar and notebook observations for the R4 release gate."""
import json
import math
import re
from pathlib import Path
from uuid import UUID


def require(value, message):
    if not value:
        raise ValueError("R4 sidebar evidence: " + message)


def uuid(value):
    return str(UUID(value)).lower()


def indexed(root, paths, relative):
    require(isinstance(relative, str) and relative in paths, "unindexed observation")
    relative = Path(relative)
    path = root / relative
    require(not relative.is_absolute() and ".." not in relative.parts and not path.is_symlink()
            and path.resolve().is_relative_to(root.resolve()), "observation outside the evidence directory")
    result = json.loads(path.read_bytes())
    require(isinstance(result, dict), "unreadable observation")
    return result


def finite(x):
    return type(x) in (float, int) and math.isfinite(x)


def dimensions(value, size):
    if isinstance(value, str):
        # NSStringFromRect / NSStringFromSize emitted by the native reader.
        parts = re.fullmatch(r"[{}, 0-9.eE+\-]+", value)
        require(parts, "malformed AppKit geometry")
        value = [float(part) for part in re.findall(r"[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?", value)]
    require(isinstance(value, list) and len(value) == size and all(map(finite, value)), "incomplete geometry")
    return tuple(value)


def rect(value):
    result = dimensions(value, 4)
    require(min(result[2:]) > 0, "empty rectangle")
    return result


def group_selection(product):
    require(product.get("purpose") == "product" and product.get("productScenario") == "full"
            and product.get("status") == "PRODUCT_R4_PASS" and product.get("cleanup") is True
            and product.get("groupMergeSplit") == "PASS", "full production selection and return required")
    selection_observations(product["events"])


def selection_observations(events):
    require(sum(row.get("phase") == "crossAppJoin" for row in events) == 1
            and sum(row.get("phase") == "groupSplit" for row in events) == 1, "original group edit sequence")
    join = next(row for row in events if row.get("phase") == "crossAppJoin")
    group = uuid(join["group"])
    proved = {}
    for press in (row for row in events if row.get("phase") == "R4AccessibilityButton"):
        step, selection, window = press["step"], uuid(press["selection"]), press["window"]
        if not (step.startswith("singletonCycle/") or step in ("restoreCombinedGroup", "exactMemberWithinCombinedGroup")):
            continue
        require(press.get("route") == "externalAXPress" and press.get("newSelection") is True, "actual group press")
        matches = [r for r in events if r.get("phase") == "R4SwitchConfirmed" and r.get("step") == step
                   and uuid(r["selection"]) == selection and r.get("window") == window]
        require(len(matches) == 1 and len(matches[0]["observations"]) == 2, "two physical confirmations")
        first = None
        last_end = press["inputUptime"]
        for sample in matches[0]["observations"]:
            require(last_end <= sample["readStart"] <= sample["readEnd"] <= press["physicalDeadlineUptime"],
                    "original physical deadline")
            last_end = sample["readEnd"]
            polls = [r["observation"] for r in events if r.get("phase") == "R4PhysicalPoll" and r.get("step") == step
                     and uuid(r["selection"]) == selection and r["observation"].get("readStart") == sample["readStart"]
                     and r["observation"].get("readEnd") == last_end]
            require(len(polls) == 1 and polls[0].get("verified") is True and polls[0].get("windows") == sample["windows"],
                    "associated independent window read")
            rows = sample["windows"]
            require(len(rows) == 3 and len({r["number"] for r in rows}) == 3 and all(
                r["frameRequired"] is True and r["framePreserved"] is True and r["visibilityMatched"] is True
                and type(r["onScreen"]) is bool and r["onScreen"] == r["homeRequired"] == (r["space"] == r["home"])
                for r in rows), "original window frames and exclusive membership")
            visible = {r["number"] for r in rows if r["onScreen"]}
            focus = polls[0]["focus"]
            owner = next((r["pid"] for r in rows if r["number"] == window), None)
            require(owner and window in visible and focus.get("verified") is True and focus.get("focusedWindowRead") == 0
                    and focus["frontPIDBefore"] == focus["frontPID"] == focus["expectedPID"] == owner
                    and focus["focusedWindow"] == focus["expectedWindow"] == window, "exact visible AX focus")
            require(first is None or first == visible, "visible set changed between confirmations")
            first = visible
        if step.startswith("singletonCycle/"):
            require(first == {window}, "singleton visibility")
            proved.setdefault("singleton", set()).add(window)
        else:
            require(uuid(press["group"]) == group and len(first) == 2, "joined group membership")
            if step == "exactMemberWithinCombinedGroup":
                require(press.get("exactMember") is True, "specific member was not pressed")
            proved[step] = (first, window)
    restored, primary = proved["restoreCombinedGroup"]
    exact, secondary = proved["exactMemberWithinCombinedGroup"]
    require(len(proved["singleton"]) == 3 and restored == exact == {primary, secondary}, "both original members required")


def wheel_event(event, markers):
    marker = int(event["marker"])
    window = event["originalWindow"]
    require(marker > 0 and marker not in markers and type(window) is int and window > 0 and
            event["eventWindowNumber"] == event["receiverWindow"] == window and
            event["localWindows"] == [window] and event["routedEvents"] == 1 and
            int(event["wheelLines"]) != 0, "wheel event did not reach the original panel")
    markers.add(marker)
    return dimensions(event["before"], 2), dimensions(event["after"], 2)


def edge_pressure(native, edge):
    require(native.get("status") == "PASS" and native.get("schema") in (1,2), "unfinished pressure sequence")
    scenes = native["scenes"]
    require([s["groupCount"] for s in scenes] == [0, 3, 8, 0] and all(s["edge"] == edge for s in scenes),
            "incomplete edge sequence " + edge)
    sizes = ("voiceCopy", "voiceToggle", "fileCell")
    setup = scenes[0]
    files = set(setup["expectedFiles"])
    prefix = "file-board-item-" if native["schema"] == 2 else "tray-saved-file-"
    require(native["schema"] == 1 or native.get("fileBoardModuleID") == "com.holdsnow.nearpane.files",
            "independent file board allocation required")
    require(len(files) > 2 and all(f.startswith(prefix) for f in files), "one original file board required")
    vertical = edge in {"left", "right"}
    counts = [s["visibleFileRows"] for s in scenes]
    require(counts[0] == counts[-1] == 2 and (not vertical or counts[2] == 1), "tray row recovery")
    for count, scene in zip((0, 3, 8, 0), scenes):
        require(all(dimensions(scene[k], 2) == dimensions(setup[k], 2) and min(dimensions(scene[k], 2)) > 0 for k in sizes)
                and finite(scene["transcriptFontPoints"]) and scene["transcriptFontPoints"] == setup["transcriptFontPoints"]
                and scene["transcriptFontName"] == setup["transcriptFontName"]
                and scene["nativeLayoutVoiceLength"] == setup["nativeLayoutVoiceLength"] > 0, "control, text or active voice size")
        require(set(scene["expectedFiles"]) == files and set(scene["fileCells"]) <= files, "file identity changed")
        require(all(rect(box)[2:] == dimensions(setup["fileCell"], 2) for box in scene["fileCells"].values()), "cell scaled")
        groups = scene["groups"]
        require(len(groups) == count == len({uuid(g["group"]) for g in groups})
                and {g["window"] for g in groups} == {w["number"] for w in scene["nativeWindows"]["windows"]},
                "card mapping does not match original source windows")
        if count == 8:
            require(scene["idleNotesYielded"] is True and 0 < scene["fullCardsVisibleBeforeScroll"] < count
                    and (vertical or scene["fullCardsVisibleBeforeScroll"] in (2, 3)), "pressure or horizontal capacity")
    require(rect(scenes[-1]["panel"]) == rect(setup["panel"]) and rect(scenes[-1]["tray"]) == rect(setup["tray"]),
            "panel and tray did not return")
    crowded = scenes[2]
    markers = set()
    reached = set(crowded["groupsReached"])
    require(len(reached) == 8 and reached == set(crowded["groupAnchors"]), "eight distinct groups were not reached")
    moves = [wheel_event(row["wheel"], markers) for row in crowded["groupWheel"]]
    require(moves and any(a != b for a, b in moves), "no observed group scroll")
    if vertical:
        before, after = wheel_event(crowded["fileWheel"], markers)
        require(before != after and native["checks"].get("fileOverflowReached") is True, "file overflow")
    require(native["checks"].get("pausedVoiceCopiedToSessionPasteboard") is True and native["checks"].get("cursorReturned") is True,
            "paused voice or pointer did not return")


def fully_inside(box, clip):
    x, y, w, h = rect(box)
    a, b, cw, ch = rect(clip)
    return a - 1 <= x and b - 1 <= y and x + w <= a + cw + 1 and y + h <= b + ch + 1


def external_pressure(run, edge, read, file_witness):
    scenes = run["stages"]
    require(len(scenes) == 4, "pressure stage count")
    initial = None
    last = 0
    rows = []
    file_ids, allowed_files = set(), set(file_witness)
    prefix = "file-board-item-" if all(f.startswith("file-board-item-") for f in allowed_files) else "tray-saved-file-"
    require(len(allowed_files) > 2 and all(f.startswith(prefix) for f in allowed_files), "one original file-board cohort required")
    for n, scene in zip((0, 3, 8, 0), scenes):
        captures = [read(p) for p in scene["samples"]]
        require(captures, "missing original AX and CG observation")
        reached, initial_cards = set(), set()
        for i, sample in enumerate(captures):
            require(sample["start"] > last and sample["stageManagerEnabled"] is False, "unordered reads or native takeover")
            last = sample["end"]
            docs = {f"{r['pid']}:{r['number']}" for r in sample["documents"] if r["onscreen"] and not r["minimized"]
                    and r["spaces"] == [sample["home"]]}
            require(len(docs) == n == len(sample["documents"]), "fixture window count")
            controls = {r["identifier"].lower(): r for r in sample["controls"]}
            require(len(controls) == len(sample["controls"]), "duplicate controls")
            require(not any(key.startswith(("voice-", "quick-notes-")) for key in controls),
                    "unexpected control outside the three-module release preset")
            cells = {key: r for key, r in controls.items() if key.startswith(prefix)}
            require(cells and set(cells) <= allowed_files and not any(key.startswith("tray-saved-screenshot-") for key in controls),
                    "unexpected tray cohort")
            require(not any(key.startswith("tray-saved-file-" if prefix == "file-board-item-" else "file-board-item-") for key in controls),
                    "combined tray and independent file board evidence cannot be mixed")
            panel_ids = {r["panel"] for r in cells.values()}
            require(len(panel_ids) == 1, "unrelated tray panel")
            panel, = [r for r in sample["panels"] if r["window"] in panel_ids]
            bounds = rect(panel["frame"])
            x, y, w, h = bounds
            sx, sy, sw, sh = rect(sample["display"])
            distances = {"left": abs(x - sx), "right": abs(x + w - sx - sw),
                         "top": abs(y - sy), "bottom": abs(y + h - sy - sh)}
            opposing = {"left": "right", "right": "left", "top": "bottom", "bottom": "top"}[edge]
            require((w > h if edge in ("top", "bottom") else h > w) and distances[edge] < distances[opposing],
                    "different screen edge")
            cell_sizes = {rect(r["frame"])[2:] for r in cells.values()}
            require(len(cell_sizes) == 1, "unequal file sizes")
            unit = cell_sizes.pop()
            if initial is None:
                initial = unit, bounds
            require(unit == initial[0], "control scaling")
            rendered = {key for key, r in cells.items() if r.get("viewport") and fully_inside(r["frame"], r["viewport"])}
            file_ids.update(rendered)
            if i == 0:
                rows.append(len({round(rect(cells[key]["frame"])[1]) for key in rendered}))
            visible_cards = cards(sample, "current-desktop-window:")
            visible = {key for key, r in visible_cards.items() if r.get("viewport") and fully_inside(r["frame"], r["viewport"])}
            require(set(visible_cards) <= docs, "unexpected original window control")
            reached.update(visible)
            if i == 0: initial_cards = visible
        if n == 8:
            require(reached == docs and 0 < len(initial_cards) < n and (edge in ("left", "right") or len(initial_cards) in (2, 3)),
                    "eight real cards and reachable overflow required")
        elif n == 0:
            require(bounds == initial[1], "original panel not restored")
    require(file_ids == allowed_files and 0 < rows[0] == rows[-1] <= 2 and 0 < rows[2] <= rows[0],
            "file rows or accessible overflow")


def pressure_scroll(action, first, edge, second=None):
    anchor = action["anchor"]
    schema = action.get("schema")
    require(schema in (1,2), "unknown native scroll schema")
    file_prefix = "file-board-item-" if schema == 2 else "tray-saved-file-"
    file = anchor.startswith(file_prefix)
    source = first["controls"] if file else first["cards"]
    matches = [r for r in source if r["identifier"] == anchor and r["panel"] == action["window"]
               and r.get("viewport") and fully_inside(r["frame"],r["viewport"])]
    require(len(matches)==1 and (file or anchor.startswith("current-desktop-window:")), "different native scroll anchor")
    axis = "horizontal" if edge in ("top","bottom") else "vertical"
    if action.get("route") == "nativeViewport":
        require(schema == 2, "legacy scrollbar evidence cannot claim native viewport input")
        direction, requested_axis = action.get("direction"), action.get("axis")
        require(requested_axis in ("horizontal","vertical") and direction in ("forward","backward")
                and (file or (requested_axis == axis and direction == "forward")), "wrong original viewport direction")
        require(not any(key in action for key in ("before","after","minimum","maximum")),
                "native viewport input cannot manufacture scrollbar values")
        frame, clip = rect(matches[0]["frame"]), rect(matches[0]["viewport"])
        require(all(abs(a-b)<=1 for a,b in zip(rect(action["anchorFrame"]),frame))
                and all(abs(a-b)<=1 for a,b in zip(rect(action["viewport"]),clip)), "different original input viewport")
        counts = action.get("beforeHID")
        require(isinstance(counts,list) and len(counts)==5 and all(type(v) is int and v>=0 for v in counts)
                and action.get("afterHID") == counts and action.get("issued") is True
                and finite(action.get("inputUptime")) and action["start"] <= action["inputUptime"] <= action["end"],
                "native viewport input or unchanged physical input missing")
        page = ("AXScrollDownByPage" if direction == "forward" else "AXScrollUpByPage") if requested_axis == "vertical" else (
            "AXScrollRightByPage" if direction == "forward" else "AXScrollLeftByPage")
        if action["action"] == "CGScrollWheel":
            x,y = dimensions(action["inputPoint"],2)
            delta = action.get("wheelDelta")
            require(action.get("posted") is True and action.get("sourceState") == "private" and action.get("tap") == "session"
                    and type(delta) is int and 0<abs(delta)<=32767 and (delta<0)==(direction=="forward")
                    and frame[0]<=x<=frame[0]+frame[2] and frame[1]<=y<=frame[1]+frame[3]
                    and not (action.get("actionsRead") == 0 and page in action.get("advertisedActions",[])),
                    "original native wheel posting missing or wrong target/direction")
        else:
            require(action["action"] == page and action.get("actionsRead") == 0
                    and page in action.get("advertisedActions",[]) and action.get("axError") == 0,
                    "advertised native page action was not accepted")
        require(isinstance(second,dict), "independent post-scroll observation required")
        prefix = file_prefix if file else "current-desktop-window:"
        def original_rows(sample):
            rows = [r for r in sample["controls" if file else "cards"]
                    if r["identifier"].startswith(prefix) and r["panel"] == action["window"] and r.get("viewport")
                    and all(abs(a-b)<=1 for a,b in zip(rect(r["viewport"]),clip))]
            result = {r["identifier"]:r for r in rows}
            require(len(result)==len(rows), "duplicate original scroll controls")
            return result
        before_rows, after_rows = original_rows(first), original_rows(second)
        before_visible = {key for key,row in before_rows.items() if fully_inside(row["frame"],row["viewport"])}
        after_visible = {key for key,row in after_rows.items() if fully_inside(row["frame"],row["viewport"])}
        coordinate = 0 if requested_axis == "horizontal" else 1
        moved = False
        for key in before_rows.keys() & after_rows.keys():
            old, new = rect(before_rows[key]["frame"]), rect(after_rows[key]["frame"])
            if all(abs(a-b)<=1 for a,b in zip(old[2:],new[2:])):
                distance = new[coordinate]-old[coordinate]
                moved |= (distance < -0.5 if direction == "forward" else distance > 0.5)
        require(moved or bool(after_visible-before_visible),
                "independent original controls did not move or become visible after native input")
        return
    if not file or "direction" not in action:
        require(action["axis"] == axis and action["action"] in ("AXIncrement","AXValue")
                and action["before"] < action["after"], "wrong group rail or changed legacy scroll evidence")
        return
    before, after, low, high = (action[k] for k in ("before","after","minimum","maximum"))
    direction = action["direction"]
    anchor_frame = rect(matches[0]["frame"])
    viewport = rect(matches[0]["viewport"])
    require(action["axis"] in ("horizontal","vertical") and direction in ("forward","backward")
            and all(finite(v) for v in (low,high,before,after)) and low<=min(before,after)<max(before,after)<=high
            and (before < after) == (direction == "forward") and action["action"] in
                ("AXValue","AXIncrement" if direction == "forward" else "AXDecrement")
            and all(abs(a-b)<=1 for a,b in zip(rect(action["anchorFrame"]),anchor_frame))
            and all(abs(a-b)<=1 for a,b in zip(rect(action["viewport"]),viewport)),
            "file warehouse scroll lacks original clip, native range or change in the requested direction")


def pressure_projections(run, edge, read, worker, nonce):
    """Tie the native cards to the signed Host's actual singleton group directory."""
    from r4_lifecycle_gate import check_readback
    folder = Path(run["homeBefore"]).parent
    baseline = read(str(folder/"before-delivery/engine-result.json"))
    topology = baseline.get("originalManagedDesktopTopology")
    require(Path(run["homeAfter"]).parent == folder and baseline.get("nonce") == nonce
            and isinstance(topology, list) and topology, "pressure return lacks its original managed desktop baseline")
    _, before = check_readback(read(run["homeBefore"]), nonce, worker, "home", managed_topology=topology)
    _, after = check_readback(read(run["homeAfter"]), nonce, worker, "home", managed_topology=topology)
    require(len(before) == 3 and before == after, "original frames and membership changed during pressure")
    pids = {(p,b) for p,b,_ in before}
    require(len(pids) == 2, "original two fixture processes required")
    challenge, prior_end, requests = None, 0, set()
    for count, stage in zip((0,3,8,0),run["stages"],strict=True):
        request = read(stage["projection"])
        session = uuid(request["challenge"])
        require((challenge is None or challenge == session) and uuid(request["nonce"]) == nonce
                and (request["hostPID"],request["hostBirth"]) == (worker["hostPID"],worker["hostBirth"])
                and uuid(request["originalGeneration"]) == uuid(worker["generation"])
                and request["edge"] == edge and request["count"] == count and prior_end < request["uptime"]
                and uuid(request["request"]) not in requests, "different signed pressure checkpoint")
        challenge = session
        requests.add(uuid(request["request"]))
        groups = request["groups"]
        projection = {(r["pid"],r["birth"],r["number"]) for r in groups}
        require(len(projection) == len(groups) == count == len({uuid(r["group"]) for r in groups})
                and {(p,b) for p,b,_ in projection} <= pids and
                (not count or set(before) <= projection), "duplicate or foreign real group projection")
        owners = [read(path) for path in stage["fixtures"]]
        require(len(owners) == 2 and {(f["pid"],f["birth"]) for f in owners} == pids
                and all(uuid(f["nonce"]) == nonce and f["signedFixtureMode"] == "pressure" for f in owners),
                "different fixture enrollment")
        documents = {(f["pid"], f["birth"], r["number"]) for f in owners for r in f["windows"]
                     if r["visible"] and not r["miniaturized"]}
        require(documents == projection,"fixture AppKit and product directory disagree")
        samples = [read(p) for p in stage["samples"]]
        require(samples and all(type(s["additionalOrdinaryCount"]) is int and s["additionalOrdinaryCount"] == 0 and s["start"] >= request["uptime"] and
                {(r["pid"],r["birth"],r["number"]) for r in s["documents"]} == projection for s in samples),
                "external physical roster differs from original directory")
        fixture_frames = {(f["pid"],f["birth"],w["number"]):rect(w["frame"]) for f in owners for w in f["windows"] if w["visible"]}
        for sample in samples:
            _, display_y, _, display_h = rect(sample["display"])
            require(display_y == 0, "single primary display coordinates required")
            for row in sample["documents"]:
                key = (row["pid"],row["birth"],row["number"])
                x,y,w,h = fixture_frames[key]
                box = rect(row["frame"])
                require(all(abs(a-b) <= 1 for a,b in zip(box,(x,display_h-y-h,w,h)))
                        and (key not in before or all(abs(a-b) <= 1 for a,b in zip(box,before[key][0]))),
                        "original AX/CG and retained AppKit document frames differ")
        prior_end = samples[-1]["end"]
        actions = [read(path) for path in stage["scroll"]]
        require(len(actions) == len(samples)-1 and (count == 8 or not actions),
                "scroll and actual panel views are disconnected")
        for first, action, second in zip(samples, actions, samples[1:]):
            require(uuid(action["nonce"]) == nonce and uuid(action["challenge"]) == challenge
                    and action["event"] == "signedSidebarScroll"
                    and (action["hostPID"],action["hostBirth"],action["hostCDHash"]) ==
                    (worker["hostPID"],worker["hostBirth"],worker["hostCDHash"])
                    and first["end"] <= action["start"] < action["end"] < second["start"],
                    "scroll did not act on the original visible panel control")
            pressure_scroll(action,first,edge,second)


def notebook(raw):
    checks = {row["check"]: row for row in raw["checks"]}
    require(raw.get("status") == "PASS" and raw.get("applicationEventLoopRunning") is True, "native notebook session")
    for key, kind in (("open-tasks-end-menu", "appkit-context-menu-action"),
                      ("open-tasks-end-priority", "production-state-readback"),
                      ("open-tasks-durable", "production-state-readback"),
                      ("closing-last-task-list-idles-board", "production-state-readback")):
        require(checks[key].get("passed") is True and checks[key].get("evidenceKind") == kind, "explicit note end " + key)


def member_identity(row):
    return row["pid"], row["birth"], row["number"]


def bound_sample(raw, worker, session, event="sidebarGroupRead"):
    require(raw.get("event") == event and raw.get("schema") == 1 and
            (raw["hostPID"], raw["hostBirth"]) == (worker["hostPID"], worker["hostBirth"]) and
            raw["hostExecutable"] == worker["hostExecutable"] and raw["hostCDHash"] == worker["hostCDHash"]
            and uuid(raw["nonce"]) == session and 0 < raw["start"] <= raw["end"] and raw["home"] > 0,
            "wrong installed sidebar observation")
    return raw


def cards(sample, prefix):
    rows = [r for r in sample["cards"] if r["identifier"].startswith(prefix)]
    by_id = {r["identifier"][len(prefix):].lower(): r for r in rows}
    require(len(rows) == len(by_id), "duplicate control")
    return by_id


def member_bounds(members):
    frames = [rect(row["frame"]) for row in members]
    require(frames, "missing original group geometry")
    left, top = min(r[0] for r in frames), min(r[1] for r in frames)
    right, bottom = max(r[0] + r[2] for r in frames), max(r[1] + r[3] for r in frames)
    return rect([left, top, right - left, bottom - top])


def verify_member_frame(tile, original, canvas, content):
    cx, cy, cw, ch = rect(canvas["frame"])
    # SpacePreviewGeometry fits this group's complete window union. Display
    # bounds neither add empty desktop margins nor crop an offscreen portion.
    dx, dy, dw, dh = content
    x, y, w, h = rect(original["frame"])
    require(all(abs(a - b) <= 1 for a, b in zip(rect(original["cgFrame"]), (x, y, w, h))),
            "CG and AX disagree on the visible original")
    scale = min(cw / dw, ch / dh)
    expected = (cx + (cw - dw * scale) / 2 + (x - dx) * scale,
                cy + (ch - dh * scale) / 2 + (y - dy) * scale, w * scale, h * scale)
    require(tile["panel"] == canvas["panel"] and
            all(abs(a - b) <= 1.5 for a, b in zip(rect(tile["frame"]), expected)),
            "member projection differs from its native geometry")


def projection_kind(sample, native_order, tiles):
    ordered = [tiles[n] for n in native_order if n in tiles]
    require(len(ordered) == len(tiles) == len({r["identifier"] for r in ordered}), "native z-order")
    if len(ordered) == 1:
        return "singleton"
    a, b = (rect(tile["frame"]) for tile in ordered)
    x0, x1 = max(a[0], b[0]), min(a[0] + a[2], b[0] + b[2])
    y0, y1 = max(a[1], b[1]), min(a[1] + a[3], b[1] + b[3])
    if x1 - x0 <= 2 or y1 - y0 <= 2:
        return "pair"
    identifiers = {r["identifier"].lower() for r in ordered}
    hit, = [r for r in sample["intersections"] if {s.lower() for s in r["members"]} == identifiers]
    px, py = dimensions(hit["point"], 2)
    require(hit["axStatus"] == 0 and x0 < px < x1 and y0 < py < y1 and
            (hit["receiver"] or "").lower() == ordered[0]["identifier"].lower(),
            "overlap does not expose the original front member")
    return "overlap"


def visible_pair_layout(sample, group):
    rect(sample["display"])
    actual = [row for row in sample["members"] if row["visible"] is True and row["atHome"] is True
              and row["space"] == sample["home"] and row["minimized"] is False]
    containers = cards(sample,"native-window-group:")
    choices = cards(sample,"stage-group-select:")
    members = cards(sample,"native-space-window:")
    require(len(actual) == 2 and set(containers) == set(choices) == {group} and len(members) == 2
            and not cards(sample,"current-desktop-window:"), "one composed visible card and two physical members required")
    container, choice = containers[group], choices[group]
    cx, cy, cw, ch = rect(choice["frame"])
    require((choice.get("parentGroup") or "").lower() == container["identifier"].lower()
            and choice["panel"] == container["panel"] and min(cw, ch) > 16
            and all(abs(a - b) <= 1.5 for a, b in zip(rect(container["frame"]), (cx, cy, cw, ch))),
            "group choice outside the original visible card")
    # The visible background button spans the outer card, including its 8pt
    # margin; member images occupy the inner SpacePreviewCard canvas.
    canvas = dict(choice, frame=[cx + 8, cy + 8, cw - 16, ch - 16])
    content = member_bounds(actual)
    display = uuid(sample["displayID"])
    projected = {}
    for row in actual:
        key = f"{display}:{sample['home']}:{row['pid']}:{row['number']}"
        tile = members.get(key)
        require(tile and (tile.get("parentGroup") or "").lower() == container["identifier"].lower(),
                "missing original visible member in its composed card")
        verify_member_frame(tile, row, canvas, content)
        projected[row["number"]] = tile
    require(len(projected) == 2, "two distinct original windows required")
    return projection_kind(sample, sample["frontToBack"], projected)


def group_layout(before, held, ledger, group):
    require(before["end"] < held["start"] and before["home"] == held["home"]
            and before["display"] == held["display"] and not before["stageManagerEnabled"]
            and not held["stageManagerEnabled"], "changed desktop during group measurement")
    rect(before["display"])
    original = {member_identity(r): r for r in before["members"]}
    parked = {member_identity(r): r for r in held["members"]}
    require(original.keys() == parked.keys() and len(original) == 3, "original fixture census")
    records = [r for r in ledger["owned"] if uuid(r["group"]) == group]
    require(ledger.get("pending") is None and len(records) in (1, 2), "committed original group required")
    group_cards = cards(held, "native-held-group:")
    require(group in group_cards and group not in cards(held, "observed-window-group:"), "visible and held cards overlap")
    card = group_cards[group]
    tiles = cards(held, "held-window:")
    content = member_bounds([original[member_identity(row["original"]["window"])] for row in records])
    numbers = {}
    for record in records:
        key = member_identity(record["original"]["window"])
        src, target = original[key], parked[key]
        require(src["visible"] is True and src["atHome"] is True and not src["minimized"] and
                target["visible"] is False and target["atHome"] is False and not target["minimized"] and
                target["space"] == record["hidden"]["hiddenSpaceID"] and member_identity(record["hidden"]["window"]) == key
                and uuid(record["original"]["lifetime"]) == uuid(record["hidden"]["lifetime"]), "held member correspondence")
        member = uuid(record["member"])
        require(member in tiles and tiles[member]["panel"] == card["panel"], "original member control")
        # The held group button is already inside SpacePreviewCard's padding.
        verify_member_frame(tiles[member], src, card, content)
        numbers[key[-1]] = tiles[member]
    return projection_kind(held, before["frontToBack"], numbers)


def group_return(before, held, restored, ledger, group, selected):
    require(len(restored) == 2, "missing separate group return reads")
    source = {member_identity(row): row for row in before["members"]}
    by_id = {uuid(record["member"]): member_identity(record["original"]["window"])
             for record in ledger["owned"] if uuid(record["group"]) == group}
    focus = by_id[uuid(selected)]
    visible = set(by_id.values())
    order = [key for key in before["frontToBack"] if key in {identity[-1] for identity in visible}]
    expected = [focus[-1], *[number for number in order if number != focus[-1]]]
    previous = held["end"]
    for sample in restored:
        require(previous < sample["start"] <= sample["end"] and not sample["stageManagerEnabled"]
                and sample["display"] == before["display"] and sample["home"] == before["home"],
                "group return changed original desktop")
        previous = sample["end"]
        rows = {member_identity(row): row for row in sample["members"]}
        require(rows.keys() == source.keys() and len(rows) == len(sample["members"])
                and {key for key, row in rows.items() if row["focused"] is True} == {focus}, "original selected member focus")
        require([n for n in sample["frontToBack"] if n in expected] == expected, "returned group stacking")
        for key, row in rows.items():
            require(row["visible"] is (key in visible) and row["atHome"] is (key in visible)
                    and not row["minimized"], "returned group membership")
            if key in visible:
                for field in ("frame", "cgFrame"):
                    require(all(abs(a - b) <= 1 for a, b in zip(rect(row[field]), rect(source[key][field]))),
                            "returned original window geometry")


def verify_geometry_cases(geometry, root, paths, package, verify_installed_worker):
    from r4_lifecycle_gate import verify_worker_archive, check_readback

    kinds = set()
    for case in geometry["cases"]:
        # prepareHeldGroupEdit -> prepareForGroupEdit returns the previous worker
        # before the product changes membership. Within a case every observation
        # belongs to one live owner, and its own terminal and home pair are required.
        worker, nonce = case["worker"], uuid(case["nonce"])
        samples = [bound_sample(indexed(root, paths, path), worker, nonce)
                   for path in (case["visible"],case["held"],*case["restored"])]
        before, held, *restored = samples
        members = {member_identity(r):r for r in before["members"]}
        raw = verify_worker_archive(worker,paths,root,package,verify_installed_worker,nonce=nonce,phase="product",windows=members)
        owner = raw["owner"]
        require(uuid(owner["generation"]) == uuid(case["generation"]), "different original owner generation")
        points = case["checkpoints"]
        require(len(points) == len(samples) == 4, "missing original case boundary")
        for stage,point,sample,path in zip(("visible","held","restored1","restored2"),points,samples,
                                           (case["visible"],case["held"],*case["restored"]),strict=True):
            request = indexed(root,paths,point["request"])
            wal = indexed(root,paths,point["wal"])
            require(point["sample"] == path and wal["owner"] == owner and wal.get("pending") is None
                    and request["hostPID"] == sample["hostPID"] and request["hostBirth"] == sample["hostBirth"]
                    and uuid(request["nonce"]) == nonce and uuid(request["generation"]) == uuid(owner["generation"])
                    and uuid(request["group"]) == uuid(case["group"]) and uuid(request["selected"]) == uuid(case["selectedMember"])
                    and request["step"] == stage, "different live worker, group or member inside one case")
        ledger = indexed(root,paths,case["ledger"])
        require(case["ledger"] == points[1]["wal"], "captured ledger differs from actual held observation")
        group, selected = uuid(case["group"]), uuid(case["selectedMember"])
        kind = group_layout(before,held,ledger,group)
        require(all(indexed(root,paths,p["request"])["case"] == kind for p in points),"physical layout differs from measured case")
        if kind != "singleton":
            require(visible_pair_layout(before,group) == kind, "visible and held group layouts differ")
            enrolled = [members[member_identity(r["original"]["window"])] for r in ledger["owned"] if uuid(r["group"]) == group]
            require(len({rect(m["frame"])[2:] for m in enrolled}) == 2, "no real unequal-size pair")
        kinds.add(kind)
        press, request = [indexed(root,paths,case[k]) for k in ("press","pressRequest")]
        expected = "held-window:"+selected
        require(press["status"] == "ISSUED" and press["issued"] is True and press["axError"] == 0
                and press["selectedIdentifier"].lower() == expected and uuid(press["nonce"]) == nonce
                and [x.lower() for x in request["identifiers"]] == [expected] and uuid(request["nonce"]) == nonce
                and (request["host"]["pid"],request["host"]["birth"]) == (worker["hostPID"],worker["hostBirth"])
                and held["end"] < press["actionStartedUptime"] <= press["actionReturnedUptime"] < restored[0]["start"],
                "missing actual exact member AX input between original held and restored reads")
        group_return(before,held,restored,ledger,group,selected)
        _, returned = check_readback(indexed(root,paths,case["homeRead"]),nonce,worker,"home")
        require(set(returned) == set(members) and all(row[1] == before["home"] and row[2] is True and
                all(abs(a-b) <= 1 for a,b in zip(row[0],rect(members[key]["frame"]))) for key,row in returned.items()),
                "original worker and three home windows did not return")
    require(kinds == {"singleton","pair","overlap"}, "missing actual singleton, unequal-size pair or stacked pair")


def actual_visible_and_held(sample, visible_wal, later_wal, group, generation):
    """A visible pair's actual group button and members versus every live held card."""
    require(sample["stageManagerEnabled"] is False and sample["home"] > 0, "different system presentation")
    first = cards(sample,"stage-group-select:")
    held = cards(sample,"native-held-group:")
    historical = cards(sample,"observed-window-group:")
    require(set(first) == {group} and held and group not in held and not set(held).intersection(historical)
            and group not in historical, "visible, held or historical cards overlap")
    for wal in (visible_wal,later_wal):
        require(uuid(wal["owner"]["generation"]) == generation and wal.get("pending") is None and not wal.get("releases"),
                "different or pending original owner")
    original = {member_identity(r):r for r in sample["members"]}
    require(len(original) == len(sample["members"]) == 3,"incomplete retained fixture census")
    visible = {key for key,r in original.items() if r["visible"] is True and r["atHome"] is True and
               r["space"] == sample["home"] and not r["minimized"]}
    parked = {member_identity(r["original"]["window"]):r for r in visible_wal["owned"]}
    following = [r for r in later_wal["owned"] if uuid(r["group"]) == group]
    require(len(visible) == len(following) == 2 and len(parked) == len(visible_wal["owned"]) == 1 and
            visible == {member_identity(r["original"]["window"]) for r in following} and
            set(parked) == original.keys()-visible and set(held) == {uuid(r["group"]) for r in parked.values()},
            "physical pair and parked member differ from directory")
    visible_members = {uuid(r["member"]) for r in following}
    parked_members = {uuid(r["member"]) for r in parked.values()}
    require(len(visible_members) == 2 and not visible_members.intersection(parked_members) and
            set(cards(sample,"held-window:")) == parked_members and
            all(original[key]["visible"] is False and original[key]["atHome"] is False and not original[key]["minimized"]
                and member_identity(r["hidden"]["window"]) == key and original[key]["space"] == r["hidden"]["hiddenSpaceID"]
                for key,r in parked.items()), "held tile lacks an original physically hidden window")


def verify_disjoint(packet, root, paths, package, verify_installed_worker):
    from r4_lifecycle_gate import verify_worker_archive
    case = packet["case"]
    worker, nonce = case["worker"], uuid(case["nonce"])
    sample = bound_sample(indexed(root,paths,case["visible"]),worker,nonce)
    generation = uuid(case["generation"])
    keys = {member_identity(row) for row in sample["members"]}
    lifecycle = verify_worker_archive(worker,paths,root,package,verify_installed_worker,nonce=nonce,phase="product",windows=keys)
    require(uuid(lifecycle["owner"]["generation"]) == generation,"wrong returned worker for visible and held observations")
    points = case["checkpoints"]
    require(len(points) == 4 and points[0]["sample"] == case["visible"] and points[1]["sample"] == case["held"] and
            points[1]["wal"] == case["ledger"], "disconnected native samples or owner records")
    visible_wal = indexed(root,paths,points[0]["wal"])
    held_wal = indexed(root,paths,case["ledger"])
    held = bound_sample(indexed(root,paths,case["held"]),worker,nonce)
    group = uuid(case["group"])
    require(group_layout(sample,held,held_wal,group) in ("pair","overlap"),"actual composed group required")
    visible_pair_layout(sample,group)
    actual_visible_and_held(sample,visible_wal,held_wal,group,generation)


def verify_sidebar_groups(name, data, root, paths, package, verify_installed_worker):
    from r4_lifecycle_gate import verify_worker_archive
    facts = data["observations"]

    def observation(fact):
        return indexed(root, paths, facts[fact]["raw"])

    def session(packet):
        worker = packet["worker"]
        raw = verify_worker_archive(worker, paths, root, package, verify_installed_worker, nonce=packet["nonce"], phase="product")
        return {**worker, "generation": raw["owner"]["generation"]}, uuid(packet["nonce"])

    def signed_raw(relative, worker, nonce):
        raw = indexed(root, paths, relative)
        require(raw.get("hostPID") == worker["hostPID"] and raw.get("hostBirth") == worker["hostBirth"] and
                uuid(raw["nonce"]) == nonce, "observation produced by another Host or session")
        return raw

    if name == "r4_exact_focus_and_native_groups":
        raw_path = facts["singleton"]["raw"]
        require(all(facts[f]["raw"] == raw_path for f in ("paired", "exactMemberFocus")), "split product selection session")
        run = observation("singleton")
        worker, nonce = session(run)
        group_selection(signed_raw(run["product"], worker, nonce))
        geometry = observation("geometryAndOrder")
        verify_geometry_cases(geometry, root, paths, package, verify_installed_worker)
        mutual = observation("nativeMutualExclusion")
        from r4_sidebar_native_evidence import verify_native_ownership
        verify_native_ownership(mutual,root,paths,package,verify_installed_worker)
    elif name == "r4_sidebar_pressure_and_native_gestures":
        from r4_sidebar_controls_evidence import verify_controls

        def controls(kind, packet):
            return verify_controls(kind, packet, root, paths, package, verify_installed_worker)

        shared = ("fourEdges", "zeroThreeEightZero", "fileOnlyTrayAndOverflow")
        require(len({facts[k]["raw"] for k in shared}) == 1, "disconnected pressure cases")
        packet = observation("fourEdges")
        edges = packet["edges"]
        require(set(edges) == {"top", "bottom", "left", "right"}, "four actual edges required")
        for edge, run in edges.items():
            worker, nonce = session(run)
            tray = controls("release-files", run)
            from r4_sidebar_controls_evidence import file_control_ids
            file_ids = file_control_ids(tray)
            pressure_projections(run, edge, lambda path: indexed(root, paths, path), worker, nonce)
            external_pressure(run, edge, lambda path: bound_sample(indexed(root, paths, path), worker, nonce, "sidebarControlRead"),
                              file_ids)
        controls("release-preset", packet["preset"])
        # Reuse the full signed product selection original already required by
        # exact-focus qualification, including its real merge/split and readbacks.
        run = observation("twoAndThreeGroups")
        worker, nonce = session(run)
        group_selection(signed_raw(run["product"], worker, nonce))
        verify_disjoint(observation("visibleHeldDisjoint"), root, paths, package, verify_installed_worker)
    else:
        raise ValueError("Unexpected R4 sidebar scenario")
