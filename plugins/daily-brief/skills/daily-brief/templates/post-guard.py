#!/usr/bin/env python3
"""Claude Code hook that limits the unattended brief's only write.

`pre` runs before slack_send_message and exits 2 (deny) unless every rule holds.
`post` records what the member check and each send returned. The prompt asks the
model to behave; this is what enforces it.
"""
import json
import os
import re
import sys

SEND = "slack_send_message"
MEMBERS = "slack_list_channel_members"
ID = re.compile(r"\bU[A-Z0-9]{8,}\b")
FORBIDDEN = re.compile(
    r"/Users/|~/|@orium\.com|\borch\b|orch#|orchestrat|ledger|\bworkers?\b|\b(old|new) mac\b|run folder",
    re.IGNORECASE)


def deny(reason):
    print("post-guard: " + reason, file=sys.stderr)
    sys.exit(2)


def load(path):
    try:
        with open(path) as f:
            return json.load(f)
    except FileNotFoundError:
        return {}


def save(path, state):
    with open(path, "w") as f:
        json.dump(state, f)


def text_of(value):
    return value if isinstance(value, str) else json.dumps(value)


def main(phase):
    event = json.load(sys.stdin)
    tool, inp = event["tool_name"], event["tool_input"]
    path = os.environ["BRIEF_GUARD_STATE"]
    channel, owner = os.environ["BRIEF_POST_CHANNEL"], os.environ["BRIEF_POST_USER_ID"]
    alert = os.environ.get("BRIEF_GUARD_MODE") == "alert"
    state = load(path)

    if phase == "post" and tool.endswith(MEMBERS):
        response = text_of(event.get("tool_response"))
        state["solo"] = (inp.get("channel_id") == channel and inp.get("include_bots") is True
                         and not inp.get("cursor") and "No more members" in response
                         and set(ID.findall(response)) == {owner})
        save(path, state)
    elif phase == "post" and tool.endswith(SEND):
        if alert:
            state["alerted"] = True
        elif inp.get("thread_ts"):
            state["replies"] = state.get("replies", 0) + 1
        else:
            link = re.search(r"/p(\d{10})(\d{6})", text_of(event.get("tool_response")))
            state["ts"] = "%s.%s" % link.groups() if link else "unknown"
        save(path, state)
    elif phase == "pre" and tool.endswith(SEND):
        message, thread = inp.get("message") or "", inp.get("thread_ts")
        if inp.get("channel_id") != channel:
            deny("only channel %s is allowed" % channel)
        if state.get("solo") is not True:
            deny("the channel is not verified as having the owner as its only member; "
                 "call %s with include_bots true and response_format ids_only first" % MEMBERS)
        if inp.get("reply_broadcast") or inp.get("draft_id"):
            deny("no broadcast and no drafts")
        if FORBIDDEN.search(message):
            deny("message holds a local path, an internal term or an email address: %r"
                 % FORBIDDEN.search(message).group(0))
        if not message.strip() or len(message) > 5000:
            deny("message must be 1 to 5000 characters")
        if alert:
            if thread or state.get("alerted") or not message.startswith("Daily brief failed") or "\n" in message.strip():
                deny("alert mode sends one line starting 'Daily brief failed'")
        elif thread:
            if thread != state.get("ts"):
                deny("replies go only under today's brief")
            if state.get("replies", 0) >= 2:
                deny("at most two replies")
        else:
            if state.get("ts"):
                deny("today's brief is already posted")
            if len([line for line in message.splitlines() if line.strip()]) > 6:
                deny("the channel message is at most 6 lines")
            errors = [e for e in os.environ.get("BRIEF_GUARD_ERRORS", "").split(",") if e]
            missing = [e for e in errors if "Not read" not in message or e not in message]
            if missing:
                deny("name the unread source in a 'Not read:' line: " + ", ".join(missing))
        # The send tool is on no allow list: this decision is the only thing that
        # permits it, so a run where the hook does not fire cannot post at all.
        print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse",
                                                 "permissionDecision": "allow"}}))


if __name__ == "__main__":
    try:
        main(sys.argv[1])
    except SystemExit:
        raise
    except BaseException as error:  # any failure denies
        deny("guard error: %r" % error)
