#!/usr/bin/env bash
# Switch the threaded Slack brief on or off: post-schedule.sh on|off
# `on` copies the post-* files and collect.sh into the install folder and loads
# a Mon-Fri 07:45 LaunchAgent. config.env must already hold the BRIEF_POST_* keys.
set -eu
SRC="$(cd "$(dirname "$0")" && pwd)"
BASE="${BRIEF_BASE:-$HOME/daily-brief}"
LABEL="com.davidmendez.daily-brief-post"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

case "${1:-}" in
  on)
    grep -q '^BRIEF_POST_CHANNEL=' "$BASE/config.env" || { echo "set the BRIEF_POST_* keys in $BASE/config.env first" >&2; exit 1; }
    mkdir -p "$BASE/logs" "$HOME/Library/LaunchAgents"
    for f in collect.sh post-run.sh post-guard.py post-sources.py post-prompt.md; do cp "$SRC/$f" "$BASE/$f"; done
    sed -e "s|__BASE__|$BASE|g" -e "s|__LABEL__|$LABEL|g" -e 's|__HOUR__|7|g' -e 's|__MINUTE_PADDED__|45|g' \
        -e 's|__MINUTE__|45|g' -e 's|/run\.sh<|/post-run.sh<|' "$SRC/launchd.plist.template" > "$PLIST"
    plutil -lint "$PLIST"
    launchctl bootstrap "$DOMAIN" "$PLIST"
    echo "on: $PLIST"
    ;;
  off)
    launchctl bootout "$DOMAIN/$LABEL"
    rm "$PLIST"
    echo "off"
    ;;
  *) echo "usage: $0 on|off" >&2; exit 2 ;;
esac
