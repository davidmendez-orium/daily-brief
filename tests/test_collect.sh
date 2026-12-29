#!/usr/bin/env bash
# collect.sh must survive >1 MB of data and count one repo per git store.
set -eu
SRC="$(cd "$(dirname "$0")/../plugins/daily-brief/skills/daily-brief/templates" && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/collect.XXXXXX")"; T="$(cd "$T" && pwd -P)"
mkdir -p "$T/root" "$T/base" "$T/sessions"
g() { git -C "$T/root/app" -c user.email=a@x.test -c user.name=a "$@"; }
git init -q "$T/root/app"
long="$(printf 'x%.0s' $(seq 1 6000))"
for i in $(seq 1 200); do g commit -q --allow-empty -m "c$i $long"; done
for i in 1 2 3; do g worktree add -q "$T/root/wt$i" -b "b$i" >/dev/null 2>&1; done
cat > "$T/base/config.env" <<CFG
BRIEF_DISPLAY_NAME="T"
BRIEF_GIT_AUTHORS="a@x.test"
BRIEF_REPO_ROOT="$T/root"
BRIEF_SESSION_DIR="$T/sessions"
CFG
out="$(BRIEF_BASE="$T/base" bash "$SRC/collect.sh")"
fail() { echo "FAIL: $1"; exit 1; }
[ "$(wc -c < "$out")" -gt 1048576 ] || fail "output not over 1 MB"
[ "$(jq '.git | length' "$out")" = 1 ] || fail "git repos: $(jq -c '.git|keys' "$out")"
[ "$(jq '[.git[][]] | length' "$out")" = 200 ] || fail "commits counted more than once"
[ "$(jq -r '.git | keys[0]' "$out")" = app ] || fail "main checkout not the one kept"
[ "$(jq '.worktrees | length' "$out")" = 1 ] || fail "worktrees listed per checkout"
echo PASS
