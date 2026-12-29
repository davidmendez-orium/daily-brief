#!/usr/bin/env bash
# post-run.sh with a stub agent CLI: when it runs, what it grants, how it fails.
set -eu
SRC="$(cd "$(dirname "$0")/../plugins/daily-brief/skills/daily-brief/templates" && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/run.XXXXXX")"
fail() { echo "FAIL: $1"; cat "$T"/base/logs/post-*.log 2>/dev/null; exit 1; }

mkdir -p "$T/base" "$T/bin" "$T/root"
cp "$SRC"/collect.sh "$SRC"/post-* "$T/base/"
cat > "$T/base/config.env" <<CFG
BRIEF_DISPLAY_NAME="T"
BRIEF_GIT_AUTHORS="a@x.test"
BRIEF_REPO_ROOT="$T/root"
BRIEF_SESSION_DIR="$T/none"
BRIEF_GITHUB_LOGIN="t"
BRIEF_GITHUB_REPOS="o/r"
BRIEF_POST_CHANNEL="C0CHANNEL01"
BRIEF_POST_USER_ID="U0OWNER0001"
BRIEF_JIRA_TENANT="t"
BRIEF_JIRA_BASE="https://j.test"
BRIEF_AGENT_CLI="$T/bin/agent"
BRIEF_NOTIFIER="$T/bin/notify"
BRIEF_NETWORK_PROBE="file:///dev/null"
CFG
printf '#!/bin/sh\necho "$@" >> "%s/args"; cat >> "%s/stdin"; echo "{\\"result\\":\\"FAILED x\\"}"\n' "$T" "$T" > "$T/bin/agent"
printf '#!/bin/sh\necho "$@" >> "%s/notified"\n' "$T" > "$T/bin/notify"
chmod +x "$T/bin/"*
run() { rc=0; env BRIEF_BASE="$T/base" BRIEF_NOW_DOW="$1" BRIEF_NOW_HHMM="$2" bash "$T/base/post-run.sh" || rc=$?; }

# What: a Saturday wake. Params: day 6. Expected: no agent run, no notice.
run 6 0800; [ "$rc" = 0 ] && [ ! -e "$T/args" ] || fail "weekend ran"

# What: woke after the cut-off. Params: 11:01. Expected: no agent run, a local notice.
run 2 1101; [ "$rc" = 0 ] && [ ! -e "$T/args" ] && [ -s "$T/notified" ] || fail "late run posted"

# What: the agent posts nothing. Params: stub reports FAILED.
# Expected: exit 1, a second (alert) agent call, send tool never pre-allowed.
run 2 0745
[ "$rc" = 1 ] || fail "failure exited $rc"
[ "$(wc -l < "$T/args")" -eq 2 ] || fail "expected brief and alert calls"
grep -q 'slack_send_message' "$T/args" && fail "send tool on an allow list"
grep -qE 'dangerously|Bash|Read|Write' "$T/args" && fail "broad tool granted"
grep -q 'GitHub' "$T/stdin" || fail "unread source not passed on"
grep -q 'Daily brief failed today' "$T/stdin" || fail "no alert line"

# What: second run after a full post. Params: state with ts and a reply. Expected: no agent run.
rm "$T/args"
echo '{"ts":"1.000001","replies":1}' > "$T/base/logs/post-state-$(TZ=America/Toronto date +%F).json"
run 2 0800; [ "$rc" = 0 ] && [ ! -e "$T/args" ] || fail "posted twice"
# What: a dry run after the cut-off. Params: BRIEF_DRY_RUN=1, 15:00.
# Expected: one agent call, no hook permission for sends, no notice.
rm "$T/base/logs/"post-state-*; : > "$T/notified"
export BRIEF_DRY_RUN=1; run 2 1500; unset BRIEF_DRY_RUN
[ "$rc" = 0 ] && [ "$(wc -l < "$T/args")" -eq 1 ] && [ ! -s "$T/notified" ] || fail "dry run"
grep -q 'DRY RUN' "$T/stdin" && [ -f "$T/base/data/dry-$(TZ=America/Toronto date +%F).md" ] || fail "no dry output"
# What: a dry run whose sources step fails. Params: BRIEF_DRY_RUN=1, broken post-sources.py.
# Expected: exit 1, no agent call at all (so no Slack alert), no notice.
rm "$T/args"; : > "$T/notified"; echo 'raise SystemExit(1)' > "$T/base/post-sources.py"
export BRIEF_DRY_RUN=1; run 2 0800; unset BRIEF_DRY_RUN
[ "$rc" = 1 ] && [ ! -e "$T/args" ] && [ ! -s "$T/notified" ] || fail "dry failure alerted"
echo PASS
