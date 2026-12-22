#!/usr/bin/env bash
set -euo pipefail
series="${GITHUB_REF_NAME#dev/stable-}"
[[ "$series" =~ ^[0-9]+$ ]] || exit 0
# Read only Git objects. No peer gets checked out or run.
prefix="refs/heads/dev/$series-"
peers=$(git ls-remote --heads origin "$prefix*")
[[ -n "$peers" ]] || exit 0

# A fixed depth can sever the common ancestor even for a merged peer.
# Follow the reviewed commit, not a branch tip that can move during the job.
options=(--no-tags --filter=blob:none)
if [[ $(git rev-parse --is-shallow-repository) == true ]]; then
  options+=(--unshallow)
fi
git fetch "${options[@]}" origin \
  "$prefix*:refs/remotes/origin/dev/$series-*" "$(git rev-parse HEAD)"
