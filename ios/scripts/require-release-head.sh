#!/bin/bash
# Refuse to package anything but the tested commit, already merged and pushed to main.
# EXPECT_SHA is the full sha that was tested; take it from the work branch, never from HEAD here:
# on 2026-12-25 the merge was blocked, HEAD still equalled origin/main, and the old build was released.
set -euo pipefail
: "${EXPECT_SHA:?set EXPECT_SHA to the full sha of the tested commit (git rev-parse <work branch>)}"
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  echo "工作區有未提交的改動，先 commit 或還原" >&2; exit 1
fi
git fetch -q origin
head="$(git rev-parse HEAD)"
main="$(git rev-parse origin/main)"
if [ "$head" != "$main" ]; then
  echo "HEAD（${head}）不是 origin/main（${main}），請切到最新的 main 再發版" >&2; exit 1
fi
if [ "$head" != "$EXPECT_SHA" ]; then
  echo "HEAD（${head}）不是測過的 commit（${EXPECT_SHA}）：合併可能沒成功，先查再發版" >&2; exit 1
fi
