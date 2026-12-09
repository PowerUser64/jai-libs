# Writes index.json: every published library version in this repository's releases, with each platform's URL, SHA-256 and size,
# and its license and what it needs. A release counts if it's published, not a prerelease, and holds <lib>-<version>.json and
# SHA256SUMS, which older releases don't: those are left out. Usage: make_index.py <owner/repo> <output file>
import json, os, re, subprocess, sys, urllib.request

PLATFORMS = ["linux-x64", "linux-arm64", "macos-arm64", "macos-x64", "windows-x64"]


def fetch(url):
    with urllib.request.urlopen(url, timeout=120) as response:
        return response.read()


def main():
    repo, output = sys.argv[1:3]
    pages = subprocess.run(["gh", "api", "--paginate", "--slurp", f"repos/{repo}/releases?per_page=100"], check=True, capture_output=True).stdout
    releases = [r for page in json.loads(pages) for r in page]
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
        # The newest statement of a library's license is its manifest here, if this is the version it names. A library with no
        # published version here has been dropped, and its old releases aren't listed.
        fields = {}
        for kind in ("bindings", "libs", "ports"):
            manifest = f"{kind}/{name}/jai-libs.toml"
            if os.path.exists(manifest):
                with open(manifest) as f:
                    fields = dict(re.findall(r'^(version|license) = "(.*)"$', f.read(), re.M))
        if "version" not in fields:
            continue
        if fields["version"] == version:
            entry["license"] = fields["license"]
        library = libraries.setdefault(name, {"latest": version, "versions": {}})
        library["latest"] = version  # releases are in publishing order
        library["versions"][version] = entry
    with open(output, "w") as f:
        json.dump({"schema": 1, "repository": repo, "libraries": libraries}, f, indent=1, sort_keys=True)
        f.write("\n")
    print(f"{len(libraries)} libraries, {sum(len(l['versions']) for l in libraries.values())} versions")


main()
