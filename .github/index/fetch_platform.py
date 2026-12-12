# Downloads what the index lists for one platform, the latest version of each library, checking each file, and writes
# libraries.txt for tests/packages/check.jai and fit.jai. Usage: fetch_platform.py <index.json> <platform> <output folder> [related [<new package> [names-only]]]
# With `related`, only libraries that need others or that others need. <new package> is a folder with one library's <library>-<version>.json and its
# file for the platform, from tools/package.jai: that takes the place of what's published, and only what's related to it is fetched, through others too.
# If that's nothing, libraries.txt is empty. Then published.txt names the published files it's put beside, and `names-only` writes just that, with no download: a release
# compares the two, as something else can have been published in between.
import glob, hashlib, json, os, shutil, sys, urllib.request


def related(latest, new):
    """The libraries to fetch: those with a need on any platform, and what they need. Or with `new`, all that hang together with it."""
    links = {name: set() for name in latest}
    for name, entry in latest.items():
        for needed in entry["needs"] + entry["windows_needs"]:
            if needed not in latest:
                sys.exit(f"{name} needs {needed}, which isn't published")
            links[name].add(needed)
            links[needed].add(name)
    if not new:
        return {name for name in latest if links[name]} or sys.exit("no library in the index needs another")
    found, left = set(), [new]
    while left:
        name = left.pop()
        if name not in found:
            found.add(name)
            left += links[name]
    return found if len(found) > 1 else set()


def read_new(folder, platform):
    """The name of the package in `folder`, and an entry for it as the index has them. Its file is there and has no URL."""
    metas = glob.glob(f"{folder}/*.json")
    if len(metas) != 1:
        sys.exit(f"{folder} must hold one library's .json, and has {len(metas)}")
    with open(metas[0]) as f:
        meta = json.load(f)
    name = meta["name"]
    files = [file for file in (f"{name}-{platform}.tar.gz", f"{name}-any.tar.gz", f"{name}-GPL-any.tar.gz") if os.path.exists(f"{folder}/{file}")]
    if len(files) != 1:
        sys.exit(f"{folder} must hold {name}'s file for {platform}, and has {len(files)}")
    return name, {"needs": meta["needs"], "windows_needs": meta["windows_needs"], "kept_apart": meta["kept_apart"], "platforms": {platform: {"file": files[0]}}}


def main():
    index_path, platform, out = sys.argv[1:4]
    only_related, new_folder = sys.argv[4:5] == ["related"], (sys.argv[5:6] or [None])[0]
    names_only = sys.argv[6:7] == ["names-only"]
    if len(sys.argv) > 7 or (len(sys.argv) > 4 and not only_related) or (len(sys.argv) > 6 and not names_only):
        sys.exit("usage: fetch_platform.py <index.json> <platform> <output folder> [related [<new package> [names-only]]]")
    with open(index_path) as f:
        libraries = json.load(f)["libraries"]
    os.makedirs(out, exist_ok=True)
    latest = {name: library["versions"][library["latest"]] for name, library in libraries.items()}
    new = None
    if new_folder:
        new, latest[new] = read_new(new_folder, platform)
    wanted = related(latest, new) if only_related else set(latest)

    if new:
        with open(os.path.join(out, "published.txt"), "w") as f:
            for name in sorted(wanted - {new}):
                f.write(f"{name} {libraries[name]['latest']} {latest[name]['platforms'][platform]['sha256']}\n")
        if names_only:
            return

    def closure(name, seen):
        if name not in seen:
            seen.append(name)
            entry = latest[name]
            for needed in entry["needs"] + (entry["windows_needs"] if platform == "windows-x64" else []):
                closure(needed, seen)
        return seen

    lines = []
    for name, entry in sorted(latest.items()):
        if name not in wanted:
            continue
        item = entry["platforms"][platform]
        if name == new:
            shutil.copy(os.path.join(new_folder, item["file"]), os.path.join(out, item["file"]))
            lines.append(f"{name} {item['file']} {1 if entry['kept_apart'] else 0} {','.join(closure(name, []))}\n")
            continue
        with urllib.request.urlopen(item["url"], timeout=600) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != item["sha256"]:
            sys.exit(f"{item['url']}: wrong SHA-256")
        with open(os.path.join(out, item["file"]), "wb") as f:
            f.write(data)
        lines.append(f"{name} {item['file']} {1 if entry['kept_apart'] else 0} {','.join(closure(name, []))}\n")
    with open(os.path.join(out, "libraries.txt"), "w") as f:
        f.writelines(lines)
    print(f"{len(lines)} libraries for {platform}")


main()
