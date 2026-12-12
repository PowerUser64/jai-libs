# Keeps one line in the notes of each package's release: whether that version is known to work with the official compiler, from `official` in index.json. A round usually comes after the
# release, so the line changes later. The rest of the notes stays as it is, as some are written by hand. Only the notes can change in a published release.
#     notes.py <owner/repo> <index.json> [show]
# With `show`, it only says what it would change. Only releases whose line isn't right are changed, and the first of them is looked at before the others: the index must stay the latest release.
import json, subprocess, sys

START = "**Official compiler:** "
STATUS = "[the details, for the newest code](https://github.com/PowerUser64/jai-libs/blob/trunk/docs/OFFICIAL_STATUS.md)"
SAYS = {
    "works": "this version works on Linux x64. The library's own tests and examples ran there without a failure, with this code and this compiled library (round {round}).",
    "partly": "this version works in part on Linux x64 (round {round}).",
    "not": "this version doesn't work on Linux x64 (round {round}).",
    "unknown": "unknown. Nobody has tried exactly this version.",
}


def line_for(official):
    known = " Known problems: " + "; ".join(official["problems"]) + "." if official.get("problems") else ""
    return START + SAYS[official["standing"]].format(**official) + known + " Other platforms are untested there. See " + STATUS + "."


def with_line(body, line):
    """The notes with this line in the place of the one that's there, or at the end."""
    lines = body.replace("\r\n", "\n").split("\n")
    at = [i for i, text in enumerate(lines) if text.startswith(START)]
    if len(at) > 1:
        sys.exit("the notes have the line more than once: somebody has to look at them")
    if at:
        lines[at[0]] = line
        return "\n".join(lines)
    return body.replace("\r\n", "\n").rstrip("\n") + "\n\n" + line


def gh(*args):
    return subprocess.run(["gh", "api", *args], check=True, stdout=subprocess.PIPE, text=True).stdout


def main():
    if len(sys.argv) not in (3, 4) or sys.argv[3:] not in ([], ["show"]):
        sys.exit("usage: notes.py <owner/repo> <index.json> [show]")
    repo, show = sys.argv[1], len(sys.argv) == 4
    with open(sys.argv[2]) as f:
        libraries = json.load(f)["libraries"]
    releases = {r["tag_name"]: r for page in json.loads(gh("--paginate", "--slurp", f"repos/{repo}/releases?per_page=100")) for r in page if not r["draft"]}
    latest = json.loads(gh(f"repos/{repo}/releases/latest"))["tag_name"]
    if not latest.startswith("index-"):
        sys.exit(f"::error::The latest release is {latest}, and not an index")
    changed = 0
    for name, library in sorted(libraries.items()):
        for version, entry in library["versions"].items():
            tag = f"{name}-{version}"
            line = line_for(entry["official"])
            if with_line(releases[tag]["body"] or "", line) == (releases[tag]["body"] or "").replace("\r\n", "\n"):
                continue
            changed += 1
            if show:
                print(f"{tag}: {line}")
                continue
            # Read again, as somebody may have edited it since. make_latest is true if it isn't given, and would take the place of the index.
            release = json.loads(gh(f"repos/{repo}/releases/{releases[tag]['id']}"))
            gh("-X", "PATCH", f"repos/{repo}/releases/{release['id']}", "-f", f"body={with_line(release['body'] or '', line)}", "-f", "make_latest=false")
            if changed == 1:
                now = json.loads(gh(f"repos/{repo}/releases/latest"))["tag_name"]
                if not now.startswith("index-"):
                    sys.exit(f"::error::After the notes of {tag} were changed, the latest release is {now}, and not the index. Make {latest} the latest again")
    print(f"{changed} releases' notes {'would change' if show else 'changed'}")


if __name__ == "__main__":
    main()
