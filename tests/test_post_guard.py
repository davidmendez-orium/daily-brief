import json, os, subprocess, tempfile, unittest

GUARD = os.path.join(os.path.dirname(__file__), "..", "plugins/daily-brief/skills/daily-brief/templates/post-guard.py")
SEND = "mcp__claude_ai_Slack__slack_send_message"
MEMBERS = "mcp__claude_ai_Slack__slack_list_channel_members"
OWNER, CH = "U0OWNER0001", "C0CHANNEL01"
SOLO = "# Channel Members (1)\n\n%s\n\nNo more members available." % OWNER


class Guard(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.env = dict(os.environ, BRIEF_GUARD_STATE=os.path.join(self.dir, "s.json"),
                        BRIEF_POST_CHANNEL=CH, BRIEF_POST_USER_ID=OWNER, BRIEF_GUARD_MODE="brief",
                        BRIEF_GUARD_ERRORS="")

    def run_guard(self, phase, tool, inp, response=None):
        data = {"tool_name": tool, "tool_input": inp, "tool_response": response}
        return subprocess.run(["/usr/bin/python3", GUARD, phase], input=json.dumps(data), text=True,
                              capture_output=True, env=self.env).returncode

    def members(self, text=SOLO, **extra):
        inp = {"channel_id": CH, "include_bots": True, "response_format": "ids_only", **extra}
        self.run_guard("post", MEMBERS, inp, text)

    def send(self, msg="Done: a thing", **extra):
        return self.run_guard("pre", SEND, {"channel_id": CH, "message": msg, **extra})

    def sent(self, ts="1798558982.704789", **extra):
        self.run_guard("post", SEND, {"channel_id": CH, "message": "x", **extra},
                       json.dumps({"message_link": "https://x.slack.com/archives/%s/p%s" % (CH, ts.replace(".", ""))}))

    # What: Send before any member check. Params: fresh state.
    # Expected: denied: membership unproven.
    def test_no_member_check_no_post(self):
        self.assertEqual(self.send(), 2)

    # What: Send after a solo member check. Params: members = owner only.
    # Expected: allowed, with an explicit allow decision.
    def test_owner_alone_may_post(self):
        self.members()
        self.assertEqual(self.send(), 0)
        r = subprocess.run(["/usr/bin/python3", GUARD, "pre"], text=True, capture_output=True, env=self.env,
                           input=json.dumps({"tool_name": SEND, "tool_input": {"channel_id": CH, "message": "a"}}))
        self.assertIn('"permissionDecision": "allow"', r.stdout)

    # What: Another person is in the channel. Params: two member ids.
    # Expected: denied.
    def test_second_member_blocks(self):
        self.members(SOLO.replace(OWNER, OWNER + "\nU0SOMEONE01"))
        self.assertEqual(self.send(), 2)

    # What: Member check that hides bots. Params: include_bots false.
    # Expected: denied: a bot could be a member unseen.
    def test_member_check_without_bots_does_not_count(self):
        self.members(include_bots=False)
        self.assertEqual(self.send(), 2)

    # What: Member list is paginated. Params: a next cursor.
    # Expected: denied: list incomplete.
    def test_more_pages_blocks(self):
        self.members(SOLO.replace("No more members available.", "next cursor: abc"))
        self.assertEqual(self.send(), 2)

    # What: Send to a different channel. Params: another channel id.
    # Expected: denied.
    def test_other_channel_blocked(self):
        self.members()
        self.assertEqual(self.run_guard("pre", SEND, {"channel_id": "C0OTHER0001", "message": "x"}), 2)

    # What: Second top-level post the same day. Params: a recorded ts.
    # Expected: denied.
    def test_one_top_message_a_day(self):
        self.members()
        self.sent()
        self.assertEqual(self.send(), 2)

    # What: Thread reply limits. Params: wrong ts, right ts, two sent replies.
    # Expected: only up to two replies under today's ts.
    def test_replies_only_to_todays_message_and_at_most_two(self):
        self.members()
        self.sent()
        ts = "1798558982.704789"
        self.assertEqual(self.send(thread_ts="1700000000.000001"), 2)
        self.assertEqual(self.send(thread_ts=ts), 0)
        self.sent(thread_ts=ts)
        self.sent(thread_ts=ts)
        self.assertEqual(self.send(thread_ts=ts), 2)

    # What: Reply also sent to the channel. Params: reply_broadcast true.
    # Expected: denied.
    def test_broadcast_blocked(self):
        self.members()
        self.sent()
        self.assertEqual(self.send(thread_ts="1798558982.704789", reply_broadcast=True), 2)

    # What: Internal terms in the text. Params: paths, run terms, a work email.
    # Expected: each denied.
    def test_local_names_and_addresses_blocked(self):
        self.members()
        for bad in ("see /Users/x/file", "~/dev/thing", "orch#10", "the orchestrator", "LEDGER.md",
                    "a worker said", "the old Mac", "mail a.b@orium.com"):
            self.assertEqual(self.send(bad), 2, bad)

    # What: Over-long channel message. Params: 7 lines.
    # Expected: denied.
    def test_tldr_is_at_most_six_lines(self):
        self.members()
        self.assertEqual(self.send("\n".join(["l"] * 7)), 2)

    # What: A source failed to load. Params: errors = GitHub.
    # Expected: denied until the post names it.
    def test_unread_source_must_be_named(self):
        self.env["BRIEF_GUARD_ERRORS"] = "GitHub"
        self.members()
        self.assertEqual(self.send("Done: x"), 2)
        self.assertEqual(self.send("Done: x\nNot read: GitHub"), 0)

    # What: Failure alert run. Params: a normal brief, then the alert line.
    # Expected: only the alert line is allowed.
    def test_alert_mode_sends_only_the_failure_line(self):
        self.env["BRIEF_GUARD_MODE"] = "alert"
        self.members()
        self.assertEqual(self.send("Done: x"), 2)
        self.assertEqual(self.send("Daily brief failed today."), 0)

    # What: Hook gets unreadable input. Params: not JSON.
    # Expected: exit 2, so nothing is sent.
    def test_bad_input_fails_closed(self):
        r = subprocess.run(["/usr/bin/python3", GUARD, "pre"], input="not json", text=True,
                           capture_output=True, env=self.env)
        self.assertEqual(r.returncode, 2)


if __name__ == "__main__":
    unittest.main()
