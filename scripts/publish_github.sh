#!/usr/bin/env bash
# Uploads one local branch (PUBLISH_BRANCH) to github.com/yanbo-niu/SimpleLedger,
# as `main` unless PUBLISH_TARGET names another branch there.
#
# The upload is made from a temporary copy in which the private e-mail in
# every commit is replaced by the GitHub no-reply address. This repository is
# not changed. The replacement gives the same result each time, so later runs
# only add the new commits (commit ids on GitHub differ from the local ones).
#
# Needs: gh, logged in (gh auth login). Run: scripts/publish_github.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BRANCH="${PUBLISH_BRANCH:-multi-currency-3.0}"
TARGET="${PUBLISH_TARGET:-main}"
REPO="${PUBLISH_REPO:-yanbo-niu/SimpleLedger}"
PUBLIC_EMAIL="366862403+yanbo-niu@users.noreply.github.com"
PUBLIC_NAME="Niu Yanbo"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

git clone --quiet --single-branch --branch "$BRANCH" "$ROOT" "$WORK/repo"
cd "$WORK/repo"
FILTER_BRANCH_SQUELCH_WARNING=1 git filter-branch --force --env-filter "
  export GIT_AUTHOR_EMAIL='$PUBLIC_EMAIL' GIT_AUTHOR_NAME='$PUBLIC_NAME'
  export GIT_COMMITTER_EMAIL='$PUBLIC_EMAIL' GIT_COMMITTER_NAME='$PUBLIC_NAME'
" -- "$BRANCH" > /dev/null

if git log --format='%ae%n%ce' | grep -v -x "$PUBLIC_EMAIL" | grep -q .; then
  echo "✘ Some commits still carry another e-mail; nothing uploaded."; exit 1
fi

git remote add github "https://github.com/$REPO.git"
git push github "$BRANCH:refs/heads/$TARGET"
echo "Uploaded: https://github.com/$REPO"
