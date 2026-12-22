"""Development triage and release evidence. No app code, downloads or writes."""
from collections import Counter
from pathlib import Path
import re
import subprocess

# The first five groups cover the 15 product questions. The remaining scenarios
# must survive even after the original issue is archived.
GROUPS = {
    "删除后损失什么，是否干预无关工作": "purpose necessity boundaries",
    "设置能否保留，停用或损坏能否隔离": "intent isolation retirement",
    "多余入口、等待、重试及资源消耗": "duplication friction resources",
    "操作、取消、焦点和视觉连续性": "completeness interaction visuals",
    "资料保护、完整生命周期和历史回归": "data lifecycle regression",
    "第三方仍运行，无旧位置回写、弹窗或等待": "quit update_now update_on_quit",
    "取消后继续编辑，保存失败仍保护资料": "cancel_retry unsaved_data",
    "重启升级不复活设置，损坏的停用模块不影响宿主": "disabled_restart inactive_store",
}
ISSUE = re.compile(r"(?<![A-Z0-9-])NP-[A-Z0-9]+(?:-[A-Z0-9]+)*")
# A download or music log alone cannot attest to a working quit or update.
SCENARIO_CHECKS = {
    "quit": "host_avoidance_disable_and_nonblocking_exit",
    "update_now": "application_automatic_update",
    "update_on_quit": "application_automatic_update",
    "cancel_retry": "application_automatic_update",
    "unsaved_data": "restart_and_data_preservation",
    "disabled_restart": "restart_and_data_preservation",
    "inactive_store": "module_disable_delete_reinstall",
}
RULES = {
    "退出与安装被无关任务否决": r"terminateCancel|terminateLater|[Rr]estoreWindows|[Rr]efuseQuit|reply\(toApplicationShouldTerminate",
    "默认值覆盖选择或旧模块复活": r"restoreCollection|inspectStores|register\(defaults:|[Ss]etEnabled\(|[Uu]serDefaults.*\.set\(",
    "轮询或同步等待": r"scheduledTimer|repeating:|waitUntilExit\(|\.sleep\(|\.sync\s*\{",
    "删除、迁移及失败恢复": r"removeItem\(|removeObject\(|deleteAll|DROP TABLE|replaceItemAt\(",
    "重复入口或额外确认": r"NSMenuItem\(|NSAlert\(|\.confirmationDialog\(",
}


def inventory(markdown):
    """Read declarations only. Cross-references, Beta and archived IDs are not findings."""
    before, marker, tail = markdown.partition("## 1. 当前未关闭的 Stable 问题")
    if not marker or "## 2. Beta" not in tail:
        raise ValueError("ISSUE_CENTER.md: cannot identify active Stable scope")
    findings = {}
    for line in (before + "\n" + tail.split("## 2. Beta", 1)[0]).splitlines():
        line = line.strip().replace("*", "").replace("`", "")
        if line.startswith("|"):
            first, second, *_ = [s.strip() for s in (line + "||").split("|")[1:]]
            labels, priority = (first, second) if not re.match(r"^P[0-3]\b", first) else (second, first)
        elif line.startswith("#"):
            labels = priority = line.lstrip("# ")
        else:
            continue
        levels = re.findall(r"\bP[0-3]\b", priority)
        if not levels:
            continue
        ids = ISSUE.findall(labels)
        if not ids:
            raise ValueError("Missing Stable issue ID: " + line[:60])
        for key in ids:
            if key in findings:
                raise ValueError("Duplicate Stable issue: " + key + " (merge evidence under the existing ID)")
            findings[key] = min(levels)
    return findings


def priorities(root, revision=None):
    ledger = root / "ISSUE_CENTER.md"
    current = inventory(ledger.read_text(encoding="utf-8"))
    if revision:
        if not re.fullmatch("[0-9a-f]{40}", revision):
            raise ValueError("Invalid review revision")
        frozen = subprocess.check_output(["git", "show", revision + ":ISSUE_CENTER.md"], cwd=root, text=True)
        for key, severity in inventory(frozen).items():
            current[key] = min(current.get(key, severity), severity)
    return {k: v for k, v in current.items() if v in ("P0", "P1")}


def template(issues):
    rows = [(label, keys.split()) for label, keys in GROUPS.items()]
    rows += [(level, [key]) for key, level in issues.items()]
    return {"reviewer": "", "rows": [
        dict(scope=label, covers=keys, status="NOT_RUN", observation="", evidence=[])
        for label, keys in rows]}


def validate(review, issues, evidence):
    """Each row references files already checked by the release verifier."""
    if not isinstance(review, dict) or not isinstance(review.get("reviewer"), str) or not review["reviewer"].strip():
        raise ValueError("Missing independent product review")
    verified = set().union(*evidence.values())
    required = set(" ".join(GROUPS.values()).split()) | set(issues)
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
                not isinstance(row.get("observation"), str) or not row["observation"].strip()):
            raise ValueError("Missing product observation or verified evidence: " + keys[0])
        for key in keys:
            check = SCENARIO_CHECKS.get(key)
            if check and not set(paths).intersection(evidence.get(check, ())):
                raise ValueError(f"Missing {check} evidence for {key}")
        if row.get("status") == "DEFERRED" and all(issues.get(k) == "P1" for k in keys):
            if not all(isinstance(row.get(k), str) and row[k].strip() for k in ("decidedBy", "rationale")):
                raise ValueError("P1 needs an explicit scoped decision: " + keys[0])
            limits.append({k: row[k] for k in ("covers", "status", "observation", "decidedBy", "rationale")})
        elif row.get("status") != "PASS":
            raise ValueError("Unresolved product review: " + keys[0])
    if covered != Counter(required):
        raise ValueError("Missing, duplicate or unknown product review: " +
                         ", ".join(sorted(k for k in required | set(covered) if covered[k] != int(k in required))))
    return limits


def scan(full=False, base=None):
    issues = priorities(Path.cwd())
    def git(*args):
        return subprocess.check_output(["git", *args], text=True, errors="replace")
    if base:
        base = git("rev-parse", "--verify", "--end-of-options", base + "^{commit}").strip()
    else:
        parent = subprocess.run(["git", "rev-parse", "-q", "--verify", "HEAD^"], stdout=subprocess.PIPE)
        base = "HEAD^" if parent.returncode == 0 else "HEAD"
        if base == "HEAD":
            print("REVIEW 无父提交，差异仅覆盖未提交内容")
    paths = ("Sources", "Engine", "Products", "Resources", "Package.swift", "Dependencies", "services")
    changed = git("diff", "--no-color", "--no-ext-diff", "--no-textconv", "-U0", base, "--", *paths)
    new = git("ls-files", "--others", "--exclude-standard", "--", *paths).splitlines()
    added = []
    file, number = "", 0
    for line in changed.splitlines():
        if line.startswith("+++ b/"):
            file = line[6:]
        elif line.startswith("@@ "):
            number = int(line.split()[2][1:].split(",")[0])
        elif line.startswith("+"):
            added.append((file, number, line[1:]))
            number += 1
    for name in new:
        path = Path(name)
        if path.suffix in (".swift", ".js", ".py") and not path.is_symlink() and path.is_file():
            added.extend((name, i, line) for i, line in enumerate(path.read_text(errors="replace").splitlines(), 1))
    print("REVIEW · 自动筛查，产品判断及实机结果另验 ·", base, "→ 工作区")
    for level in ("P0", "P1"):
        ids = [k for k, v in issues.items() if v == level]
        print(level, len(ids), *(ids if full or level == "P0" else []))
    for label, pattern in RULES.items():
        hits = [f"{f}:{n}" for f, n, s in added if re.search(pattern, s)]
        if hits:
            print("REVIEW", label, len(hits), *hits[:3])
    tests = ("Tests", "scripts/acceptance", ":(glob)Products/**/Tests/**")
    if ((changed or new) and not git("diff", "--name-only", base, "--", *tests)
            and not git("ls-files", "--others", "--exclude-standard", "--", *tests)):
        print("REVIEW 未见配套测试变化，核对既有覆盖或补回归")
    if full:
        for label, keys in GROUPS.items():
            print("REVIEW", label, keys)
    return 0
