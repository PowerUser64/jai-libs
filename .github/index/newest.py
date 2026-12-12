# Whether the commit that's checked out is still the one to make the index from. The index isn't published from an older one, as when a run of last week is started again: what its
# manifests say can be out of date, and compare_index.py can't tell a license or a need that was changed back from one that was corrected.
#     newest.py <the commit of trunk now, which was fetched>
# The exit code is 0 if nothing has changed since that the index is made from, and 3 if something has. Other commits don't count: they start no index.yml, so nothing
# would be published then. What counts is what starts it, and that's read from index.yml itself.
import re, subprocess, sys


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: newest.py <commit>")
    found = re.findall(r'^  push:\n    branches: \[trunk\]\n    paths: \[(.*)\]$', git("show", "HEAD:.github/workflows/index.yml"), re.M)
    paths = re.findall(r'"([^"]+)"', found[0]) if len(found) == 1 else []
    if not paths:
        sys.exit("newest.py: can't read the paths that start index.yml")
    # In a workflow * doesn't match a slash and ** does, as in git's glob.
    changed = git("diff", "--no-renames", "--name-only", "HEAD", sys.argv[1], "--", *(f":(top,glob){path}" for path in paths)).split("\n")[:-1]
    if changed:
        print(f"On trunk these have changed since {git('rev-parse', '--short', 'HEAD').strip()}:", *changed[:20], sep="\n  ")
        sys.exit(3)
    print("Nothing that the index is made from has changed on trunk since this commit")


main()
