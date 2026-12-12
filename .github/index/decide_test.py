# Tries decide.py with made-up releases, in a folder of its own and with no network: python3 -I .github/index/decide_test.py
import hashlib, io, json, os, shutil, subprocess, sys, tarfile, tempfile, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))


def release(root, name, version, at, wrong_sum=False, needs=()):
    """A release of a library with nothing compiled, as publish-prebuilts makes it, with file:// for its URLs."""
    folder = f"{root}/releases/{name}-{version}"
    os.makedirs(folder)
    text = f"// {name} {version}\n".encode()
    with tarfile.open(f"{folder}/{name}-any.tar.gz", "w:gz") as t:
        info = tarfile.TarInfo(f"{name}/module.jai")
        info.size = len(text)
        t.addfile(info, io.BytesIO(text))
    with zipfile.ZipFile(f"{folder}/{name}-any.zip", "w") as z:
        z.writestr(f"{name}/module.jai", text)
    with open(f"{folder}/{name}-{version}.json", "w") as f:
        json.dump(dict(name=name, version=version, license="MIT", needs=list(needs), windows_needs=[], compiled=False, kept_apart=False), f)
    sums = ""
    for file in sorted(os.listdir(folder)):
        with open(f"{folder}/{file}", "rb") as f:
            sums += f"{'0' * 64 if wrong_sum and file.endswith('.zip') else hashlib.sha256(f.read()).hexdigest()}  {file}\n"
    with open(f"{folder}/SHA256SUMS", "w") as f:
        f.write(sums)
    assets = [dict(name=f, size=os.path.getsize(f"{folder}/{f}"), browser_download_url=f"file://{folder}/{f}") for f in sorted(os.listdir(folder))]
    return dict(tag_name=f"{name}-{version}", draft=False, prerelease=False, published_at=at, assets=assets)


def repository(root, manifests):
    for kind in ("bindings", "libs", "ports"):
        os.makedirs(f"{root}/repo/{kind}", exist_ok=True)
    for name, version in manifests.items():
        os.makedirs(f"{root}/repo/libs/{name}")
        with open(f"{root}/repo/libs/{name}/jai-libs.toml", "w") as f:
            f.write('license = "MIT"\n' + (f'version = "{version}"\n' if version else ""))


def run(root, kind, removed="", now=None, out="new.json"):
    output = f"{root}/output"
    open(output, "w").close()
    shutil.rmtree(f"{root}/{out}.packages", ignore_errors=True)   # from the run before, in this test's own folder
    env = dict(os.environ, PATH=f"{root}/bin:{os.environ['PATH']}", GITHUB_OUTPUT=output, INDEX_NOW=f"file://{now or root + '/now.json'}")
    r = subprocess.run([sys.executable, "-I", f"{HERE}/decide.py", "owner/repo", f"{root}/{out}", kind, removed], cwd=f"{root}/repo", env=env, capture_output=True, text=True)
    with open(output) as f:
        said = dict(line.strip().split("=") for line in f)
    return r.returncode, said.get("ready", "-") + " " + said.get("changed", "-") + " " + said.get("publish", "-"), r.stdout + r.stderr


BEFORE = {"midi": "1", "dsp": "1"}
NOTHING = "- - -"
CASES = [  # what, the manifests now, releases since, then for automatic, asked and trial: the exit code, and ready, changed, publish
    ("a new version is out", {"midi": "2", "dsp": "1"}, [("midi", "2")], (0, "true true true"), (0, "true true true"), (0, "true true false")),
    ("a new library", {**BEFORE, "font": "1"}, [("font", "1")], (0, "true true true"), (0, "true true true"), (0, "true true false")),
    ("nothing has changed", BEFORE, [], (0, "true false false"), (0, "true false false"), (0, "true false false")),
    ("a version isn't out yet", {"midi": "2", "dsp": "1"}, [], (0, "false false false"), (1, NOTHING), (0, "false false false")),
    ("one of two isn't out yet", {"midi": "2", "dsp": "2"}, [("midi", "2")], (0, "false false false"), (1, NOTHING), (0, "false false false")),
    ("a library was dropped", {"midi": "1"}, [], (1, NOTHING), (1, NOTHING), (0, "true true false")),
    ("a manifest has no version", {"midi": "", "dsp": "1"}, [], (1, NOTHING), (1, NOTHING), (1, NOTHING)),
    ("one has no version, and another isn't out", {"midi": "", "dsp": "2"}, [], (1, NOTHING), (1, NOTHING), (1, NOTHING)),
    ("a file isn't what its checksum says", {"midi": "2", "dsp": "1"}, [("midi", "2", True)], (1, NOTHING), (1, NOTHING), (1, NOTHING)),
]

wrong = count = 0


def check(what, got, want):
    global wrong, count
    count += 1
    if got[:2] != want:
        wrong += 1
        print(f"WRONG {what}: {got[0]}, {got[1]}, not {want}\n{got[2]}")


def prepare(root, manifests, since):
    """What was out before, as the index that's out, and then what came since."""
    os.makedirs(f"{root}/bin")
    with open(f"{root}/bin/gh", "w") as f:
        f.write(f'#!/bin/sh\nexec cat "{root}/list.json"\n')
    os.chmod(f"{root}/bin/gh", 0o755)
    repository(root, BEFORE)
    releases = [release(root, name, version, "2026-01-01T00:00:00Z") for name, version in BEFORE.items()]
    with open(f"{root}/list.json", "w") as f:
        json.dump([releases], f)
    env = dict(os.environ, PATH=f"{root}/bin:{os.environ['PATH']}")
    subprocess.run([sys.executable, "-I", f"{HERE}/make_index.py", "owner/repo", f"{root}/now.json"], cwd=f"{root}/repo", env=env, check=True, capture_output=True)
    for script, *args in (["verify_index.py", f"{root}/now.json", f"{root}/packages"], ["official.py", f"{root}/now.json", f"{root}/packages/code.json"]):
        subprocess.run([sys.executable, "-I", f"{HERE}/{script}", *args], check=True, capture_output=True)
    os.rename(f"{root}/repo", f"{root}/repo_before")
    repository(root, manifests)
    releases += [release(root, r[0], r[1], "2026-01-02T00:00:00Z", *r[2:]) for r in since]
    with open(f"{root}/list.json", "w") as f:
        json.dump([releases], f)


for what, manifests, since, *wants in CASES:
    with tempfile.TemporaryDirectory() as root:
        prepare(root, manifests, since)
        for kind, want in zip(("automatic", "asked", "trial"), wants):
            check(f"{what}, {kind}", run(root, kind), want)
        if what == "a library was dropped":
            check("it was meant", run(root, "asked", "dsp"), (0, "true true true"))
            check("another was meant", run(root, "asked", "midi"), (1, NOTHING))
        if what == "nothing has changed":
            with open(f"{root}/now.json") as f:
                before = json.load(f)
            before["libraries"]["midi"]["versions"]["1"]["official"] = {"standing": "partly", "platform": "linux-x64", "round": 12}
            with open(f"{root}/other.json", "w") as f:
                json.dump(before, f)
            check("only what's known with the official compiler has changed", run(root, "automatic", now=f"{root}/other.json"), (0, "true true true"))
        if what == "a new version is out":
            check("something is meant to be gone and isn't", run(root, "asked", "dsp"), (1, NOTHING))
            check("the index that's out can't be read", run(root, "automatic", now=f"{root}/nosuch"), (1, NOTHING))
            with open(f"{root}/bin/gh", "w") as f:
                f.write("#!/bin/sh\nexit 1\n")
            check("the releases can't be listed", run(root, "automatic"), (1, NOTHING))
            check("a kind that there isn't", run(root, "publish"), (1, NOTHING))
print(f"{count} cases, {wrong} wrong")
sys.exit(wrong > 0)
