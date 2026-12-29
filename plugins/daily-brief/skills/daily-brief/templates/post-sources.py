#!/usr/bin/env python3
"""Everything the model must not fetch itself: GitHub, open decisions, commits.

Reads the collect.sh output named in argv[1] and prints one JSON document. A
source that fails is listed in `errors`, never returned as an empty result.
"""
import datetime as dt
import json
import os
import re
import subprocess
import sys
from zoneinfo import ZoneInfo

TZ = ZoneInfo("America/Toronto")
TICKET = re.compile(r"\b[A-Z][A-Z0-9]+-\d+\b")


def local_day(stamp):
    """GitHub stamps are UTC; the brief dates work by the Toronto day."""
    if not stamp:
        return None
    return dt.datetime.fromisoformat(stamp.replace("Z", "+00:00")).astimezone(TZ).date().isoformat()


def github(login, repos, start):
    out = {}
    queries = {"merged": "merged:>=" + start, "open": "state:open",
               "review_requested": "review-requested:%s state:open" % login}
    scope = " ".join("repo:" + r for r in repos)
    for name, extra in queries.items():
        author = "" if name == "review_requested" else "author:%s " % login
        raw = subprocess.run(["gh", "api", "-X", "GET", "search/issues", "-f",
                              "q=is:pr %s%s %s" % (author, extra, scope), "-f", "per_page=50"],
                             capture_output=True, text=True, timeout=60, check=True).stdout
        out[name] = [{"number": i["number"], "repo": i["repository_url"].rsplit("/", 1)[-1],
                      "title": i["title"], "url": i["html_url"], "draft": i.get("draft"),
                      "merged_on": local_day((i.get("pull_request") or {}).get("merged_at")),
                      "updated_on": local_day(i["updated_at"])} for i in json.loads(raw)["items"]]
    return out


def decisions(path):
    """Ticket questions under 'Waiting on owner'. Lines about no ticket are tooling."""
    found, inside = [], False
    with open(path) as f:
        for line in f:
            if line.startswith("## "):
                inside = "waiting on owner" in line.lower()
            elif inside and line.startswith("- ") and TICKET.search(line):
                text = re.sub(r"^- @\S+ [\d:]+ [A-Z-]+:\s*", "", line.strip())
                found.append(re.sub(r"\[stream [^\]]*\]\s*|\([a-z0-9-]+\)\s*", "", text)[:600])
    return found


def main():
    with open(sys.argv[1]) as f:
        local = json.load(f)
    start = local["window"]["start"]
    result = {"window": local["window"], "errors": [],
              "commits": {repo: [{"date": c["date"], "subject": c["subject"][:150]} for c in commits]
                          for repo, commits in local["git"].items() if commits}}
    if local["local_capability"]["git_repos_found"] == 0:
        result["errors"].append("local commits")
    try:
        result["github"] = github(os.environ["BRIEF_GITHUB_LOGIN"],
                                  os.environ["BRIEF_GITHUB_REPOS"].split(), start)
    except Exception as error:
        print("github: %r" % error, file=sys.stderr)
        result["errors"].append("GitHub")
    path = os.environ.get("BRIEF_DECISIONS_FILE")
    if path:
        try:
            result["open_decisions"] = decisions(path)
        except Exception as error:
            print("decisions: %r" % error, file=sys.stderr)
            result["errors"].append("open decisions")
    json.dump(result, sys.stdout)


if __name__ == "__main__":
    main()
