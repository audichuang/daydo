#!/bin/bash
# Tests require-release-head.sh against throwaway repos; no network, no build.
set -euo pipefail
guard="$(cd "$(dirname "$0")/.." && pwd)/require-release-head.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp:?}"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
git init -q --bare "$tmp/origin.git"
git init -q -b main "$tmp/work"
cd "$tmp/work"
git remote add origin "$tmp/origin.git"
echo 1 > f; git add f; git commit -qm one; git push -q origin main
fails=0
check() { # <name> <expected rc> <EXPECT_SHA>
  local rc=0
  EXPECT_SHA="$3" bash "$guard" >/dev/null 2>&1 || rc=$?
  if [ "$rc" = "$2" ]; then echo "ok   $1"; else echo "FAIL $1 (rc $rc)"; fails=1; fi
}
check "merged and tested" 0 "$(git rev-parse HEAD)"
check "EXPECT_SHA missing" 1 ""
git checkout -q -b feature; echo 2 > f; git commit -qam two; tested="$(git rev-parse HEAD)"; git checkout -q main
check "merge did not happen" 1 "$tested"
git merge -q --ff-only feature
check "merged but not pushed" 1 "$tested"
git push -q origin main
check "merged and pushed" 0 "$tested"
echo 3 > f
check "dirty tree" 1 "$tested"
exit "$fails"
