# Says for each version in index.json whether it works with the official Jai compiler, as `official`: {"standing": ..., "platform": "linux-x64", "round": 13}, or {"standing": "unknown"}.
# It's worked out from tools/official_status and never typed by hand. A wrong "works" is worse than an "unknown", so a version has a round's result only if
#   - the package's code is what that round ran: the same digest as in rounds.txt, by the same rule as status.jai's `digest`;
#   - every static library in the package for linux-x64 is one that the round had: its SHA-256 is in archives.txt for that round and library.
# The last such round counts. `works` becomes
#   - `partly`, if facts.txt knows something that stands in the way of this version;
#   - `unknown`, if it's from before round 11, whose checks could pass on a NaN, or if the newest version of a library that it needs doesn't work too.
# `works` means what it does in rounds.txt: what was tried had no failure, and some tests can have been skipped. `unknown` means that no result counts for exactly this version, and not
# that nobody has tried it.
# A version without a round can still have `problems`: what facts.txt knows of it. Rounds run on linux-x64 only, so nothing is said about other platforms.
# Usage: official.py <index.json, which it changes> <code.json from verify_index.py>
#        official.py -digest <a library's folder>     # prints the digest. CI compares it with status.jai's, for every library
import hashlib, io, json, os, re, sys, tarfile

HERE = os.path.dirname(os.path.abspath(__file__))
STATUS = os.environ.get("OFFICIAL_STATUS") or os.path.join(HERE, "..", "..", "tools", "official_status")   # another folder for the test
FIRST_ROUND_THAT_SEES_A_NAN = 11
NOT_IMPORTED = {"tests", "tools", "examples", "benches", "lib", "target"}   # as in library_files.jai


def read_fields(name, counts):
    rows = []
    with open(os.path.join(STATUS, name), encoding="utf-8") as f:
        for line in f.read().split("\n"):
            if line and not line.startswith("#"):
                fields = line.split("\t")
                if counts.get(fields[0]) != len(fields):
                    sys.exit(f"{name}: {len(fields)} fields, not {counts.get(fields[0])}: {line[:120]}")
                rows.append(fields)
    return rows


def digest(files):
    """status.jai's `digest`. `files` has the .jai files that users import, by their path in the library's folder."""
    text = ""
    for path in sorted(files):
        text += path + "\n"
        for line in files[path].decode("utf-8").replace("\r\n", "\n").split("\n"):
            stripped = line.strip(" \t\r\n\v\f")
            if stripped and not stripped.startswith("//") and not ("compiler_report(tprint(" in line and "isn't here" in line):
                text += line + "\n"
    return hashlib.sha256(text.encode()).hexdigest()[:16]


def imported(path):
    return path.endswith(".jai") and not any(part in NOT_IMPORTED or part.startswith(".") for part in path.split("/"))


def inspect(name, version, package):
    """What has to be known of a version's package for linux-x64, from the bytes of its .tar.gz."""
    with tarfile.open(fileobj=io.BytesIO(package), mode="r:gz") as t:
        files = {m.name.removeprefix(f"{name}/"): t.extractfile(m).read() for m in t.getmembers() if m.isfile()}
    problems = []
    for _, library, kind, path, text, what, _ in (f for f in read_fields("facts.txt", {"fact": 7, "who": 4}) if f[0] == "fact"):
        if library != name or kind != "known":
            continue
        # The manifest isn't in the package. Its version is all that a fact looks for there.
        there = text == f'version = "{version}"' if path == "jai-libs.toml" else text.encode() in files.get(path, b"")
        if there:
            problems.append(what)
    return {
        "digest": digest({path: data for path, data in files.items() if imported(path)}),
        "archives": sorted(hashlib.sha256(data).hexdigest() for path, data in files.items() if path.endswith((".a", ".lib"))),
        "problems": problems,
    }


def standing(name, code, rounds, archives):
    found = None
    for _, library, number, _, platform, _, _, _, _, ran, result, _, _ in rounds:
        if library == name and ran == code["digest"] and all((number, name, archive) in archives for archive in code["archives"]):
            found = {"standing": result, "platform": platform, "round": int(number)}
    if found and found["standing"] == "works":
        if code["problems"]:
            found["standing"] = "partly"
        elif found["round"] < FIRST_ROUND_THAT_SEES_A_NAN:
            found = None
    found = found or {"standing": "unknown"}
    if code["problems"]:
        found["problems"] = code["problems"]
    return found


def add(libraries, codes):
    rounds = [f for f in read_fields("rounds.txt", {"round": 13, "since": 5}) if f[0] == "round"]
    archives = {tuple(f[1:]) for f in read_fields("archives.txt", {"archive": 4})}
    for fields in rounds:
        if fields[10] not in ("works", "partly", "not") or fields[4] != "linux-x64":
            sys.exit(f"rounds.txt: {fields[1]} is {fields[10]} on {fields[4]}, which official.py doesn't know")
    for name, library in libraries.items():
        for version, entry in library["versions"].items():
            entry["official"] = standing(name, codes[name][version], rounds, archives)
    # A library is no better than what it needs. Once more for each that changes, as that can be needed too.
    changed = True
    while changed:
        changed = False
        for name, library in libraries.items():
            for entry in library["versions"].values():
                needs = [libraries[needed]["versions"][libraries[needed]["latest"]]["official"]["standing"] for needed in entry["needs"]]
                if entry["official"]["standing"] == "works" and any(of != "works" for of in needs):
                    entry["official"] = {"standing": "unknown"}
                    changed = True


def print_digest(folder):
    paths = [os.path.relpath(os.path.join(where, name), folder).replace(os.sep, "/") for where, _, names in os.walk(folder) for name in names]
    files = {}
    for path in filter(imported, paths):
        with open(os.path.join(folder, path), "rb") as f:
            files[path] = f.read()
    print(digest(files))


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "-digest":
        return print_digest(sys.argv[2])
    if len(sys.argv) != 3:
        sys.exit("usage: official.py <index.json> <code.json>")
    with open(sys.argv[1]) as f:
        index = json.load(f)
    with open(sys.argv[2]) as f:
        add(index["libraries"], json.load(f))
    with open(sys.argv[1], "w") as f:
        json.dump(index, f, indent=1, sort_keys=True)
        f.write("\n")
    counts = {}
    for library in index["libraries"].values():
        of = library["versions"][library["latest"]]["official"]["standing"]
        counts[of] = counts.get(of, 0) + 1
    print("With the official compiler, the latest versions: " + ", ".join(f"{count} {of}" for of, count in sorted(counts.items())))


if __name__ == "__main__":
    main()
