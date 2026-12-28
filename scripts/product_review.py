"""Development triage and release evidence. No app code, downloads or writes."""
from collections import Counter, defaultdict
import json
import math
import os
from pathlib import Path
import re
import subprocess

# Only product judgments need a written review. Reuse the measured cases below.
GROUPS = {
    "删除后损失什么，是否干预无关工作": "purpose necessity boundaries",
    "设置能否保留，停用或损坏能否隔离": "intent isolation retirement",
    "多余入口、等待、重试及资源消耗": "duplication friction resources",
    "操作、取消、焦点和视觉连续性": "completeness interaction visuals",
    "资料与生命周期，修复根因、原场景和变式回归": "data lifecycle regression",
}
SCENARIOS = {
    "dot 真实登录和稳定交互，重启升级后原账号可继续使用": "dot_login dot_session",
    "升级、中断重试后资料完整，非默认设置和关闭项保留": "upgrade_preservation",
    "首用可完成、可跳过、可补开，老用户不重复引导": "onboarding",
    "新版实操核对权限归属，有效授权不重问，撤销后可恢复": "permission_continuity",
    "第三方仍运行，无旧位置回写、弹窗或等待": "quit update_now update_on_quit",
    "检查、下载、安装和重启，取消可重试，保存失败仍保护资料": "cancel_retry unsaved_data",
    "重启升级不复活设置，损坏的停用模块不影响宿主": "disabled_restart inactive_store",
    "活动模块单点故障、旧功能残留、主配置丢失": "fault_isolation retired_path missing_settings",
    "同条件对照已发行版的响应、资源与操作变化": "version_delta",
    "核对最终成品保留已验收设计，简化不损失层次、对齐和反馈": "design_integration",
    "模块卡片层次、启停与移除、相邻换序和恢复后的排布": "NP-022-MODULES",
    "语音只按日分隔，查找箭头归搜索，收藏和设置独立": "NP-022-VOICE-DAYS",
    "跨日回到末尾按写作会话续写，不改旧日期、不留空段": "NP-022-WRITE-TODAY",
    "连续滚动无掉帧卡顿，清空搜索回到原段原行": "NP-022-ARCHIVE-SCROLL",
    "缩略图反复悬停不遮挡、不伸缩，真实空间跨档后可恢复": "NP-022-RAIL",
    "单排整键向下取档，少键居中且档位不变，菜单切板与两键高取景可用": "NP-022-RAIL-PROOF",
    "普通和全屏可拖，边缘可调，无多余短条和误点": "NP-022-BOARD-DRAG",
    "真实跨屏和桌面往返，转场不突缩、闪烁、卡顿或切片": "NP-022-SCREEN",
}
ISSUE = re.compile(r"(?<![A-Z0-9-])NP-[A-Z0-9]+(?:-[A-Z0-9]+)*")
# A download or music log alone cannot attest to a working quit or update.
SCENARIO_CHECKS = {
    "dot_login": "combined_modules",
    "dot_session": "restart_and_data_preservation",
    "upgrade_preservation": "restart_and_data_preservation",
    "onboarding": "first_launch_no_unrelated_permissions",
    "permission_continuity": "permission_deny_reauthorize_recover",
    "quit": "host_avoidance_disable_and_nonblocking_exit",
    "update_now": "application_automatic_update",
    "update_on_quit": "application_automatic_update",
    "cancel_retry": "application_automatic_update",
    "unsaved_data": "restart_and_data_preservation",
    "disabled_restart": "restart_and_data_preservation",
    "inactive_store": "module_disable_delete_reinstall",
    "fault_isolation": "combined_modules",
    "missing_settings": "first_launch_no_unrelated_permissions",
    "retired_path": "first_launch_no_unrelated_permissions",
    "version_delta": "no_unreleased_services_and_resource_health",
    "design_integration": "four_edges_light_dark",
}
RULES = {
    "停用模块仍参与启动或资料校验": r"inspectStores|\.startEnabled\(|\.activeGeneration\(|\.load\b.*(?:preferences|configuration)",
    "维护状态可能干扰退出或安装": r"isTransferring|configurationSaveFailed|prepareTermination",
    "旧字段及设置迁移": r"archiveAfterSeconds|[Rr]etired|[Ll]egacy",
    "退出与安装被无关任务否决": r"terminateCancel|terminateLater|[Rr]estoreWindows|[Rr]efuseQuit|reply\(toApplicationShouldTerminate",
    "默认值覆盖选择或旧模块复活": r"restoreCollection|register\(defaults:|[Ss]etEnabled\(|[Uu]serDefaults.*\.set\(",
    "轮询或同步等待": r"scheduledTimer|repeating:|waitUntilExit\(|\.sleep\(|\.sync\s*\{",
    "删除、迁移及失败恢复": r"removeItem\(|removeObject\(|deleteAll|DROP TABLE|replaceItemAt\(",
    "重复入口或额外确认": r"NSMenuItem\(|NSAlert\(|\.confirmationDialog\(",
}


def inventory(markdown, *, work=None):
    """Read declarations only. Cross-references, Beta and archived IDs are not findings."""
    # Old snapshots also declared issues before section 1. Read them when
    # comparing frozen releases, but keep the new ledger in one active section.
    scope = re.split(r"(?m)^## 2\. Beta\b", markdown, maxsplit=1)
    stable = re.split(r"(?m)^## 1\. 当前未关闭的 Stable 问题[ \t\r]*$", scope[0])
    if len(scope) != 2 or len(stable) != 2:
        raise ValueError("ISSUE_CENTER.md: cannot identify active Stable scope")
    before, active = stable
    table = re.search(r"(?m)^\|\s*编号\s*\|\s*等级\s*\|\s*状态\s*\|", active)
    prior_lines = len(before.splitlines())
    findings = {}
    # Only the declaration column is authoritative. Chinese text may follow P0 directly.
    rank = re.compile(r"^(P[0-3](?:/P[0-3])*)(?![A-Za-z0-9])")
    for number, line in enumerate((before + active).splitlines(), 1):
        line = line.strip().replace("*", "").replace("`", "")
        cells = []
        if line.startswith("|") or (table and line.startswith("NP-") and "|" in line):
            cells = [s.strip() for s in line.strip("|").split("|")]
            first, second, *_ = cells + ["", ""]
            labels, priority = (second, first) if rank.match(first) else (first, second)
            if not labels.startswith("NP-") and not rank.match(priority):
                if table and len(cells) == 5 and first != "编号" and not re.fullmatch(r":?-+:?", first):
                    raise ValueError("Missing Stable issue ID or severity: " + line[:60])
                continue
        elif line.startswith("#") and rank.match(line.lstrip("# ")):
            priority = line.lstrip("# ")
            labels = re.split(r"\s+·\s+", priority, maxsplit=2)[1:2]
            labels = labels[0] if labels else ""
        else:
            continue
        if table and (number <= prior_lines or len(cells) != 5 or not all(cells)
                      or cells[0] != labels or not ISSUE.fullmatch(labels)
                      or priority not in {"P0", "P1", "P2", "P3"}
                      or cells[2] not in {"待修", "已修待验", "待核", "回归", "暂缓"}):
            raise ValueError("Use one complete Stable table row per issue: " + line[:60])
        match = rank.match(priority)
        level = min(match[1].split("/")) if match else "UNRATED"
        ids = re.split(r"[、,，]\s*", labels)
        if not all(ISSUE.fullmatch(key) for key in ids):
            raise ValueError("Malformed Stable issue: " + line[:60])
        for key in ids:
            if key in findings:
                raise ValueError("Duplicate Stable issue: " + key + " (merge evidence under the existing ID)")
            findings[key] = level
            if table and work is not None:
                body = cells[3] + (" · " + cells[4] if "设计分歧" in cells[4] else "")
                work[key] = (level, cells[2], body, number)
    return findings


def priorities(root, revision=None, *, include_unrated=False, work=None):
    ledger = root / "ISSUE_CENTER.md"
    current = inventory(ledger.read_text(encoding="utf-8"), work=work)
    if not include_unrated and "UNRATED" in current.values():
        raise ValueError("Classify Stable issues before release: " + ", ".join(k for k,v in current.items() if v == "UNRATED"))
    if revision:
        if not re.fullmatch("[0-9a-f]{40}", revision):
            raise ValueError("Invalid review revision")
        frozen = subprocess.check_output(["git", "show", revision + ":ISSUE_CENTER.md"], cwd=root, text=True)
        for key, severity in inventory(frozen).items():
            if severity == "UNRATED" and key not in current:
                raise ValueError("Missing candidate classification: " + key)
            current[key] = min(current.get(key, severity), severity)
    return {k: v for k, v in current.items() if v in ("P0", "P1") or (include_unrated and v == "UNRATED")}


def template(issues):
    # This list helps collect evidence. Never trust the template to define release scope.
    checks = {**SCENARIO_CHECKS, **{key: CHECK_BY_ISSUE.get(key) for key in issues}}
    return {"counterexample": "", "requiredCases": list(checks), "expectedChecks": checks, "rows": [
        dict(scope=label, covers=keys.split(), status="NOT_RUN", observation="", evidence=[])
        for label, keys in GROUPS.items()]}


# A scenario is an observation from the candidate, not just a checked filename.
# One receipt can cover many cases, but a music check cannot close a quit issue.
EXIT = "host_avoidance_disable_and_nonblocking_exit"
UPDATE = "application_automatic_update"
NOTE = "continuous_notebook_input_and_recovery"
# Keep bindings for outstanding *frozen* candidates too. The template only
# explains this contract. The submitter cannot select a different check.
ISSUES_BY_CHECK = {
    EXIT: ("NP-020-EXIT NP-010-QUIT-UPDATE-BLOCK-001 NP-020-QUIT-UNCHANGED NP-020-FEEDBACK-LIMIT "
           "NP-020-STORAGE-EXIT NP-020-FEEDBACK-EXIT NP-AVOIDANCE-CROSS-DISPLAY-001 "
           "NP-022-SPLIT-RATIO NP-022-SPLIT-RETRY "
           "NP-022-SPLIT-RAIL-OCCLUSION NP-022-SPLIT-EMPTY-RAIL NP-022-AVOIDANCE-OFF "
           "NP-022-SPLIT-ENDSTOP NP-022-SPLIT-GESTURE-REUSE NP-022-SPLIT-SECOND-DRAG "
           "NP-022-SPLIT-FIXED-MINIMUM NP-022-SPLIT-THIRD-WINDOW NP-022-AVOIDANCE-SPAN-SHRINK"),
    UPDATE: "NP-020-UPDATE-ROLLOUT NP-020-INCIDENT NP-020-PREFLIGHT",
    NOTE: ("NP-NOTE-SEARCH-FOCUS-001 NP-021-FOCUS NP-020-TASK-FOCUS NP-020-TASK-SAVE-ROUTE "
           "NP-010-NOTE-BODY-VISIBILITY-001 NP-020-NOTE-LEGACY NP-020-NOTE-ISOLATION "
           "NP-022-JOURNAL NP-022-WRITING-DELETE NP-022-NOTE-DATE NP-022-WRITE-TODAY "
           "NP-022-JOURNAL-TAIL NP-022-NOTE-BASE NP-022-NOTE-NOTICE NP-022-WRITING-REPLACE NP-022-TASK-FIND "
           "NP-022-NOTE-UNDO-REPLAY NP-022-PARTIAL-WRITING-COPY NP-022-SETTINGS-SELECTION"),
    "first_launch_no_unrelated_permissions": (
        "NP-020-START-OPTIN NP-021-START NP-020-EARLY-RESCUE"),
    "clean_install": "NP-020-START",
    "permission_deny_reauthorize_recover": (
        "NP-021-GRANT NP-020-DOT-VOICE NP-020-CAPTURE-STOP NP-022-AUTOMATION-RETRY"),
    "restart_and_data_preservation": (
        "NP-020-CLOCK-ORPHAN NP-020-DOWNGRADE NP-020-DATA NP-020-RESTORE NP-020-BACKUP-PREFS "
        "NP-020-VOICE-BACKUP NP-020-VOICE-DRAFT NP-020-VOICE-RESIDUE NP-020-PRIVATE-RECOVERY "
        "NP-020-HISTORY NP-020-HISTORY-VERIFY NP-020-HISTORY-OPT-OUT NP-020-RETIRED-CONFIG "
        "NP-021-DOT-KEYCHAIN NP-020-LYRIC-SAVE NP-020-LYRIC-OPTIN NP-020-TRAY-DURATION NP-022-PANEL-EDIT "
        "NP-022-WRITING-BACKUP-SCOPE NP-022-BACKUP-WRITING-HEALTH NP-022-BACKUP-PENDING-SHOT"),
    "module_disable_delete_reinstall": (
        "NP-021-MODULES NP-020-ERASE NP-MODULE-REMOVE-001 NP-011-OFFLINE-MODULE-001 NP-020-DRAFT-MODULE "
        "NP-022-MODULES"),
    "combined_modules": (
        "NP-021-VOICE NP-020-SAYTILE NP-021-RAIL NP-021-DOT NP-020-DOT-LOGIN NP-020-DOT-UNSENT "
        "NP-020-ISOLATION NP-020-SERVICE-LOSS NP-020-PAUSE NP-022-DOT-ACTION "
        "NP-022-VOICE-JOIN NP-022-VOICE-CONFLICT NP-022-VOICE-UNDO NP-022-VOICE-BROWSE NP-022-ARCHIVE-SCROLL "
        "NP-022-VOICE-CUT-RANGES NP-022-VOICE-EDIT-COPY NP-022-VOICE-PLAYBACK-NOTICE "
        "NP-022-VOICE-INTERRUPTED-STOP "
        "NP-022-VOICE-BOARD-BASE NP-022-VOICE-SEARCH-EMPTY NP-022-COPY-BETWEEN-MODULES "
        "NP-022-VOICE-CLEAR-LIVE NP-022-VOICE-RETRY-TRUNCATION NP-022-VOICE-DELETE-PENDING"),
    "four_edges_light_dark": (
        "NP-021-FRAME NP-021-MATERIAL NP-021-INK NP-021-CONTENT NP-021-LIBRARY "
        "NP-014-EDGE-CLEARANCE-AND-ANCHOR-001 NP-022-PANEL-HEIGHT NP-022-RAIL NP-023-STAGE-CLEARANCE NP-022-BOARD-DRAG "
        "NP-022-SCREEN NP-022-RAIL-PROOF NP-022-VOICE-DAYS NP-022-VOICE-LINES"),
    "system_screenshot_collection": (
        "NP-SCREENSHOT-NATIVE-EXPERIENCE-001 NP-WAREHOUSE-SCREENSHOT-001 NP-020-SHOT-START "
        "NP-020-SHOT-ENTRY NP-020-SHOT-ARCHIVE-PREF NP-020-SHOT-REPAIR NP-020-SHOT-DELETE-RETRY "
        "NP-022-TRAY-RESTORE NP-022-SHOT-ACTIONS NP-023-OCR-COLD "
        "NP-022-SHOT-PRIVATE-SOURCE NP-022-TRAY-RESTORE-SOURCE NP-022-SHOT-BURST-NOTICE"),
    "real_browser_attachment": "NP-020-REATTACH NP-020-DOT-FILES",
    "multiple_attachments_and_drag": "NP-TRAY-DRAG-CRASH-001 NP-022-CAPTURE-DRAG",
    "real_artwork_and_lyrics": (
        "NP-011-LYRICS-TITLE-001 NP-011-LYRICS-VERSION-001 NP-011-LYRICS-CACHE-READ-001 "
        "NP-011-LYRICS-INDEX-LIMIT-001 NP-LYRICS-PERSISTENCE-001 NP-011-LYRICS-TIMING-001 "
        "NP-011-LYRICS-OFFLINE-MENU-001 NP-011-LYRICS-RANGE-001 "
        "NP-022-LYRICS-EMPTY-BINDING NP-022-LYRICS-REJECT-FAILURE"),
    "no_unreleased_services_and_resource_health": "NP-020-SOAK",
}
CHECK_BY_ISSUE = {key: check for check, keys in ISSUES_BY_CHECK.items() for key in keys.split()}
# Permanent regressions keep their original evidence category even after archival.
SCENARIO_CHECKS.update({key: CHECK_BY_ISSUE[key] for group in SCENARIOS.values()
                        for key in group.split() if key.startswith("NP-")})
MODES = {"update_now": "immediate", "update_on_quit": "on-quit", "cancel_retry": "recovery"}


def nonempty(value):
    return isinstance(value, str) and value.strip().lower() not in ("", "pass", "ok", "todo", "n/a")


def validate_design_comparison(item, package):
    # Reject explicit non-results, not observations such as “未改变对齐”.
    # A prior build or revision can legitimately share the marketing version.
    for field in ("baseline", "designReference", "conditions", "observed"):
        value = item[field].strip()
        if re.fullmatch(r"(?:(?:尚?未|待)(?:验[证收]?|核[实验]|实测|对照|比较)|"
                        r"not[ _-](?:run|tested|verified|compared))[。.!！]?", value, re.I):
            raise ValueError("Unverified design_integration: " + field)
    baseline = item["baseline"].strip().lower()
    version = re.escape(package["app"]["version"])
    if (re.fullmatch(r"(?:nearpane-v|v)?" + version, baseline) or
            re.fullmatch(r"[0-9a-f]{7,40}", baseline) and package["sourceRevision"].startswith(baseline)):
        raise ValueError("Candidate cannot be its own design_integration baseline")


def evidence_check(key):
    check = SCENARIO_CHECKS.get(key) or CHECK_BY_ISSUE.get(key)
    if not check:
        raise ValueError("Assign a release check in ISSUES_BY_CHECK: " + key)
    return check


def validate_motion(key, item, *, check_stalls=False):
    """Reject snapshots and contradictions. Frame pacing still needs a like-for-like review."""
    samples = item.get("timeline")
    if not nonempty(item.get("conditions")) or not isinstance(samples, list) or len(samples) < 3:
        raise ValueError("Missing motion evidence: " + key)

    def number(value):
        return type(value) is int or (type(value) is float and math.isfinite(value))

    previous = -1
    for i, sample in enumerate(samples):
        phase = "before" if i == 0 else "after" if i == len(samples) - 1 else "during"
        if (not isinstance(sample, dict) or sample.get("phase") != phase or
                not number(sample.get("ms")) or sample["ms"] < 0 or sample["ms"] <= previous):
            raise ValueError("Invalid motion timeline: " + key)
        previous = sample["ms"]
        if key == "NP-022-RAIL":
            height, available = sample.get("heightPt"), sample.get("availablePt")
            if (not number(height) or not number(available) or available < 124 or
                    height < 124 or (height - 124) % 58 != 0 or
                    not number(sample.get("overlapPt2")) or sample["overlapPt2"] != 0):
                raise ValueError("Invalid rail geometry: " + key)
            # During a hover only the true available span can change the stop.
            expected = min(samples[0]["heightPt"], 124 + 58 * ((available - 124) // 58))
            if height != expected:
                raise ValueError("Unstable thumbnail hover: " + key)
        elif not number(sample.get("frameMs")) or sample["frameMs"] <= 0:
            raise ValueError("Missing frame interval: " + key)
        elif check_stalls and phase == "during" and sample["frameMs"] >= 100:
            raise ValueError("Active frame gap >= 100 ms: " + key)
        elif key == "NP-022-SCREEN":
            if not nonempty(sample.get("display")) or sample.get("complete") is not True:
                raise ValueError("Incomplete transition: " + key)
        elif not number(sample.get("scrollPt")):
            raise ValueError("Missing scroll position: " + key)
    if key == "NP-022-RAIL":
        initial = samples[0]["heightPt"]
        if (samples[-1]["heightPt"] != initial or
                not any(s["heightPt"] < initial for s in samples) or
                not any(s["availablePt"] == samples[0]["availablePt"] for s in samples[1:-1])):
            raise ValueError("Missing stable hover, constraint or recovery: " + key)
    elif key == "NP-022-SCREEN":
        if samples[0]["display"] != samples[-1]["display"] or not any(
                s["display"] != samples[0]["display"] for s in samples[1:-1]):
            raise ValueError("Missing round trip: " + key)
    elif len({s["scrollPt"] for s in samples}) < 2:
        raise ValueError("No movement recorded: " + key)


def requires_experience(app):
    # final_gate verifies this identity against the actual app. A branch name,
    # top-level report version or current checkout is not the candidate.
    version = app.get("version")
    if not isinstance(version, str) or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Missing or invalid verified candidate version")
    return tuple(map(int, version.split("."))) >= (0, 0, 23)


def read_evidence(path, strict):
    # The default JSON decoder silently keeps the last value of a repeated key.
    def unique(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError(f"Duplicate evidence field {key} in {path.name}")
            result[key] = value
        return result

    return json.loads(path.read_bytes(), object_pairs_hook=unique if strict else None)


def observations(root, paths, package, digests, *, partial=()):
    """Only scoped JSON results can attest to named cases. Other logs are supporting material."""
    strict = requires_experience(package["app"])
    result = {}
    # A batch receipt may be shared. A single unscoped log cannot be recycled
    # under different filenames as the only evidence for unrelated checks.
    owners = defaultdict(set)
    for check, files in paths.items():
        for path in files:
            owners[digests[path]].add(check)
    attested = set()
    for path in set().union(*paths.values()):
        file = root / path
        if file.suffix.lower() != ".json":
            continue
        try:
            data = read_evidence(file, strict)
        except ValueError:
            if strict:
                raise
            continue
        if not isinstance(data, dict):
            continue
        checks = data.get("checks")
        claims = set()
        if isinstance(checks, dict):
            for name in checks.keys() & paths.keys():
                outcome = checks[name]
                # A second attached report must not contradict the signed-off result,
                # even if the failing report was linked under a different check.
                if outcome != "PASS" and not (name in partial and outcome == "PARTIAL"):
                    if strict:
                        raise ValueError(f"Conflicting check {name} in {path}")
                    continue
                if path in paths[name]:
                    claims.add(name)
        if strict:
            # Native receipts use an array of checks. Raw measurements can
            # support a named result, but cannot stand in for a passing report.
            if isinstance(checks, list) and any(isinstance(row, dict) and row.get("passed") is False for row in checks):
                raise ValueError("Failed native check: " + path)
            status = data.get("status", "PASS")
            measured = status == "MEASURED" and not claims and "productCases" not in data
            limited = status == "PARTIAL" and any(checks[name] == "PARTIAL" for name in claims)
            if status != "PASS" and not measured and not limited:
                raise ValueError("Failed acceptance evidence: " + path)
        if not claims and "productCases" not in data:
            continue
        cases = data.get("productCases", {})
        if (data.get("sourceRevision") != package["sourceRevision"] or
                data.get("executableSHA256") != package["app"]["executableSHA256"] or
                not isinstance(cases, dict)):
            raise ValueError("Wrong review candidate: " + path)
        attested.update(claims)
        for key, item in cases.items():
            if not isinstance(item, dict) or key in result:
                raise ValueError("Ambiguous product case: " + key)
            check = evidence_check(key)
            if (item.get("check") != check or path not in paths.get(check, ())
                    or not nonempty(item.get("observed"))):
                raise ValueError("Wrong evidence check: " + key)
            if key == "design_integration" and not nonempty(item.get("designReference")):
                raise ValueError("Missing design reference: " + key)
            if key in ("NP-022-ARCHIVE-SCROLL", "NP-022-RAIL", "NP-022-SCREEN"):
                validate_motion(key, item, check_stalls=strict)
            if key == "version_delta" and strict:
                import experience
                experience.check(experience.analyze(item.get("experience"), full=True, app=package["app"]))
            if key in ("version_delta", "design_integration") and (
                    not nonempty(item.get("baseline")) or item["baseline"].strip() == data["sourceRevision"]
                    or not nonempty(item.get("conditions"))):
                raise ValueError("Missing distinct version comparison: " + key)
            if key == "design_integration" and strict:
                validate_design_comparison(item, package)
            if key in MODES and (item.get("installMode") != MODES[key] or
                                 item.get("candidateRole") != "exiting"):
                raise ValueError("Wrong update mode or direction: " + key)
            if strict and item.get("status") not in ("PASS", "DEFERRED"):
                raise ValueError("Unresolved product case: " + key)
            result[key] = (path, item.get("status"))
    for check, files in paths.items():
        if strict and check not in attested:
            raise ValueError("Missing candidate-bound check: " + check)
        if check not in attested and all(len(owners[digests[path]]) > 1 for path in files):
            raise ValueError("Unscoped shared evidence: " + check)
    return result


def validate(review, issues, evidence, cases):
    if not isinstance(review, dict) or not nonempty(review.get("counterexample")):
        raise ValueError("Missing product review or counterexample")
    verified = set().union(*evidence.values())
    measured = set(SCENARIO_CHECKS) | set(issues)
    required = set(" ".join(GROUPS.values()).split()) | measured
    # Bind every measured result even when it has no separate review row.
    for key in sorted(measured):
        path, status = cases.get(key, (None, None))
        check = evidence_check(key)
        if path not in evidence.get(check, ()):
            raise ValueError(f"Missing {check} evidence for {key}")
        deferred = key not in SCENARIO_CHECKS and issues.get(key) == "P1" and status == "DEFERRED"
        if status != "PASS" and not deferred:
            raise ValueError("Unresolved product review: " + key)
    covered = Counter()
    limits = []
    for row in review.get("rows", []):
        keys = row.get("covers")
        if not isinstance(keys, list) or not keys or not all(isinstance(k, str) for k in keys):
            raise ValueError("Invalid product review coverage")
        covered.update(keys)
        paths = row.get("evidence")
        if (not isinstance(paths, list) or not paths or not all(isinstance(path, str) for path in paths) or
                not set(paths) <= verified or
                not nonempty(row.get("observation"))):
            raise ValueError("Missing product observation or verified evidence: " + keys[0])
        for key in keys:
            if key in measured:
                path, status = cases[key]
                if path not in paths or status != row.get("status"):
                    raise ValueError("Inconsistent product case: " + key)
        if row.get("status") == "DEFERRED" and all(issues.get(k) == "P1" for k in keys):
            if not all(nonempty(row.get(k)) for k in ("decidedBy", "rationale", "decisionRef")):
                raise ValueError("P1 needs an explicit scoped decision: " + keys[0])
            limits.append({k: row[k] for k in ("covers", "status", "observation", "decidedBy", "rationale", "decisionRef")})
        elif row.get("status") != "PASS":
            raise ValueError("Unresolved product review: " + keys[0])
    # Older receipts may repeat results. Respect explicit failures and duplicates.
    # A deferred P1 always needs a separate, authorized decision.
    for key in measured - covered.keys():
        if cases[key][1] == "PASS":
            covered[key] = 1
    if covered != Counter(required):
        raise ValueError("Missing, duplicate or unknown product review: " +
                         ", ".join(sorted(k for k in required | set(covered) if covered[k] != int(k in required))))
    return limits


# Preserve source line numbers while excluding comments, URLs and literal examples.
NON_CODE = re.compile(r'//[^\n]*|/\*.*?\*/|"""[\s\S]*?"""|"(?:\\.|[^"\\\n])*"', re.S)
PROTECTION = re.compile(r"\b(assert|precondition|require|validate|checkCancellation)\b|"
                        r"save|flush|persist|recover|isEnabled|permission|terminateCancel|guard.*(?:writ|delet|fail|draft|unsent|throw|busy|pending|invalid|lock)", re.I)
TEST = re.compile(r"(^|/)(Tests?|[^/]+Tests|scripts/acceptance)/|^scripts/test-")


def code_lines(text):
    return NON_CODE.sub(lambda match: "\n" * match[0].count("\n"), text).splitlines()


def git(*args):
    return subprocess.check_output(["git", "-c", "core.quotePath=false", *args], text=True, errors="replace")


BRAND = "design/assets/brand-20261205/"
DEFINITIONS = ("PRODUCT_CONSTITUTION.md", "PRODUCT_DEFINITION.md", "docs/governance/README.md",
               "AGENTS.md", "IMPLEMENTATION_CENTER.md", "Resources/Nearpane.icns")


def changes(base, target=None):
    """Use line ranges from Git, including deletions. Inspect both sides with comment context."""
    scope = ("Sources", "Engine", "Products", "Resources", "Package.swift", "Dependencies", "services",
             "Tests", "scripts", ".github/workflows", *DEFINITIONS, ":(top,glob)design/*.md",
             BRAND, ":(exclude)" + BRAND + "native-review", "ISSUE_CENTER.md")
    revisions = [base, target] if target else [base]
    diff = git("diff", "--no-color", "--no-ext-diff", "--no-textconv", "--no-renames", "-U0",
               *revisions, "--", *scope)
    # Binary changes and mode-only changes have no ---/+++ headers.
    names = git("diff", "--no-renames", "--name-only", "-z", *revisions, "--", *scope)
    touched = {name: ([], []) for name in names.split("\0") if name}
    for line in diff.splitlines():
        if line.startswith("diff --git "):
            name = None
        elif line.startswith(("--- a/", "+++ b/")) and name is None:
            name = line[6:].rstrip("\t")
            touched.setdefault(name, ([], []))
        elif name and line.startswith("@@ "):
            for side, digits in enumerate(line.split()[1:3]):
                start, _, count = digits[1:].partition(",")
                if count != "0":
                    touched[name][side].append((int(start), int(count or 1)))
    if not target:
        for name in git("ls-files", "-z", "--others", "--exclude-standard", "--", *scope).split("\0"):
            if name:
                touched[name] = ([], [(1, None)])
    return touched


def daily_review(work, full=False):
    """Schedule from the existing Stable rows without changing release eligibility."""
    if not work:
        return
    states = Counter(state for _, state, _, _ in work.values())
    print("REVIEW 当前 Stable", len(work), *(f"{s} {states[s]}" for s in ("待修", "待核", "已修待验", "回归", "暂缓")))
    urgent = Counter(state for level, state, _, _ in work.values() if level == "P0")
    print("REVIEW P0 未关闭", sum(urgent.values()), *(f"{s} {urgent[s]}" for s in states if urgent[s]))
    checks = defaultdict(list)
    for key, (level, state, body, line) in sorted(work.items(), key=lambda item: item[1][0]):
        if state == "待修" or "设计分歧" in body or state == "暂缓":
            flag = "设计分歧 · 交付时说明" if "设计分歧" in body else ("延期复核" if state == "暂缓" else "确认缺陷")
            summary = body.split("。", 1)[0] if state == "暂缓" and "设计分歧" not in body else body
            print("REVIEW", flag, level, key, state, f"ISSUE_CENTER.md:{line}", summary)
        check = CHECK_BY_ISSUE.get(key)
        if not check and level in ("P0", "P1"):
            print("REVIEW", "缺少验收绑定", level, key, f"ISSUE_CENTER.md:{line}", "ISSUES_BY_CHECK")
        elif state != "暂缓":
            checks[check].append((key, level, state))
    print("REVIEW 同场可合测，逐项判定" + ("" if full else " · 展开待核及 P0，--all 展开全部"))
    for check, rows in checks.items():
        ids = [f"{level}/{state}/{key}" for key, level, state in rows if full or level == "P0" or state == "待核"]
        if ids:
            print("REVIEW", check or "无绑定，分别安排", *ids)


def design_disagreements(revision):
    name = "ISSUE_CENTER.md"
    if revision:
        if not git("ls-tree", "--name-only", revision, "--", name):
            return set()
        text = git("show", "--no-textconv", revision + ":" + name)
    else:
        text = Path(name).read_text(encoding="utf-8")
    if "设计分歧" not in text:
        return set()
    work = {}
    inventory(text, work=work)
    return {key for key, (_, _, body, _) in work.items() if "设计分歧" in body}


def triage(base, target=None, *, touched=None):
    risks = defaultdict(list)
    if touched is None:
        touched = changes(base, target)
    tests_added = False
    for name, sides in touched.items():
        if name == "ISSUE_CENTER.md":
            before, after = design_disagreements(base), design_disagreements(target)
            for key in sorted(before - after):
                print("REVIEW 移除设计分歧，核对所有者裁决并主动说明", key)
            if target:
                for key in sorted(after - before):
                    print("REVIEW 分支设计分歧 · 交付时说明", key)
            continue
        if name in DEFINITIONS or name.startswith(BRAND) or (Path(name).parent == Path("design") and name.endswith(".md")):
            risks["产品或设计定义变化，核对所有者原意，分歧写回问题中心并主动说明"].append(name)
            continue
        test = TEST.search(name)
        if name.startswith(".github/workflows/"):
            risks["工作流变更，核对触发条件、权限和验收范围"].append(name)
            continue
        patch = name.endswith((".patch", ".diff"))
        if patch:
            risks["依赖补丁变更，核对应用后的源码"].append(name)
        elif not name.endswith((".swift", ".js", ".ts", ".py", ".m", ".rs", ".c", ".cjs")):
            if test and sides[0] and not sides[1]:
                risks["移除测试或断言"].append(name)
            continue
        for side, ranges in enumerate(sides):
            if not ranges:
                continue
            rev = target if side else base
            path = Path(name)
            if rev:
                text = git("show", "--no-textconv", rev + ":" + name)
            elif path.is_file() and not path.is_symlink():
                text = path.read_text(errors="replace")
            else:
                continue
            lines = code_lines(text)
            for start, count in ranges:
                for i, line in enumerate(lines[start-1:None if count is None else start-1+count], start):
                    if not line.strip():
                        continue
                    location = f"{name}:{i}"
                    added = side
                    if patch:
                        # Removing a minus line restores code. Context and file headers are inert.
                        if not line.startswith(("+", "-")) or line.startswith(("+++ ", "--- ")):
                            continue
                        added = side if line[0] == "+" else not side
                        line = line[1:]
                    if test:
                        if added:
                            tests_added |= bool(re.search(r"@Test|#expect|XCTAssert|assert|def test_|test\(", line))
                        elif re.search(r"@Test|#expect|XCTAssert|assert|def test_|test\(", line):
                            risks["移除测试或断言"].append(location)
                    elif not added and PROTECTION.search(line):
                        risks["补丁移除保护或保存逻辑" if patch else "删除保护或保存逻辑（旧版行号）"].append(location)
                    elif added:
                        for label, pattern in RULES.items():
                            if re.search(pattern, line):
                                risks[label].append(location)
    for label, hits in risks.items():
        print("REVIEW", label, len(hits), *hits[:3])
    if any(not n.endswith(".md") and not TEST.search(n) for n in touched) and not tests_added:
        print("REVIEW 未见新增测试或断言，核对既有覆盖或补回归")
    return risks


def branch_series(branch=None):
    """Match participating work, never the version of an installed or packaged build."""
    if branch is None:
        branch = git("branch", "--show-current").strip()
    match = re.fullmatch(r"(?:dev/stable-|(?:dev|fix|feature|design|reliability|quality|integrate|refactor)/)"
                         r"([0-9]{3,})(?:-.+)?", branch)
    return match[1] if match else None


def peer_targets():
    """CI supplies current same-repository PR heads. Offline review never contacts GitHub."""
    targets = defaultdict(set)
    for branch, sha, base in json.loads(os.environ.get("REVIEW_PULL_TARGETS") or "[]"):
        if base != "main":
            targets[branch, sha].add(branch_series(base))
    return targets


def same_series(name, sha, series, targets):
    bases = targets.get((name, sha))
    return series in bases if bases else branch_series(name) == series


def peer_issues(sha, issues, work):
    tasks = {}
    peer = inventory(git("show", "--no-textconv", sha + ":ISSUE_CENTER.md"), work=tasks)
    pending = [k for k, level in peer.items() if level in ("P0", "P1") and level < issues.get(k, "Z")]
    if pending:
        print("PEER 独有或等级更高", *pending)
    for key, (level, state, body, _) in tasks.items():
        if (state in ("待修", "待核", "暂缓") or "设计分歧" in body) and work.get(key, ())[:3] != (level, state, body):
            print("PEER 待对齐", level, key, state, body)


def review_peers(series, issues, work, touched):
    if not series:
        print("REVIEW 未指定开发系列，同版分支未检查。可用 --series 或 --target 明确范围。")
        return
    print("REVIEW 同版分支", series, "· 本地 origin 引用")
    seen = set()
    targets = peer_targets()
    if not targets:
        print("REVIEW 未提供开放 PR 目标或无记录，按分支名和本地改动交集检查")
    for row in git("for-each-ref", "--format=%(refname) %(objectname)", "refs/remotes/origin/").splitlines():
        ref, sha = row.split()
        name = ref.removeprefix("refs/remotes/origin/")
        same = same_series(name, sha, series, targets)
        if not same and not touched:
            continue
        # Do not assume a shared file implies the same release (e.g. independent Beta).
        ancestor = subprocess.run(["git", "merge-base", "HEAD", sha], text=True, stdout=subprocess.PIPE)
        if ancestor.returncode == 1 and not same:
            continue
        ancestor.check_returncode()
        fork = ancestor.stdout.strip()
        if fork == sha:
            continue
        overlap = set(touched)
        for left in (fork, "HEAD"):
            if overlap:
                overlap.intersection_update(git("diff", "--no-renames", "--name-only", "-z", left, sha).split("\0"))
        if overlap:
            print("REVIEW 同版相交" if same else "REVIEW 跨分支相交，版本待核", name, *sorted(overlap)[:6])
        if not same:
            continue
        print("PEER", name, sha[:10])
        if sha in seen:
            continue
        seen.add(sha)
        peer_issues(sha, issues, work)
        triage(fork, sha)


def scan(full=False, base=None, target=None, series=None):
    if series is not None and (not re.fullmatch("[0-9]{3,}", series) or not full or target):
        raise ValueError("--series requires --all and a numeric series such as 021, without --target")
    work = {}
    issues = priorities(Path.cwd(), include_unrated=True, work=work)
    def commit(ref):
        return git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").strip()
    if target:
        target = commit(target)
        base = git("merge-base", commit(base or "HEAD"), target).strip()
    elif base:
        base = commit(base)
    else:
        parent = subprocess.run(["git", "rev-parse", "-q", "--verify", "HEAD^"], stdout=subprocess.PIPE)
        base = "HEAD^" if parent.returncode == 0 else "HEAD"
        if base == "HEAD":
            print("REVIEW 无父提交，差异仅覆盖未提交内容")
        elif full:
            print("REVIEW 默认只看上一提交以来的变化，跨提交任务请传 --base <任务起点>")
    print("REVIEW · 风险筛查，产品判断及实机结果另验 ·", base, "→", target or "工作区")
    daily_review(work, full)
    for level in ("P0", "P1", "UNRATED"):
        ids = [k for k, v in issues.items() if v == level]
        if ids:
            print(level, len(ids), *(ids if full or level != "P1" else []))
    touched = changes(base, target)
    triage(base, target, touched=touched)
    if full and target:
        peer_issues(target, issues, work)
    elif full:
        review_peers(series or branch_series(), issues, work, touched)
    if full:
        print("REVIEW 0.0.23+ 性能与体验 · PERFORMANCE_EXPERIENCE_CENTER.md · scripts/dev experience --full <JSON>")
        for label, keys in {**GROUPS, **SCENARIOS}.items():
            print("REVIEW", label, keys)
    print("REVIEW 按 REVIEW_CENTER.md 复核，确认缺陷后修复并复测，未验证项保留。")
    return 0
