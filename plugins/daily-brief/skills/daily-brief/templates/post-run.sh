#!/usr/bin/env bash
# Weekday threaded Slack brief: TLDR in the channel, detail in its thread.
# The model gets no shell and no file access; its only write is one Slack send
# that post-guard.py has to allow.
set -eu

BASE="${BRIEF_BASE:-$HOME/daily-brief}"
export BRIEF_BASE="$BASE"
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
set -a
# shellcheck disable=SC1091
. "$BASE/config.env"
set +a
: "${BRIEF_POST_CHANNEL:?set in config.env}" "${BRIEF_POST_USER_ID:?set in config.env}"

export TZ="${BRIEF_TIMEZONE:-America/Toronto}"
TODAY="$(date +%F)"
NOW="${BRIEF_NOW_HHMM:-$(date +%H%M)}"
DOW="${BRIEF_NOW_DOW:-$(date +%u)}"
LATEST="${BRIEF_LATEST:-1100}"
CLI="${BRIEF_AGENT_CLI:-claude}"
NOTIFIER="${BRIEF_NOTIFIER:-osascript}"
mkdir -p "$BASE/logs" "$BASE/data"
STATE="$BASE/logs/post-state-$TODAY.json"
exec >>"$BASE/logs/post-$TODAY.log" 2>&1
echo "== $(date '+%F %T %Z') start"

local_notice() {
  "$NOTIFIER" -e "display notification \"$1\" with title \"Daily brief\"" || echo "notification failed"
}

[ "$DOW" -le 5 ] || { echo "weekend, not posting"; exit 0; }

posted() { [ -f "$STATE" ] && jq -e '.ts and (.replies // 0) >= 1' "$STATE" >/dev/null; }
posted && { echo "already posted today"; exit 0; }

DRY="${BRIEF_DRY_RUN:-}"   # compose only: no send, no cut-off, no alert
if [ -z "$DRY" ] && [ "$((10#$NOW))" -gt "$((10#$LATEST))" ]; then
  echo "after $LATEST, not posting"
  local_notice "Not posted: the Mac was not available before the cut-off."
  exit 0
fi

LOCK="$BASE/logs/post.lock"
mkdir "$LOCK" 2>/dev/null || { echo "another run holds $LOCK"; exit 0; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/brief-post.XXXXXX")"
trap 'rm -r "$WORK"; rmdir "$LOCK"' EXIT

SLACK=mcp__claude_ai_Slack__slack
READ_TOOLS="ToolSearch,${SLACK}_list_channel_members,${SLACK}_read_channel,${SLACK}_read_thread,${SLACK}_search_public_and_private,mcp__atlassian__searchJiraIssuesUsingJql,mcp__atlassian__getJiraIssue,mcp__claude_ai_Google_Calendar__list_events"
ALERT_TOOLS="ToolSearch,${SLACK}_list_channel_members"

hook() { printf '/usr/bin/python3 -I "%s/post-guard.py" %s || exit 2' "$BASE" "$1"; }
jq -n --arg pre "$(hook pre)" --arg post "$(hook post)" '{hooks: {
  PreToolUse:  [{matcher: "slack_send_message", hooks: [{type: "command", command: $pre}]}],
  PostToolUse: [{matcher: "slack_send_message|slack_list_channel_members",
                 hooks: [{type: "command", command: $post}]}]}}' > "$WORK/settings.json"

# The membership proof must come from this run.
if [ -f "$STATE" ]; then jq 'del(.solo, .alerted)' "$STATE" > "$WORK/s" && cp "$WORK/s" "$STATE"; fi
export BRIEF_GUARD_STATE="$STATE" BRIEF_POST_CHANNEL BRIEF_POST_USER_ID

agent() {   # <model> <allowed-tools> <prompt-file>; prints the CLI's JSON
  (cd "$WORK" && perl -e 'alarm shift; exec @ARGV' "${BRIEF_RUN_TIMEOUT:-900}" \
    "$CLI" -p --model "$1" --permission-mode default --setting-sources "" \
    --settings "$WORK/settings.json" --tools ToolSearch --allowedTools "$2" \
    --no-session-persistence --max-budget-usd "${BRIEF_MAX_USD:-2}" \
    --output-format json < "$3")
}

fail() {   # <reason>
  echo "FAILED: $1"
  [ -z "$DRY" ] || exit 1   # compose only: the alert below can post to Slack
  local_notice "Today's brief failed. See ~/daily-brief/logs."
  { echo "Post exactly this one line to Slack channel $BRIEF_POST_CHANNEL, after calling"
    echo "slack_list_channel_members on it with include_bots true and response_format ids_only."
    echo "Do nothing else."
    echo "Daily brief failed today ($TODAY). The log on the Mac has the reason."
  } > "$WORK/alert.md"
  BRIEF_GUARD_MODE=alert BRIEF_GUARD_ERRORS="" agent haiku "$ALERT_TOOLS" "$WORK/alert.md" || echo "Slack alert failed"
  exit 1
}

until curl -s -o /dev/null --max-time 10 "${BRIEF_NETWORK_PROBE:-https://api.anthropic.com}"; do
  [ "$((10#$(date +%H%M)))" -lt "$((10#$LATEST))" ] || fail "no network before $LATEST"
  sleep 60
done

LOCAL="$(bash "$BASE/collect.sh" | tail -1)" || fail "collect.sh"
/usr/bin/python3 "$BASE/post-sources.py" "$LOCAL" > "$BASE/data/post-$TODAY.json" || fail "post-sources.py"
ERRORS="$(jq -r '.errors | join(",")' "$BASE/data/post-$TODAY.json")"

{ cat "$BASE/post-prompt.md"
  echo
  echo "## RUN"
  echo "today: $TODAY ($(date +%A)); channel: $BRIEF_POST_CHANNEL; owner: $BRIEF_POST_USER_ID"
  echo "jira tenant: ${BRIEF_JIRA_TENANT:?}; jira base: ${BRIEF_JIRA_BASE:?}"
  [ -f "$STATE" ] && jq -r 'if .ts then "The channel message is already posted. Post only the missing reply, thread_ts \(.ts)." else empty end' "$STATE"
  echo
  echo "## DATA"
  cat "$BASE/data/post-$TODAY.json"
} > "$WORK/prompt.md"

if [ -n "$DRY" ]; then
  printf '\n## DRY RUN\nDo not post. Answer with the channel message and the reply in full, then one line per tool that failed.\n' >> "$WORK/prompt.md"
  echo '{}' > "$WORK/settings.json"   # no hook, so nothing can permit a send
  BRIEF_GUARD_MODE=brief agent "${BRIEF_POST_MODEL:-sonnet}" "$READ_TOOLS" "$WORK/prompt.md" > "$WORK/out.json" || echo "agent exited non-zero"
  jq -r '"\(.result)\n\ncost_usd: \(.total_cost_usd) turns: \(.num_turns) seconds: \((.duration_ms // 0) / 1000)"' \
    "$WORK/out.json" > "$BASE/data/dry-$TODAY.md"
  echo "dry run: $BASE/data/dry-$TODAY.md"
  exit 0
fi

BRIEF_GUARD_MODE=brief BRIEF_GUARD_ERRORS="$ERRORS" \
  agent "${BRIEF_POST_MODEL:-sonnet}" "$READ_TOOLS" "$WORK/prompt.md" > "$WORK/out.json" || echo "agent exited non-zero"
jq -r '"result: \(.result)\ncost_usd: \(.total_cost_usd) turns: \(.num_turns) seconds: \((.duration_ms // 0) / 1000)"' \
  "$WORK/out.json" || echo "no readable agent output"

posted || fail "brief not posted"
echo "== $(date '+%F %T %Z') posted"
