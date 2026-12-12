# Makes the index, and says whether it's to be published. index.yml runs this before anything else:
#     decide.py <owner/repo> <index.json to write> <automatic|asked|trial> [<what's meant to be gone, as compare_index.py has it>]
# Publishing is automatic after a push to trunk, asked for by a person with publish=true, or it's a trial, which publishes nothing. What comes of it:
#   - A version that a manifest names isn't released yet: an ordinary thing while a release is under way. The index waits, which is no failure, and the push that brings the
#     release to trunk starts this again. It is a failure when publishing was asked for.
#   - Nothing has changed since the index that's out: there's nothing to publish, and that's no failure.
#   - It takes back something that's listed: a failure, as that has to be meant (`removed`, by hand). A trial only says so.
#   - What's known of a version with the official compiler has changed (official.py): that's a change too, and is published.
#   - A file that isn't what its checksum says, or metadata that's wrong: a failure.
# Writes to $GITHUB_OUTPUT: ready (there's an index, so it can be checked), changed, and publish (if the checks pass). Only the publish job can write, and it compares again.
import os, subprocess, sys, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
WAITS, SAME = 3, 3  # the exit codes of make_index.py and compare_index.py that aren't failures


def run(script, *args):
    r = subprocess.run([sys.executable, "-I", f"{HERE}/{script}", *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    print(r.stdout, end="", flush=True)
    return r.returncode, r.stdout.strip()


def finish(ready, changed, publish):
    text = "".join(f"{name}={str(value).lower()}\n" for name, value in (("ready", ready), ("changed", changed), ("publish", publish)))
    with open(os.environ["GITHUB_OUTPUT"], "a") as f:
        f.write(text)
    sys.exit(0)


def fail(what):
    print(f"::error::{what}")
    sys.exit(1)


def main():
    if len(sys.argv) not in (4, 5) or sys.argv[3] not in ("automatic", "asked", "trial"):
        sys.exit("usage: decide.py <owner/repo> <index.json> <automatic|asked|trial> [<removed>]")
    repo, path, kind = sys.argv[1:4]
    removed = (sys.argv[4:5] or [""])[0]

    code, text = run("make_index.py", repo, path)
    if code == WAITS:
        waits = ", ".join(line.strip() for line in text.split("\n") if line.startswith("  "))
        if kind == "asked":
            fail(f"The index can't be published yet: {waits}")
        print(f"::warning::The index isn't updated. It waits for a release: {waits}")
        finish(ready=False, changed=False, publish=False)
    if code:
        fail("The index can't be made")
    # Keeps the latest packages, which make_all.py puts into one archive.
    if run("verify_index.py", path, f"{path}.packages")[0]:
        fail("The index isn't what's published")
    if run("official.py", path, f"{path}.packages/code.json")[0]:
        fail("Can't say what works with the official compiler")

    now = f"{path}.now"
    with urllib.request.urlopen(os.environ.get("INDEX_NOW") or f"https://github.com/{repo}/releases/latest/download/index.json", timeout=120) as response, open(now, "wb") as f:
        f.write(response.read())
    code, text = run("compare_index.py", path, now, removed)
    if code == SAME:
        print("::notice::Nothing has changed since the index that's out, so there's nothing to publish")
        finish(ready=True, changed=False, publish=False)
    if code:
        if kind != "trial":
            fail("The index takes back something that's listed, or not what was meant. If it's meant, start index.yml from trunk with publish=true and removed=")
        print("::warning::This index takes back something that's listed, so it couldn't be published")
        finish(ready=True, changed=True, publish=False)
    finish(ready=True, changed=True, publish=kind != "trial")


main()
