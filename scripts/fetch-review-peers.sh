#!/usr/bin/env bash
set -euo pipefail
# --review runs the trusted checkout's scanner. Never check out or execute a peer.
python3 -I -B - "$(dirname "$0")" "$@" <<'PY'
import os
from pathlib import Path
import re
import subprocess
import sys

scripts = Path(sys.argv[1]).resolve()
sys.path.insert(0, str(scripts))
from product_review import branch_series, git, peer_targets, same_series

review = sys.argv[2:] == ["--review"]
event = os.getenv("GITHUB_EVENT_NAME") if review else None
branch = os.getenv("GITHUB_REF_NAME") or git("branch", "--show-current").strip()
if event == "pull_request":
    branch = os.getenv("GITHUB_BASE_REF") or branch
elif event == "merge_group":
    branch = (os.getenv("MERGE_BASE_REF") or branch).removeprefix("refs/heads/")
# A topic push reviews its own delta. Reconcile peers at integration time only.
topic_push = event == "push" and not branch.startswith(("dev/stable-", "integrate/"))
series = None if topic_push else branch_series(branch)
if branch == "main" and event == "pull_request":
    series = branch_series(os.getenv("GITHUB_HEAD_REF", ""))
base = os.getenv("REVIEW_BASE", "") if review else ""
if base == "0" * 40:
    base = ""  # First push.
if base and not re.fullmatch("[0-9a-f]{40}", base):
    sys.exit("REVIEW_BASE must be a full commit SHA")

refs = []
if series:
    targets = peer_targets()
    for row in git("ls-remote", "--heads", "origin").splitlines():
        sha, ref = row.split()
        name = ref.removeprefix("refs/heads/")
        if same_series(name, sha, series, targets):
            refs.append(sha + ":refs/remotes/origin/" + name)
if event == "pull_request" and base and subprocess.run(
        ["git", "merge-base", "--is-ancestor", base, "HEAD"], stderr=subprocess.DEVNULL).returncode:
    # A synthetic merge already has the base. Packaging compares the actual PR head.
    refs.append(base)
if review and not base:
    refs.append("refs/heads/main:refs/remotes/origin/main")
if refs:
    # A fixed depth can sever the common ancestor. Follow HEAD, never a moving branch tip.
    options = ["--unshallow"] if git("rev-parse", "--is-shallow-repository").strip() == "true" else []
    git("fetch", "--no-tags", "--filter=blob:none", *options, "origin", git("rev-parse", "HEAD").strip(), *refs)
if not review:
    sys.exit(0)

if not base:
    base = git("merge-base", "HEAD", "refs/remotes/origin/main").strip()
    if base == git("rev-parse", "HEAD").strip():
        # A native run on main or an already merged candidate needs a real comparison.
        git("fetch", "--no-tags", "--filter=blob:none", "origin", "refs/tags/nearpane-v*:refs/tags/nearpane-v*")
        tag = git("describe", "--abbrev=0", "--tags", "--match", "nearpane-v*", "HEAD^").strip()
        base = git("rev-parse", tag + "^{commit}").strip()
elif event == "pull_request":
    base = git("merge-base", "HEAD", base).strip()
elif subprocess.run(["git", "cat-file", "-e", base + "^{commit}"], stderr=subprocess.DEVNULL).returncode:
    git("fetch", "--no-tags", "--depth=1", "origin", base)

args = [] if topic_push else ["--all"]
if series:
    args.extend(["--series", series])
subprocess.run([sys.executable, "-B", str(scripts / "dev"), "review", "--base", base, *args], check=True)
if os.getenv("GITHUB_OUTPUT") and git("diff", "--name-only", base, "HEAD", "--",
        "scripts/dev", "scripts/test-dev.py", "scripts/experience.py", "scripts/product_review.py", "scripts/test-product-review.py",
        "scripts/public-release.py", "scripts/test-public-release.py", "scripts/fetch-review-peers.sh",
        "scripts/test-review-peers.py", ".github/workflows/product-review.yml",
        ".github/workflows/public-release-000.yml", ".github/workflows/stable-006-development.yml"):
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print("review_tools=true", file=output)
PY
