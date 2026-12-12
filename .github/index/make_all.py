# Makes one archive for each platform with the latest version of every library: jai-libs-<platform>.tar.gz, or .zip for Windows. Each holds one folder, `modules`.
# Nothing is built. The files are those of the published packages, which verify_index.py downloaded and checked, byte for byte. The same packages give the same archives.
# The library that's kept apart for its license (the GPL port) isn't in it, and its README says where it is. With WITH_GPL = True below, it's in a folder of its own, `modules-gpl`, beside
# `modules`, so that no program gets it without naming that folder. The download's own texts and the test know both. Two pages say
# that it isn't in the download, and have to change with that line: README.md under "Packages", and step 5 in section 8 of docs/MAKING_BINDINGS.md.
#     make_all.py <index.json> <the folder from verify_index.py> <new folder>
# The new folder gets <platform>/<archive>, sources/ with the source archives of the libraries that have one, and all.json with the checksums and sizes, for publish.py.
import concurrent.futures, gzip, hashlib, io, json, os, shutil, sys, tarfile, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
PLATFORMS = ["linux-x64", "linux-arm64", "macos-arm64", "macos-x64", "windows-x64"]
WITH_GPL = False
if os.environ.get("TEST_WITH_GPL"):   # only publish_test.py sets it, as it tries both
    WITH_GPL = os.environ["TEST_WITH_GPL"] == "yes"
LIMIT = 2**31 - 1   # GitHub takes files under 2 GiB
DATE = (2020, 1, 1, 0, 0, 0)   # any, but always the same. Zip files can't have one before 1980
SECONDS = 1577836800           # the same date
STANDINGS = {"works": "works", "partly": "works in part", "not": "doesn't work", "unknown": "unknown"}
LINKERS = {"linux": "`cc`", "macos": "the Xcode Command Line Tools", "windows": "the Visual Studio Build Tools"}


def read_package(path):
    """The files of a package by their names, which begin with the library's."""
    with open(path, "rb") as f:
        data = f.read()
    if path.endswith(".zip"):
        with zipfile.ZipFile(io.BytesIO(data)) as z:
            return {name: z.read(name) for name in z.namelist() if not name.endswith("/")}
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as t:
        odd = [m.name for m in t.getmembers() if not m.isfile() and not m.isdir()]
        if odd:
            sys.exit(f"{path} has links or other things: {odd}")
        return {m.name: t.extractfile(m).read() for m in t.getmembers() if m.isfile()}


def license_texts(name, files):
    def is_text(path):
        parts = path.split("/")
        return "licenses" in parts[:-1] or any(word in parts[-1].upper() for word in ("LICENSE", "COPYING", "NOTICE", "COPYRIGHT"))
    return sorted(path for path in files if path.startswith(f"{name}/") and "examples" not in path.split("/") and not path.endswith(".jai") and is_text(path))


GPL = "staffpad-timestretch is under the GPL. A program that uses it has to follow the GPL as a whole."
GPL_OUT = "**Not in here:** " + GPL + " Get it from [its release]({url})."
GPL_IN = "**In a folder of its own:** " + GPL + " So it's in `modules-gpl`, beside this folder, where no program finds it by itself. To use it, add `-import_dir modules-gpl`."


def texts(platform, latest, versions, files, apart):
    windows = platform == "windows-x64"
    with open(os.path.join(HERE, "README_all.md"), encoding="utf-8") as f:
        readme = f.read()
    values = {
        "platform": platform,
        "count": str(sum(not entry["kept_apart"] for entry in latest.values())),
        "linker": LINKERS[platform.split("-")[0]],
        "commands": "jaic main.jai -exe main.exe\n.\\main.exe" if windows else "jaic main.jai -exe main && ./main",
        "windows_note": " On Windows, sherpa-onnx also needs onnxruntime, which is in this folder: see its README." if windows else "",
        "gpl": GPL_IN if WITH_GPL else GPL_OUT.format(url=f"https://github.com/PowerUser64/jai-libs/releases/tag/{apart[0]}"),
    }
    for key, value in values.items():
        if f"{{{key}}}" not in readme:
            sys.exit(f"README_all.md has no {{{key}}}")
        readme = readme.replace(f"{{{key}}}", value)
    table = "# Versions\n\n\"Official compiler\" is for Linux x64, and for exactly this version: its code and its compiled files.\n\n"
    table += "- **works:** what was tried of its tests and examples had no failure. Some can have been skipped, and what needs a device or a large model may not have run.\n"
    table += "- **works in part:** some of it ran, and something is missing, failed or was never tried.\n- **doesn't work:** it can't be imported, or most of it doesn't compile.\n"
    table += "- **unknown:** there's no result that counts for exactly this version. An older result, or one of the library with other code, doesn't count, and neither does one if a library that it needs isn't known to work.\n\n"
    table += "What ran for each library, and newer results, are in [OFFICIAL_STATUS.md](https://github.com/PowerUser64/jai-libs/blob/trunk/docs/OFFICIAL_STATUS.md), which is about the newest code.\n\n"
    table += "| Library | Version | Official compiler | Package | SHA-256 of the package |\n|---|---|---|---|---|\n"
    licenses = "# Licenses\n\nWhat each library states, and the texts in this folder. Its README has the details.\n\n| Library | License | Texts | Source, in the same release as this download |\n|---|---|---|---|\n"
    for name, entry in sorted(latest.items()):
        item = entry["platforms"][platform]
        official = entry["official"]
        says = STANDINGS[official["standing"]] + (f" (round {official['round']})" if "round" in official else "")
        table += f"| {name} | {versions[name]} | {says} | [{item['file']}]({item['url']}) | `{item['sha256']}` |\n"
        found = license_texts(name, files)
        if not found:
            sys.exit(f"{name} {versions[name]} has no license text for {platform}")
        source = entry.get("source", {}).get("file", "")
        links = ", ".join("[" + path.split("/", 1)[1] + "](" + ("../modules-gpl/" if entry["kept_apart"] else "") + path + ")" for path in found)
        licenses += f"| {name} | {entry['license']} | {links} | {source} |\n"
    return {"README.md": readme.encode(), "VERSIONS.md": table.encode(), "LICENSES.md": licenses.encode()}


def write(path, files):
    if path.endswith(".zip"):
        with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
            for name in sorted(files):
                info = zipfile.ZipInfo(name, DATE)
                info.compress_type, info.external_attr, info.create_system = zipfile.ZIP_DEFLATED, 0o100644 << 16, 3
                z.writestr(info, files[name])
        return
    with open(path, "wb") as f, gzip.GzipFile("", "wb", compresslevel=6, fileobj=f, mtime=0) as g, tarfile.open(fileobj=g, mode="w", format=tarfile.PAX_FORMAT) as t:
        for name in sorted(files):
            info = tarfile.TarInfo(name)
            info.size, info.mode, info.mtime = len(files[name]), 0o644, SECONDS
            t.addfile(info, io.BytesIO(files[name]))


def describe(path):
    size = os.path.getsize(path)
    if size > LIMIT:
        sys.exit(f"{path} is {size} bytes, and GitHub takes less than 2 GiB")
    with open(path, "rb") as f:
        return {"file": os.path.basename(path), "sha256": hashlib.file_digest(f, "sha256").hexdigest(), "size": size}


def make(platform, libraries, packages, out):
    latest, versions, apart = {}, {}, []
    for name, library in sorted(libraries.items()):
        entry = library["versions"][library["latest"]]
        if entry["kept_apart"]:
            apart.append(f"{name}-{library['latest']}")
        if WITH_GPL or not entry["kept_apart"]:
            latest[name], versions[name] = entry, library["latest"]
    if len(apart) != 1:
        sys.exit(f"README_all.md is about one library that's kept apart, and there are {len(apart)}: {apart}")
    files = {}
    for name, entry in latest.items():
        item = entry["platforms"][platform]
        path = os.path.join(packages, item["file"])
        with open(path, "rb") as f:
            if hashlib.file_digest(f, "sha256").hexdigest() != item["sha256"]:
                sys.exit(f"{path} isn't what the index says")
        for path, data in read_package(path).items():
            if path.split("/")[0] != name or ".." in path.split("/") or "\\" in path:
                sys.exit(f"{item['file']} has {path}, outside {name}/")
            files[path] = data
    files.update(texts(platform, latest, versions, files, apart))
    files = {("modules-gpl/" if path.split("/")[0] in latest and latest[path.split("/")[0]]["kept_apart"] else "modules/") + path: data for path, data in files.items()}
    lower = {}
    for path in files:   # macOS and Windows take these for one file
        if lower.setdefault(path.lower(), path) != path:
            sys.exit(f"{path} and {lower[path.lower()]} differ only in case")
    os.makedirs(os.path.join(out, platform))
    archive = os.path.join(out, platform, f"jai-libs-{platform}." + ("zip" if platform == "windows-x64" else "tar.gz"))
    write(archive, files)
    if read_package(archive) != files:
        sys.exit(f"{archive} doesn't hold what was put into it")
    return platform, describe(archive), len(files)


def main():
    if len(sys.argv) != 4:
        sys.exit("usage: make_all.py <index.json> <packages> <new folder>")
    index, packages, out = sys.argv[1:4]
    with open(index) as f:
        libraries = json.load(f)["libraries"]
    os.makedirs(os.path.join(out, "sources"))
    result = {"platforms": {}, "sources": {}}
    # Two at a time: each has its files in memory, which for Windows are more than 1 GB.
    with concurrent.futures.ProcessPoolExecutor(2) as pool:
        for platform, item, count in pool.map(make, PLATFORMS, *([x] * len(PLATFORMS) for x in (libraries, packages, out))):
            result["platforms"][platform] = item
            print(f"{item['file']}: {count} files, {item['size'] / 1e6:.0f} MB")
    for name, library in sorted(libraries.items()):
        entry = library["versions"][library["latest"]]
        if "source" in entry and (WITH_GPL or not entry["kept_apart"]):
            path = os.path.join(out, "sources", entry["source"]["file"])
            shutil.copyfile(os.path.join(packages, entry["source"]["file"]), path)
            result["sources"][name] = describe(path)
            if result["sources"][name]["sha256"] != entry["source"]["sha256"]:
                sys.exit(f"{path} isn't what the index says")
    print(f"{len(result['sources'])} source archives, {sum(s['size'] for s in result['sources'].values()) / 1e6:.0f} MB")
    with open(os.path.join(out, "all.json"), "w") as f:
        json.dump(result, f, indent=1, sort_keys=True)
        f.write("\n")


if __name__ == "__main__":
    main()
