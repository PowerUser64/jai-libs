# Refuses an index that takes something back from the one that's out: a library or a version that's no longer listed, a library whose latest version is one that was there
# already and wasn't the latest, or anything else under a version that's out: its files, where they are, its source archive, or that it's kept apart for its license. A release can't change, so those can't either.
# Whether it works with the official compiler can change, as more is tried. Only `libraries` is compared: `all`, the archives of all libraries, is made from them.
# What a version needs and its license can: the manifest is newer than the release's own text. That's only shown. make_index.py goes by the checkout it runs in, so one from an older
# commit loses what came since, and verify_index.py can't see that, as everything it lists is there.
# Usage: compare_index.py <new index.json> <the index that's out> [<library>|<library>@<version>,...]
# If the repository is renamed or moves, every URL changes and this refuses every library: on that day, this script has to be changed too.
# The exit code is 0 for an index that's new and takes nothing back, 3 if it's the same as the one that's out, and 1 if it can't be published.
# The last argument names what's meant to be gone, and must be exactly that: `midi` for the whole library, `midi@0.1.0` for one version of it.
import json, sys


def problems(new, old, meant):
    found, used = [], set()
    for name, library in old.items():
        if name not in new:
            if name in meant:
                used.add(name)
            else:
                found.append(f"{name} is gone")
            continue
        now = new[name]
        for version, entry in library["versions"].items():
            if version not in now["versions"]:
                if f"{name}@{version}" in meant:
                    used.add(f"{name}@{version}")
                else:
                    found.append(f"{name} {version} is gone")
            else:
                new_entry = now["versions"][version]
                for platform, item in entry["platforms"].items():
                    if new_entry["platforms"].get(platform) != item:
                        found.append(f"{name} {version} has another file for {platform}, or none")
                if "source" in entry and new_entry.get("source") != entry["source"]:
                    found.append(f"{name} {version} has another source archive, or none")
                if new_entry.get("kept_apart") != entry.get("kept_apart"):
                    found.append(f"{name} {version} was {'' if entry.get('kept_apart') else 'not '}kept apart, and now it's the other way")
        # By what was there, and not by comparing numbers: versions here are also b12359 and e82fd32-1. If the latest was taken away on purpose, an older one takes its place.
        latest = library["latest"]
        if now["latest"] != latest and now["latest"] in library["versions"] and f"{name}@{latest}" not in meant:
            found.append(f"{name} goes back from {latest} to {now['latest']}")
    found += [f"{item} was meant to be gone, and it isn't, or it wasn't there" for item in sorted(meant - used)]
    return found


def main():
    if len(sys.argv) not in (3, 4):
        sys.exit("usage: compare_index.py <new index.json> <the index that's out> [<library>|<library>@<version>,...]")
    new, old = ({k: v for k, v in json.load(open(path))["libraries"].items()} for path in sys.argv[1:3])
    if not old:
        sys.exit("the index that's out lists nothing, so it can't be the right file")
    meant = set(filter(None, (sys.argv[3:4] or [""])[0].split(",")))
    found = problems(new, old, meant)
    for name in sorted(new):
        before, now = old.get(name, {}).get("latest"), new[name]["latest"]
        if before != now:
            print(f"{name}: {before or 'new'} -> {now}")
        for version, entry in old.get(name, {}).get("versions", {}).items():
            for key in ("needs", "windows_needs", "license", "official"):
                after = new[name]["versions"].get(version, entry).get(key)
                if after != entry.get(key) and not (key == "official" and key not in entry):   # the first index that has it is about every version
                    print(f"{name} {version}: {key} was {entry.get(key)!r}, and is {after!r}")
    if found:
        sys.exit("This index takes back what's published:\n  " + "\n  ".join(found))
    if new == old:
        print(f"The same {len(old)} libraries as in the index that's out")
        sys.exit(3)
    print(f"{len(old)} libraries before, {len(new)} now, and nothing is taken back" + (f" but {', '.join(sorted(meant))}" if meant else ""))


main()
