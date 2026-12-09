# Downloads what the index lists for one platform, the latest version of each library, checking each file, and writes
# libraries.txt for tests/packages/check.jai. Usage: fetch_platform.py <index.json> <platform> <output folder>
import hashlib, json, os, sys, urllib.request


def main():
    index_path, platform, out = sys.argv[1:4]
    with open(index_path) as f:
        libraries = json.load(f)["libraries"]
    os.makedirs(out, exist_ok=True)
    latest = {name: library["versions"][library["latest"]] for name, library in libraries.items()}

    def closure(name, seen):
        if name not in seen:
            seen.append(name)
            entry = latest[name]
            for needed in entry["needs"] + (entry["windows_needs"] if platform == "windows-x64" else []):
                closure(needed, seen)
        return seen

    lines = []
    for name, entry in sorted(latest.items()):
        item = entry["platforms"][platform]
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
