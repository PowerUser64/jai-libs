# Tries make_all.py, publish.py and notes.py with made-up packages and a pretend `gh`, whose releases are files in a temporary folder. No network: python3 -I .github/index/publish_test.py
import hashlib, io, json, os, subprocess, sys, tarfile, tempfile, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
PLATFORMS = ["linux-x64", "linux-arm64", "macos-arm64", "macos-x64", "windows-x64"]

# Releases are in state.json: {id: {tag_name, draft, body, latest, assets}}. FAIL names the call that fails: create, upload, download, publish, delete, notes. `damage` changes a file on its way up.
GH = r'''#!/usr/bin/env python3
import json, os, re, shutil, sys
root, fail, args = os.environ["GH_ROOT"], os.environ.get("FAIL", "").split(","), sys.argv[1:]
with open(f"{root}/state.json") as f:
    state = json.load(f)
def save():
    with open(f"{root}/state.json", "w") as f:
        json.dump(state, f)
def stop(what):
    if what in fail:
        print(f"pretend failure: {what}", file=sys.stderr)
        sys.exit(1)
def fields():
    found = {}
    for flag, value in zip(args, args[1:]):
        if flag in ("-f", "-F"):
            key, _, text = value.partition("=")
            found[key] = text == "true" if text in ("true", "false") else text
    return found
def latest():
    return next(r for r in state.values() if r["latest"])
def set_latest(release):
    for r in state.values():
        r["latest"] = r is release
    shutil.copy(f"{root}/files/{release['id']}/index.json", f"{root}/stable.json") if os.path.exists(f"{root}/files/{release['id']}/index.json") else open(f"{root}/stable.json", "w").close()
with open(f"{root}/log", "a") as f:
    f.write(" ".join(a.split("\n")[0][:80] for a in args) + "\n")
by_tag = lambda tag: next(r for r in state.values() if r["tag_name"] == tag)
if args[0] == "release":
    release = by_tag(args[2])
    folder = f"{root}/files/{release['id']}"
    if args[1] == "upload":
        files = args[3:args.index("-R")]
        os.makedirs(folder, exist_ok=True)
        for i, file in enumerate(files):
            if i == 2:
                stop("upload")
            shutil.copy(file, folder)
        if "damage" in fail:
            with open(f"{folder}/jai-libs-linux-x64.tar.gz", "ab") as f:
                f.write(b"x")
        if "lose" in fail:
            os.remove(f"{folder}/SHA256SUMS")
    elif args[1] == "download":
        stop("download")
        shutil.copytree(folder, args[args.index("-D") + 1])
    sys.exit()
path = next(a for a in args[1:] if a.startswith("repos/"))
method = args[args.index("-X") + 1] if "-X" in args else "GET"
number = re.search(r"/releases/(\d+)$", path)
if "/matching-refs/" in path:
    print("\n".join(f"refs/tags/{r['tag_name']}" for r in state.values() if not r["draft"] and r["tag_name"].startswith("index-")))
elif path.endswith("/git/trees") or path.endswith("/git/commits"):
    print("a" * 40)
elif path.endswith("/releases") and "draft=true" in args:
    stop("create")
    new = {"id": max(map(int, state)) + 1, "latest": False, **fields()}
    state[str(new["id"])] = new
    save()
    print(new["id"])
elif "releases?per_page" in path:
    print(json.dumps([list(state.values())]) if "--slurp" in args else "\n".join(r["tag_name"] for r in state.values()))
elif path.endswith("/releases/latest"):
    print(latest()["tag_name"] if "--jq" in args else json.dumps(latest()))
elif number and method == "GET":
    print(json.dumps(state[number[1]]))
elif number and method == "DELETE":
    stop("delete")
    if not state[number[1]]["draft"]:
        open(f"{root}/DELETED_A_PUBLISHED_RELEASE", "w").close()
    del state[number[1]]
    save()
elif number and method == "PATCH":
    release, new = state[number[1]], fields()
    if "body" in new:
        stop("notes")
        release["body"] = new["body"]
    else:
        stop("publish")
        release["draft"] = new["draft"]
    if new.get("make_latest", True):   # as GitHub has it: true if it isn't given
        set_latest(release)
    save()
    print("https://here")
else:
    sys.exit(f"the pretend gh doesn't know {args}")
'''

wrong = count = 0


def check(what, ok, more=""):
    global wrong, count
    count += 1
    if not ok:
        wrong += 1
        print(f"WRONG {what}\n{more}")


def sha(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def pack(path, files):
    if path.endswith(".zip"):
        with zipfile.ZipFile(path, "w") as z:
            for name, data in files.items():
                z.writestr(name, data)
        return
    with tarfile.open(path, "w:gz") as t:
        for name, data in files.items():
            info = tarfile.TarInfo(name)
            info.size = len(data)
            t.addfile(info, io.BytesIO(data))


def item(path):
    return {"file": os.path.basename(path), "url": f"https://here/{os.path.basename(path)}", "sha256": sha(path), "size": os.path.getsize(path)}


def packages(root, change=None):
    """zstd, with a library for each platform; soxr, which has a source archive; midi, with nothing compiled; and one that's kept apart."""
    folder = f"{root}/packages"
    os.makedirs(folder)
    libraries = {}
    for name, version, apart, compiled in (("zstd", "1", False, True), ("soxr", "2-1", False, True), ("midi", "3", False, False), ("gpl", "4", True, False)):
        entry = {"license": "MIT", "needs": [], "windows_needs": [], "kept_apart": apart, "platforms": {}, "official": {"standing": "works", "platform": "linux-x64", "round": 13} if name == "zstd" else {"standing": "unknown"}}
        for platform in PLATFORMS:
            path = f"{folder}/{name}-{platform if compiled else 'any'}.{'zip' if platform == 'windows-x64' else 'tar.gz'}"
            files = {f"{name}/module.jai": b"code", f"{name}/LICENSE": b"MIT", f"{name}/vendor/licenses/other.txt": b"BSD", f"{name}/PACKAGE.txt": b"text"}
            if compiled:
                files[f"{name}/lib/{platform}/lib{name}.a"] = os.urandom(200)
            if change:
                change(name, platform, files)
            if not os.path.exists(path):
                pack(path, files)
            entry["platforms"][platform] = item(path)
        if name == "soxr":
            pack(f"{folder}/soxr-2-1-source.tar.gz", {"soxr/source.c": b"int x;"})
            entry["source"] = item(f"{folder}/soxr-2-1-source.tar.gz")
        libraries[name] = {"latest": version, "versions": {version: entry}}
    with open(f"{root}/index.json", "w") as f:
        json.dump({"schema": 1, "repository": "owner/repo", "libraries": libraries}, f)
    return libraries


def run(root, script, *args, fail="", stable=""):
    env = dict(os.environ, PATH=f"{root}/bin:{os.environ['PATH']}", GH_ROOT=root, FAIL=fail, PUBLISH_WAIT="0", PUBLISH_STABLE=stable or f"file://{root}/stable.json", TMPDIR=root)
    r = subprocess.run([sys.executable, "-I", f"{HERE}/{script}", *args], env=env, capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def make(root, out="all"):
    return run(root, "make_all.py", f"{root}/index.json", f"{root}/packages", f"{root}/{out}")


def read(path):
    if path.endswith(".zip"):
        with zipfile.ZipFile(path) as z:
            return {n: z.read(n) for n in z.namelist()}
    with tarfile.open(path) as t:
        return {m.name: t.extractfile(m).read() for m in t.getmembers()}


# The archives.
with tempfile.TemporaryDirectory() as root:
    libraries = packages(root)
    code, said = make(root)
    check("the archives are made", code == 0, said)
    with open(f"{root}/all/all.json") as f:
        result = json.load(f)
    for platform in PLATFORMS:
        file = result["platforms"][platform]["file"]
        files = read(f"{root}/all/{platform}/{file}")
        wanted = {f"modules/{path}": data for name in ("zstd", "soxr", "midi") for path, data in read(f"{root}/packages/{libraries[name]['versions'][libraries[name]['latest']]['platforms'][platform]['file']}").items()}
        own = {f"modules/{name}" for name in ("README.md", "VERSIONS.md", "LICENSES.md")}
        check(f"{platform}: the packages' files, and three more", {k: v for k, v in files.items() if k not in own} == wanted and own <= set(files), sorted(files))
        check(f"{platform}: nothing that's kept apart", not any("modules/gpl/" in path for path in files))
        check(f"{platform}: the checksum and size", result["platforms"][platform] == {"file": file, "sha256": sha(f"{root}/all/{platform}/{file}"), "size": os.path.getsize(f"{root}/all/{platform}/{file}")})
        readme, versions, licenses = (files[f"modules/{name}.md"].decode() for name in ("README", "VERSIONS", "LICENSES"))
        check(f"{platform}: the README", "releases/tag/gpl-4" in readme and "3 libraries" in readme and "{platform}" not in readme and "```jai\n" in readme, readme)
        check(f"{platform}: the versions", "| zstd | 1 | works (round 13) |" in versions and "| soxr | 2-1 | unknown |" in versions, versions)
        check(f"{platform}: the licenses", "[LICENSE](zstd/LICENSE), [vendor/licenses/other.txt](zstd/vendor/licenses/other.txt)" in licenses and "soxr-2-1-source.tar.gz |" in licenses, licenses)
    check("the source archive", list(result["sources"]) == ["soxr"] and result["sources"]["soxr"]["sha256"] == sha(f"{root}/packages/soxr-2-1-source.tar.gz") == sha(f"{root}/all/sources/soxr-2-1-source.tar.gz"))
    make(root, "again")
    check("the same packages give the same archives", all(sha(f"{root}/all/{p}/{result['platforms'][p]['file']}") == sha(f"{root}/again/{p}/{result['platforms'][p]['file']}") for p in PLATFORMS))
    with open(f"{root}/packages/soxr-linux-x64.tar.gz", "ab") as f:
        f.write(b"x")
    code, said = make(root, "third")
    check("a package that isn't the index's is refused", code != 0 and "isn't what the index says" in said, said)


def refused(what, change, says):
    with tempfile.TemporaryDirectory() as root:
        packages(root, change)
        code, said = make(root)
        check(what, code != 0 and says in said, said)


refused("a file outside the library's folder is refused", lambda name, platform, files: files.update({"midi/module.jai": b"x"}) if name == "zstd" else None, "outside zstd/")
refused("one that climbs out is refused", lambda name, platform, files: files.update({f"{name}/../x": b"x"}), "outside")
refused("names that differ only in case are refused", lambda name, platform, files: files.update({f"{name}/License": b"x"}), "differ only in case")
refused("a library without a license text is refused", lambda name, platform, files: [files.pop(f"{name}/LICENSE"), files.pop(f"{name}/vendor/licenses/other.txt")], "has no license text")


# Publishing.
def github(root, drafts=()):
    os.makedirs(f"{root}/bin")
    with open(f"{root}/bin/gh", "w") as f:
        f.write(GH)
    os.chmod(f"{root}/bin/gh", 0o755)
    releases = [("zstd-1", False, "zstd 1."), ("soxr-2-1", False, "**Please update.**\r\n\r\nBy hand."), ("midi-3", False, ""), ("gpl-4", False, "gpl 4."), ("index-9", False, "old"), ("index-10", False, "old"), *((tag, True, "") for tag in drafts)]
    state = {str(i): {"id": i, "tag_name": tag, "draft": draft, "body": body, "latest": tag == "index-10"} for i, (tag, draft, body) in enumerate(releases, 1)}
    with open(f"{root}/state.json", "w") as f:
        json.dump(state, f)
    with open(f"{root}/stable.json", "w") as f:
        f.write("{}")
    return state


def state_of(root):
    with open(f"{root}/state.json") as f:
        return json.load(f)


def publish(root, fail="", stable=""):
    return run(root, "publish.py", "owner/repo", f"{root}/index.json", f"{root}/all", fail=fail, stable=stable)


with tempfile.TemporaryDirectory() as root:
    packages(root)
    make(root)
    before = github(root, drafts=["index-11"])
    code, said = publish(root)
    after = state_of(root)
    new = [r for r in after.values() if str(r["id"]) not in before]
    check("it's published, under a number that no draft has", code == 0 and len(new) == 1 and new[0]["tag_name"] == "index-12" and not new[0]["draft"] and new[0]["latest"], said)
    folder = f"{root}/files/{new[0]['id']}"
    files = sorted(os.listdir(folder))
    check("it has everything", files == sorted(["index.json", "SHA256SUMS", "soxr-2-1-source.tar.gz", *(f"jai-libs-{p}.{'zip' if p == 'windows-x64' else 'tar.gz'}" for p in PLATFORMS)]), files)
    with open(f"{folder}/SHA256SUMS") as f:
        sums = dict(reversed(line.strip().split("  ")) for line in f)
    check("SHA256SUMS is right, and has every other file", sums == {file: sha(f"{folder}/{file}") for file in files if file != "SHA256SUMS"}, sums)
    with open(f"{folder}/index.json") as f, open(f"{root}/index.json") as g:
        index, old = json.load(f), json.load(g)
    everything = index.pop("all")
    check("the index is the one that was checked, with `all`", index == old)
    items = [*everything["platforms"].values(), *everything["sources"].values()]
    check("`all` has the right URLs, checksums and sizes", len(items) == 6 and all(i == {"file": i["file"], "sha256": sums[i["file"]], "size": os.path.getsize(f"{folder}/{i['file']}"), "url": f"https://github.com/owner/repo/releases/download/index-12/{i['file']}"} for i in items), everything)
    with open(f"{root}/log") as f:
        log = f.read().split("\n")
    at = next(i for i, line in enumerate(log) if "PATCH" in line)
    check("nothing is uploaded after it's published", not any("upload" in line for line in log[at:]) and any("release download" in line for line in log[:at]), "\n".join(log))

for fail, says, left in (("create", "isn't published", 0), ("upload", "Its draft is deleted", 0), ("download", "Its draft is deleted", 0), ("damage", "isn't in the draft as it was uploaded", 0), ("lose", "the draft holds", 0),
                         ("upload,delete", "delete it by hand", 1), ("publish", "Look whether it's out", 1)):
    with tempfile.TemporaryDirectory() as root:
        packages(root)
        make(root)
        before = github(root)
        code, said = publish(root, fail)
        after = state_of(root)
        new = [r for r in after.values() if str(r["id"]) not in before]
        check(f"{fail} fails: nothing is published, and index-10 stays the latest", code != 0 and says in said and len(new) == left and all(r["draft"] for r in new) and {k: after.get(k) for k in before} == before
              and not os.path.exists(f"{root}/DELETED_A_PUBLISHED_RELEASE"), f"{said}\n{new}")

with tempfile.TemporaryDirectory() as root:
    packages(root)
    make(root)
    before = github(root)
    with open(f"{root}/all/windows-x64/jai-libs-windows-x64.zip", "ab") as f:
        f.write(b"x")
    code, said = publish(root)
    check("an archive that isn't the one that was checked: there's no draft", code != 0 and state_of(root) == before, said)
with tempfile.TemporaryDirectory() as root:
    packages(root)
    make(root)
    github(root)
    os.rename(f"{root}/stable.json", f"{root}/other.json")
    code, said = publish(root, stable=f"file://{root}/other.json")
    check("the stable URL serves another: it's published, and that's a failure", code != 0 and "Only the address is late" in said and any(r["tag_name"] == "index-11" and not r["draft"] for r in state_of(root).values()), said)

# The notes.
with tempfile.TemporaryDirectory() as root:
    libraries = packages(root)
    before = github(root)
    notes = lambda *more, fail="": run(root, "notes.py", "owner/repo", f"{root}/index.json", *more, fail=fail)
    code, said = notes("show")
    check("show changes nothing", code == 0 and "4 releases' notes would change" in said and state_of(root) == before, said)
    code, said = notes()
    after = {r["tag_name"]: r for r in state_of(root).values()}
    check("each release gets its line", code == 0 and all(after[tag]["body"].count("**Official compiler:** ") == 1 for tag in ("zstd-1", "soxr-2-1", "midi-3", "gpl-4")) and "4 releases' notes changed" in said, said)
    check("the index stays the latest, and its notes as they are", after["index-10"]["latest"] and after["index-10"]["body"] == "old")
    check("what was written by hand stays", after["soxr-2-1"]["body"].startswith("**Please update.**\n\nBy hand.\n\n**Official compiler:** unknown."), after["soxr-2-1"]["body"])
    check("a version that works says so", "this version works on Linux x64" in after["zstd-1"]["body"] and "(round 13)" in after["zstd-1"]["body"])
    code, said = notes()
    check("the second time there's nothing to change", code == 0 and "0 releases' notes changed" in said, said)
    libraries["soxr"]["versions"]["2-1"]["official"] = {"standing": "partly", "platform": "linux-x64", "round": 19, "problems": ["no linking"]}
    with open(f"{root}/index.json", "w") as f:
        json.dump({"libraries": libraries}, f)
    code, said = notes()
    body = next(r for r in state_of(root).values() if r["tag_name"] == "soxr-2-1")["body"]
    check("a later round changes the line, and only it", code == 0 and "1 releases' notes changed" in said and body.startswith("**Please update.**\n\nBy hand.\n\n**Official compiler:** this version works in part on Linux x64 (round 19). Known problems: no linking.") and body.count("**Official compiler:** ") == 1, body)
    libraries["soxr"]["versions"]["2-1"]["official"] = {"standing": "unknown"}
    with open(f"{root}/index.json", "w") as f:
        json.dump({"libraries": libraries}, f)
    code, said = notes(fail="notes")
    check("a failure is a failure", code != 0, said)

print(f"{count} cases, {wrong} wrong")
sys.exit(wrong > 0)
