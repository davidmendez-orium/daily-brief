# Threaded Slack brief

A second, narrower runner for one setup: a short message in your own Slack
channel and the detail as a reply in its thread, Monday to Friday at 07:45.

- `templates/post-run.sh` collects commits and GitHub in the shell, then runs a
  model with no shell or file tools.
- `templates/post-guard.py` is the only thing that can permit a send: one
  channel, only when you are its sole member, one post a day, two replies.
- After `BRIEF_LATEST` (11:00 Toronto) nothing is posted.
- A failure shows a Mac notification and tries one line in the channel. Neither
  covers a Mac that stays off or a LaunchAgent that is not loaded, and the Slack
  line needs Claude and Slack to be working.

Add to `config.env`:

```sh
BRIEF_POST_CHANNEL="C..."          # your own channel
BRIEF_POST_USER_ID="U..."          # you
BRIEF_JIRA_TENANT="..."            # local atlassian server tenant
BRIEF_JIRA_BASE="https://<site>.atlassian.net"
BRIEF_DECISIONS_FILE=""            # optional: a file with a "## Waiting on owner" list
BRIEF_LATEST="1100"
BRIEF_POST_MODEL="sonnet"
```

Switch on: `bash templates/post-schedule.sh on`. Off: `... off`.

Tests: `bash tests/test_collect.sh`, `bash tests/test_post_run.sh`,
`python3 tests/test_post_guard.py`.
