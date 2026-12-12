"""Builds libraries' archives from source with the old build and with build_new.jai, and compares what comes out. It goes when the old build does.

    python3 -I tests/source/compare.py <output folder, not there yet> <library>... [jobs=<n>] [before=<commit>]

It wants a checkout that nothing else uses: it deletes these libraries' lib/ and .build/, but for what was downloaded. For each library it runs

    jaic tools/build_libs.jai -interp -- force       and tools/make_shared.jai, if the library publishes a shared library for this platform and zig is here
    jaic build_new.jai - libs <library> force        and build_new.jai - shared <library>

The same files must come out, and the same bytes in them. Where the bytes differ, the old build runs again: if it gives the first bytes again, the difference is the new build's, and an error. If it
doesn't, what it can't help changing is left out of the comparison, and it's said what: the times in an archive and, on Windows, in an object. Then every member must have the same name, place and bytes.

On Windows an object can also hold the folder that it was made in, and MSVC has no flag against that. If a member differs where two old builds agree, the old build runs once more, in a copy of the
repository in a folder whose path is as long as that of the new build's copy. With the one random name in the path made the same in both, and MSVC's hash of the path in names without a namespace (A0x and
8 digits), every member must have the same bytes as that one's: SAME BUT FOR THE FOLDER.

If even that differs between two old builds, members' names and the symbols that each defines and wants must be the same, and it says SYMBOLS ONLY.

With before=<commit>, the old build runs first with every library's tools/ and the repository's as they were at that commit, and must give what it gives now.

It also fails if the new build changed a file that's in git, which the old one didn't.
"""
import hashlib, platform, re, shutil, subprocess, sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent.parent
WINDOWS = sys.platform == "win32"
ARM = platform.machine().lower() in ("arm64", "aarch64")
HOST = "windows-x64" if WINDOWS else ("macos" if sys.platform == "darwin" else "linux") + ("-arm64" if ARM else "-x64")
out = Path(sys.argv[1]).resolve()
options = [a for a in sys.argv[2:] if "=" in a and not a.startswith("before=")]
earlier = next((a[7:] for a in sys.argv[2:] if a.startswith("before=")), None)
names = [a for a in sys.argv[2:] if "=" not in a]
failed = []

def run(log, *command, cwd=REPO):
    print("$", *command, flush=True)
    with open(out / log, "a", encoding="utf-8") as f:
        done = subprocess.run(command, cwd=cwd, stdout=f, stderr=subprocess.STDOUT)
    if done.returncode:
        print("".join((out / log).read_text(encoding="utf-8", errors="replace").splitlines(keepends=True)[-60:]))
    return done.returncode == 0

def fresh(folder):
    """No archive, and nothing compiled or unpacked. What was downloaded stays, so that both builds get the same without asking twice."""
    shutil.rmtree(folder / "lib", ignore_errors=True)
    build = folder / ".build"
    if build.is_dir():
        for p in build.iterdir():
            if p.is_dir() and p.name != "downloads": shutil.rmtree(p)

def seed(folder):
    """What the old build downloaded, for the new one, which looks in .build/downloads."""
    for p in (folder / ".build").iterdir() if (folder / ".build").is_dir() else []:
        if p.is_file() and re.search(r"\.(zip|tar\.\w+|tgz|h)$", p.name):
            (folder / ".build" / "downloads").mkdir(exist_ok=True)
            target = folder / ".build" / "downloads" / p.name
            if not target.exists(): shutil.copyfile(p, target)

def wants_shared(folder):
    text = (folder / "jai-libs.toml").read_text(encoding="utf-8")
    return bool(re.search(rf'(?m)^shared *=.*"{HOST}"', text)) and bool(shutil.which("zig"))

def build(which, name, folder, shared):
    fresh(folder)
    log = f"{name}-{which}.log"
    if which.startswith("old"):
        ok = run(log, "jaic", "tools/build_libs.jai", "-interp", "--", "force", *options, cwd=folder)
        if ok and shared: ok = run(log, "jaic", "tools/make_shared.jai", "-interp", cwd=folder)
    else:
        seed(folder)
        ok = run(log, "jaic", "build_new.jai", "-", "libs", name, "force", *options)
        if ok and shared: ok = run(log, "jaic", "build_new.jai", "-", "shared", name)
    if not ok: return None
    kept = out / f"{name}-{which}"
    shutil.copytree(folder / "lib" / HOST, kept)
    return {p.relative_to(kept).as_posix(): p.read_bytes() for p in sorted(kept.rglob("*")) if p.is_file()}

def members(data):
    """(name, bytes) of each member of an archive, in order. The lists of symbols and of long names are members too."""
    assert data[:8] == b"!<arch>\n", "not an archive"
    at, found, long_names = 8, [], b""
    while at < len(data):
        header = data[at:at + 60]; size = int(header[48:58]); body = data[at + 60:at + 60 + size]; name = header[:16].decode().rstrip()
        assert header[58:60] == b"`\n" and len(body) == size, "a broken archive"
        if name == "//": long_names = body
        elif re.fullmatch(r"/\d+", name):
            start = int(name[1:]); name = re.split(rb"/\n|\0|\n", long_names[start:], maxsplit=1)[0].decode()
        elif name.startswith("#1/"): n = int(name[3:]); name, body = body[:n].rstrip(b"\0").decode(), body[n:]
        found.append((name.rstrip("/") or name, body)); at += 60 + size + (size & 1)
    return found

def timeless(name, body):
    # Machine 0x8664, sections, then the time.
    if body[:2] == b"\x64\x86" and WINDOWS: return body[:4] + b"\0\0\0\0" + body[8:]
    if body[:4] == b"\0\0\xff\xff" and WINDOWS: return body[:8] + b"\0\0\0\0" + body[12:]
    return body

def describe(data):
    return [(n, hashlib.sha256(timeless(n, b)).hexdigest()) for n, b in members(data)]

def moved(name, folder):
    """The old build in a copy of the repository, in a folder with a path as long as the new build's. build_new.jai clears it, as a run that was stopped."""
    top = folder / ".build" / ("r-" + "0" * 16) / "s1"
    for f in subprocess.run(["git", "ls-files", "-z"], cwd=REPO, capture_output=True, check=True).stdout.decode().split("\0"):
        if f and (REPO / f).is_file(): (top / f).parent.mkdir(parents=True, exist_ok=True); shutil.copyfile(REPO / f, top / f)
    for lib in REPO.glob("bindings/*/lib"):
        if lib.parent != folder: shutil.copytree(lib, top / lib.relative_to(REPO), dirs_exist_ok=True)
    there = top / "bindings" / name
    (there / ".build").mkdir(exist_ok=True)
    for p in (folder / ".build").iterdir():
        if p.is_file() and p.name != "run.lock": shutil.copyfile(p, there / ".build" / p.name)
    if not run(f"{name}-old-moved.log", "jaic", "tools/build_libs.jai", "-interp", "--", "force", *options, cwd=there): return None
    found = {p.relative_to(there / "lib" / HOST).as_posix(): p.read_bytes() for p in (there / "lib" / HOST).rglob("*") if p.is_file()}
    shutil.rmtree(top.parent)
    return found

def plain_place(body): return re.sub(rb"A0x[0-9a-f]{8}", b"A0x", re.sub(rb"r-[0-9a-f]{16}", b"r-", body))

def placeless(data):
    """As describe, without what differs between two folders with paths of the same length."""
    return [(plain_place(n.encode()).decode(), hashlib.sha256(plain_place(timeless(n, b))).hexdigest()) for n, b in members(data)]

def show_first_difference(a, b, name):
    """For someone who has only the log."""
    x, y = ([plain_place(timeless(n, d)) for n, d in members(data) if plain_place(n.encode()).decode() == name][0] for data in (a, b))
    places = [i for i in range(min(len(x), len(y))) if x[i] != y[i]]
    print(f"{name}: {len(x)} and {len(y)} bytes, {len(places)} of them different. The first, at {places[:8]}:")
    for i in places[:1]: print("  new", x[max(0, i - 100):i + 100], "\n  old", y[max(0, i - 100):i + 100])

def symbols(path):
    tool = ["dumpbin", "/nologo", "/symbols", str(path)] if WINDOWS else ["nm", "-A", str(path)]
    text = subprocess.run(tool, capture_output=True, check=True).stdout.decode(errors="replace")
    if WINDOWS: return sorted(re.sub(r"^\w+ \w+ ", "", l) for l in text.splitlines() if "External" in l)
    return sorted(re.sub(r"^.*?\.a:", "", re.sub(r"\b[0-9a-f]{16}\b", "", l)) for l in text.splitlines())

def compare(name, folder):
    shared = wants_shared(folder)
    if earlier:
        scripts = [str(p.relative_to(REPO).as_posix()) for p in REPO.glob("bindings/*/tools")] + ["tools"]
        subprocess.run(["git", "checkout", "-q", earlier, "--", *scripts], cwd=REPO, check=True)
        try: first = build("old-before", name, folder, shared)
        finally: subprocess.run(["git", "checkout", "-q", "HEAD", "--", *scripts], cwd=REPO, check=True)
        if first is None: return f"the old build failed, with the scripts of {earlier}"
    old = build("old", name, folder, shared)
    if old is None: return "the old build failed"
    if earlier:
        what = lambda files: {f: describe(b) if WINDOWS and f.endswith(".lib") else b for f, b in files.items()}
        if what(first) != what(old): return f"the old build gives something else than with the scripts of {earlier}"
        print(f"SAME AS BEFORE {name}: the old build, with its scripts now and at {earlier}" + (", but for times" if WINDOWS else ""))
    after_old = subprocess.run(["git", "diff"], cwd=REPO, capture_output=True, check=True).stdout
    new = build("new", name, folder, shared)
    if new is None: return "the new build failed, and the old one didn't"
    if subprocess.run(["git", "diff"], cwd=REPO, capture_output=True, check=True).stdout != after_old: return "the new build left other changes in files that are in git than the old one"
    if old.keys() != new.keys(): return f"other files: the old build's are {sorted(old)}, and the new one's {sorted(new)}"
    different = [f for f in old if old[f] != new[f]]
    if not different: print(f"SAME {name}: {', '.join(f'{f} ({len(b)} bytes)' for f, b in old.items())}"); return None
    again = build("old-again", name, folder, shared)
    if again is None: return "the old build failed the second time"
    for f in different:
        if old[f] == again[f]: return f"{f}: the old build gives the same bytes twice, and the new one others"
        if not f.endswith((".a", ".lib")): return f"{f}: differs, and from one old build to the next too. Look at it"
        a, b, c = describe(old[f]), describe(new[f]), describe(again[f])
        same_names = [n for n, _ in a] == [n for n, _ in b]
        if not same_names and not WINDOWS: return f"{f}: other members, or in another order"
        if a == b: print(f"SAME BUT FOR TIMES {name}: {f}, {len(a)} members"); continue
        theirs = [n for (n, x), (_, y) in zip(a, c) if x != y]
        ours = [n for (n, x), (_, y) in zip(a, b) if x != y]
        if WINDOWS and (not same_names or set(ours) - set(theirs)):
            there = moved(name, folder)
            if there is None: return "the old build failed in another folder"
            x, y = placeless(new[f]), placeless(there[f])
            if x == y: print(f"SAME BUT FOR THE FOLDER {name}: {f}, {len(x)} members. {len(ours)} hold the folder they were made in, such as {ours[:3]}"); continue
            if [n for n, _ in x] != [n for n, _ in y]: return f"{f}: other members, or in another order, than the old build's in a folder with a path as long"
            show_first_difference(new[f], there[f], [n for (n, p), (_, q) in zip(x, y) if p != q][0])
            return f"{f}: members that differ from the old build's in a folder with a path as long: {[n for (n, p), (_, q) in zip(x, y) if p != q][:20]}"
        if set(ours) - set(theirs): return f"{f}: members that two old builds have the same, and the new one doesn't: {sorted(set(ours) - set(theirs))[:20]}"
        if symbols(out / f"{name}-old" / f) != symbols(out / f"{name}-new" / f): return f"{f}: other symbols"
        print(f"SYMBOLS ONLY {name}: {f}: {len(a)} members with the same names and symbols. Two old builds differ in {len(theirs)} of them, such as {theirs[:3]}, and old and new in {len(ours)}")
    return None

out.mkdir()
for name in names:
    problem = compare(name, REPO / "bindings" / name)
    if problem: failed.append(name); print(f"FAIL {name}: {problem}", flush=True)
print(f"DONE source: {len(names)} compared on {HOST}, {len(failed)} wrong")
sys.exit(1 if failed or not names else 0)
