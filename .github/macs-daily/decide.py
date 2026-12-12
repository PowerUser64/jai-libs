#!/usr/bin/env python3
"""Does a workflow's daily run need the Macs? _platforms.yml asks, for a workflow that has a schedule:

    python3 -I .github/macs-daily/decide.py consumer.yml

It looks for the last daily run of that workflow whose Mac jobs all ended by themselves, and for what trunk has changed in the workflow's own `paths` since the
commit that it tested. So a day that was missed or cancelled loses nothing, and a day without such a change starts no Mac.

- Nothing changed, and the Macs were green: none start, and this says why.
- Nothing changed, and they were red: none start either, as the same commit would fail again, and this fails, so that the newest run is red as long as the Macs are.
  Running that run's failed jobs again by hand counts, if they pass.
- Something changed, or no such run is found: they start.

What was changed and changed back since is no change. Only runs by the schedule count, not those started by hand.
"""
import json, os, re, subprocess, sys
from pathlib import Path

ENDED = {"success", "failure", "timed_out"}   # by themselves. Not cancelled, skipped or still going

def pattern(p):
    """GitHub's: * is anything but /, and ** anything."""
    out, i = "", 0
    while i < len(p):
        if p.startswith("**/", i): out += "(?:.*/)?"; i += 3
        elif p.startswith("**", i): out += ".*"; i += 2
        elif p[i] == "*": out += "[^/]*"; i += 1
        elif p[i] in "?+[]": raise ValueError(f"this doesn't know what {p[i]} means in {p}")
        else: out += re.escape(p[i]); i += 1
    return re.compile(out + r"\Z")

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

def decide(runs, changed_since, paths):
    """runs: the daily runs before this one, the newest first, each with its sha, its url and the conclusions of its Mac jobs.
    changed_since(sha): the files that differ between that commit and this one, or None if that commit isn't there any more.
    Returns whether the Macs start, whether they're red, and why."""
    last = next((r for r in runs if r["macs"] and all(c in ENDED for c in r["macs"])), None)
    if not last: return True, False, "No daily run has tested the Macs before."
    short, red = last["sha"][:8], any(c != "success" for c in last["macs"])
    files = changed_since(last["sha"])
    if files is None: return True, False, f"The Macs last tested {short}, and that commit isn't in trunk's history any more."
    mine = [f for f in files if counts(paths, f)]
    if mine: return True, False, f"{len(mine)} of this workflow's files have changed since {short}, which the Macs tested last ({last['url']}), such as {mine[0]}."
    nothing = f"nothing that this workflow tests has changed since {short}, which the Macs tested last ({last['url']})"
    if red: return False, True, f"The Macs are still red: {nothing}. They failed there, and don't start again for the same code. Fix it, or run that run's failed jobs again."
    return False, False, f"No Mac starts: {nothing}. They were green."

# ---- What's asked of GitHub and git ----

def api(path): return json.loads(subprocess.run(["gh", "api", path], capture_output=True, text=True, check=True).stdout)

def daily_runs(repository, workflow, this_run):
    """The newest first. Each is asked for its jobs only when it's looked at."""
    for page in (1, 2):
        runs = api(f"repos/{repository}/actions/workflows/{workflow}/runs?event=schedule&per_page=50&page={page}")["workflow_runs"]
        for r in runs:
            if r["id"] == this_run: continue
            jobs = api(f"repos/{repository}/actions/runs/{r['id']}/jobs?filter=latest&per_page=100")["jobs"]
            yield {"sha": r["head_sha"], "url": r["html_url"], "macs": [j["conclusion"] for j in jobs if "macos-" in j["name"]]}
        if len(runs) < 50: return

def changed_since(sha):
    if subprocess.run(["git", "cat-file", "-e", f"{sha}^{{commit}}"], capture_output=True).returncode: return None
    return [f for f in subprocess.run(["git", "diff", "--name-only", "--no-renames", "-z", sha, "HEAD"], capture_output=True, text=True, check=True).stdout.split("\0") if f]

def main():
    workflow = sys.argv[1]
    paths = paths_of(Path(".github/workflows", workflow).read_text(encoding="utf-8"))
    start, red, why = decide(daily_runs(os.environ["GITHUB_REPOSITORY"], workflow, int(os.environ["GITHUB_RUN_ID"])), changed_since, paths)
    print(f"::{'error' if red else 'notice'} title=Macs::{why}")
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f: f.write(why + "\n")
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as f: f.write(f"macs={str(start).lower()}\n")
    sys.exit(red)

if __name__ == "__main__": main()
