# Writes index.json: every published library version in this repository's releases, with each platform's URL, SHA-256 and size,
# and its license and what it needs. A release counts if it's published, not a prerelease, and holds <lib>-<version>.json and
# SHA256SUMS, which older releases don't: those are left out. Usage: make_index.py <owner/repo> <output file> [as-published]
# If a version that a manifest names isn't published, it writes nothing and its exit code is 3: the index has to wait for that. Not with `as-published`, which is for looking at what's out before publishing more: never publish that index.
import json, os, re, subprocess, sys, urllib.request

PLATFORMS = ["linux-x64", "linux-arm64", "macos-arm64", "macos-x64", "windows-x64"]


def parse_manifest(text):
    """jai-libs.toml as build.jai reads it: one key per line, a quoted string or a list of them, `#` starting a comment."""
    fields = {}
    for raw in text.split("\n"):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        key, separator, value = line.partition("=")
        if not separator:
            sys.exit(f"expected key = value, got: {line}")
        value = value.strip()
        hash_at = value.find(" #")
        if hash_at >= 0:
            value = value[:hash_at].strip()
        unquote = lambda s: s[1:-1] if len(s) >= 2 and s[0] == '"' and s[-1] == '"' else sys.exit(f"expected a quoted string, got {s}")
        if value.startswith("["):
            inner = value[1:-1].strip()
            fields[key.strip()] = [unquote(part.strip()) for part in inner.split(",")] if inner else []
        else:
            fields[key.strip()] = unquote(value)
    return fields


def read_manifests():
    manifests = {}
    for kind in ("bindings", "libs", "ports"):
        for name in sorted(os.listdir(kind)):
            path = f"{kind}/{name}/jai-libs.toml"
            if os.path.exists(path):
                with open(path) as f:
                    manifests[name] = parse_manifest(f.read())
    return manifests


def fetch(url):
    with urllib.request.urlopen(url, timeout=120) as response:
        return response.read()


def main():
    repo, output = sys.argv[1:3]
    as_published = sys.argv[3:] == ["as-published"]
    if sys.argv[3:] and not as_published:
        sys.exit("usage: make_index.py <owner/repo> <output file> [as-published]")
    pages = subprocess.run(["gh", "api", "--paginate", "--slurp", f"repos/{repo}/releases?per_page=100"], check=True, capture_output=True).stdout
    releases = [r for page in json.loads(pages) for r in page]
    manifests = read_manifests()
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "excluded.txt")) as f:
        excluded = {line.strip() for line in f if line.strip() and not line.startswith("#")}
    libraries = {}
    for release in sorted(releases, key=lambda r: r.get("published_at") or ""):
        if release["draft"] or release["prerelease"]:
            continue
        assets = {a["name"]: a for a in release["assets"]}
        tag = release["tag_name"]
        if f"{tag}.json" not in assets or "SHA256SUMS" not in assets:
            continue
        meta = json.loads(fetch(assets[f"{tag}.json"]["browser_download_url"]))
        name, version = meta["name"], meta["version"]
        if f"{name}-{version}" != tag:
            sys.exit(f"{tag}: its metadata says {name} {version}")
        sums = {}
        for line in fetch(assets["SHA256SUMS"]["browser_download_url"]).decode().splitlines():
            digest, file = line.split("  ", 1)
            sums[file] = digest

        def asset(file):
            if file not in assets or file not in sums:
                sys.exit(f"{tag}: {file} is missing, or not in its SHA256SUMS")
            return {"file": file, "url": assets[file]["browser_download_url"], "sha256": sums[file], "size": assets[file]["size"]}

        platforms = {}
        for platform in PLATFORMS:
            extension = "zip" if platform == "windows-x64" else "tar.gz"
            if meta["compiled"]:
                platforms[platform] = asset(f"{name}-{platform}.{extension}")
            else:
                stem = f"{name}-GPL-any" if meta["kept_apart"] else f"{name}-any"
                platforms[platform] = asset(f"{stem}.{extension}")
        entry = {
            "license": meta["license"],
            "needs": meta["needs"],
            "windows_needs": meta["windows_needs"],
            "kept_apart": meta["kept_apart"],
            "platforms": platforms,
        }
        source = f"{tag}-source.tar.gz"
        if source in assets:
            entry["source"] = asset(source)
        # A library no longer in this repository has been dropped, and its old releases aren't listed. For the version its manifest
        # names, the manifest is the newest statement of what it needs and its license.
        if name not in manifests:
            print(f"leaving out {tag}: no such library here")
            continue
        fields = manifests[name]
        if fields.get("version") != version:
            gone = [needed for needed in meta["needs"] + meta["windows_needs"] if needed not in manifests]
            if gone:
                print(f"leaving out {tag}: it needs {', '.join(gone)}, no longer here")
                continue
        if fields.get("version") == version:
            # A list it no longer has means none: otherwise what was removed from it stays here.
            if "license" in fields:
                entry["license"] = fields["license"]
            for key in ("needs", "windows_needs"):
                entry[key] = fields.get(key, [])
        library = libraries.setdefault(name, {"latest": version, "versions": {}})
        library["latest"] = version  # releases are in publishing order
        library["versions"][version] = entry
    # Every library here must be in the index at the version its manifest names, or be explicitly left out.
    missing, wrong = [], []
    for name, fields in manifests.items():
        if name in excluded:
            libraries.pop(name, None)
        elif "version" not in fields:
            wrong.append(f"{name}: its jai-libs.toml has no version")
        elif fields["version"] not in libraries.get(name, {}).get("versions", {}):
            missing.append(f"{name}: version {fields['version']} isn't published")
    if wrong:
        sys.exit("\n  ".join(["These can't be in the index:"] + wrong))
    if missing and as_published:
        print("Not published yet:\n  " + "\n  ".join(missing))
    elif missing:
        print("Libraries missing from the index. Publish them, or add them to .github/index/excluded.txt:\n  " + "\n  ".join(missing))
        sys.exit(3)
    with open(output, "w") as f:
        json.dump({"schema": 1, "repository": repo, "libraries": libraries}, f, indent=1, sort_keys=True)
        f.write("\n")
    print(f"{len(libraries)} libraries, {sum(len(l['versions']) for l in libraries.values())} versions")


main()
