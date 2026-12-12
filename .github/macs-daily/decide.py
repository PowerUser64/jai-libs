#!/usr/bin/env python3
"""Does a workflow's daily run need the Macs? _platforms.yml asks, for a workflow that has a schedule:

    python3 -I .github/macs-daily/decide.py consumer.yml

It looks for the last run that tested the Macs, and for what trunk has changed since the commit that it tested. So a day that was missed, or cancelled before the
Macs began, loses nothing, and a day without a push starts no Mac.

- They were green: they start if a file that counts for the workflow has changed. Those are its own `paths`, with what COUNTS says here.
- They were red: they start if anything but Markdown has changed, as the fix can be anywhere. If not, none start, as the same commit would fail again, and this
  fails, so that the newest run is red as long as the Macs are.
- No run has tested them: they start.

What was changed and changed back since is no change.

A daily run tested the Macs if both were green, or one was red. Red is also a job that was cancelled after it had begun, as GitHub says `cancelled` of one that ran
out of time too: a job that hangs mustn't start again each day for the same commit. A run by hand on trunk counts if both Macs were green, and else not at all.
"""
import heapq, json, os, re, subprocess, sys
from pathlib import Path

MACS = ("macos-arm64", "macos-x64")           # as _platforms.yml calls them
JOB = {"integration.yml": "all", "consumer.yml": "consumer"}   # the job that the daily run has
COUNTS = {                                    # after the workflow's own `paths`
    # It builds and tests every library. A push that changes only a library starts that library's own workflow, and not this one.
    "integration.yml": ["bindings/**", "libs/**", "ports/**", "!**.md", "bindings/sqlite/README.md"],   # sqlite's tests read that one
    # Only for its submodule and example-deps jobs, which the daily run leaves out.
    "consumer.yml": ["!tests/submodule/**", "!tests/example_deps/**"],
}
NOT_MARKDOWN = ["**", "!**.md"]

def pattern(p):
    """GitHub's: * is anything but /, and ** anything."""
    out, i = "", 0
    while i < len(p):
        if p.startswith("**/", i): out += "(?:.*/)?"; i += 3
        elif p.startswith("**", i): out += ".*"; i += 2
        elif p[i] == "*": out += "[^/]*"; i += 1
        elif p[i] in "?+[]": raise ValueError(f"this doesn't know what {p[i]} means in {p}")
        else: out += re.escape(p[i]); i += 1
    return re.compile(out + r"\Z", re.DOTALL)

def counts(paths, file):
    """The last pattern that matches the file decides."""
    yes = False
    for p in paths:
        if pattern(p.removeprefix("!")).match(file): yes = not p.startswith("!")
    return yes

def paths_of(text):
    """A workflow's `paths` for a push: one line, as all of them here are."""
    found = re.search(r"^  push:\n(?:    .*\n)*?    paths: (\[.*\])$", text, re.M)
    if not found: raise ValueError("no `paths` in one line under `push`")
    return json.loads(found[1])

def outcome(job):
    """green, red, or None if it didn't test anything: it isn't there, waits, is going on, was skipped, or was cancelled before it began."""
    if not job: return None
    if job["conclusion"] == "success": return "green"
    if job["conclusion"] in ("failure", "timed_out"): return "red"
    if job["conclusion"] == "cancelled" and any(s["conclusion"] == "success" for s in job["steps"]): return "red"
    return None

def tested(run):
    """What a run says about the Macs: green, red, or None."""
    if all(m == "green" for m in run["macs"]): return "green"
    return "red" if "red" in run["macs"] and not run["by_hand"] else None

def decide(runs, changed_since, paths):
    """runs: those before this one, the newest first, each with its sha, its url, whether it was by_hand, and the outcome of both Macs.
    changed_since(sha): the files that differ between that commit and this one, or None if that commit isn't there any more.
    Returns whether the Macs start, whether they're red, and why."""
    last = next((r for r in runs if tested(r)), None)
    if not last: return True, False, "No run has tested the Macs before."
    was, since = tested(last), f"since {last['sha'][:8]}, which the Macs tested last ({last['url']})"
    files = changed_since(last["sha"])
    if files is None: return True, False, f"The Macs last tested {last['sha'][:8]}, and that commit isn't in trunk's history any more."
    mine = [f for f in files if counts(paths, f) or (was == "red" and counts(NOT_MARKDOWN, f))]
    if mine: return True, False, f"The Macs start: they were {was}, and {len(mine)} files that count have changed {since}, such as {mine[0]}."
    if was == "green": return False, False, f"No Mac starts: they were green, and nothing that counts has changed {since}."
    return False, True, (f"The Macs are still red, and don't start again for the same code: nothing but Markdown has changed {since}. They start on the next day after a "
                         "push of a fix. If it wasn't the code, run that run's failed jobs again, or this workflow by hand on trunk: if both Macs are green, that counts.")

# ---- What's asked of GitHub and git ----

def api(path): return json.loads(subprocess.run(["gh", "api", path], capture_output=True, text=True, check=True).stdout)

def listed(repository, workflow, event):
    page = 1
    while True:
        runs = api(f"repos/{repository}/actions/workflows/{workflow}/runs?branch=trunk&event={event}&per_page=100&page={page}")["workflow_runs"]
        yield from ({**r, "by_hand": event == "workflow_dispatch"} for r in runs)
        if len(runs) < 100: return
        page += 1

def runs_before(repository, workflow, this_run):
    """The newest first. Each is asked for its jobs only when it's looked at."""
    for r in heapq.merge(*(listed(repository, workflow, e) for e in ("schedule", "workflow_dispatch")), key=lambda r: r["id"], reverse=True):
        if r["id"] == this_run: continue
        jobs = api(f"repos/{repository}/actions/runs/{r['id']}/jobs?filter=latest&per_page=100")["jobs"]
        # Such as: all (macos-15, macos-arm64, bash)
        macs = [next((j for j in jobs if j["name"].startswith(JOB[workflow] + " (") and f" {m}," in j["name"]), None) for m in MACS]
        yield {"sha": r["head_sha"], "url": r["html_url"], "by_hand": r["by_hand"], "macs": [outcome(j) for j in macs]}

def changed_since(sha):
    if subprocess.run(["git", "cat-file", "-e", f"{sha}^{{commit}}"], capture_output=True).returncode: return None
    return [f for f in subprocess.run(["git", "diff", "--name-only", "--no-renames", "-z", sha, "HEAD"], capture_output=True, text=True, check=True).stdout.split("\0") if f]

def main():
    workflow = sys.argv[1]
    paths = paths_of(Path(".github/workflows", workflow).read_text(encoding="utf-8")) + COUNTS[workflow]
    start, red, why = decide(runs_before(os.environ["GITHUB_REPOSITORY"], workflow, int(os.environ["GITHUB_RUN_ID"])), changed_since, paths)
    why = " ".join(why.splitlines())   # a file's name can have a line break, and a line of its own could be a command to the runner
    print(f"::{'error' if red else 'notice'} title=Macs::{why}")
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f: f.write(why + "\n")
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as f: f.write(f"macs={str(start).lower()}\n")
    sys.exit(red)

if __name__ == "__main__": main()
