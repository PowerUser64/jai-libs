"""Builds libraries' archives from source with the old build and with build_new.jai, and compares what comes out. It goes when the old build does.

    python3 -I tests/source/compare.py <output folder, not there yet> <library>... [jobs=<n>] [before=<commit>]

It wants a checkout that nothing else uses, on Windows in a folder with a path of 6 letters at most, such as D:/s (see ROOT_LETTERS): it deletes these libraries' lib/ and .build/, but for what was downloaded. For each library it runs

    jaic tools/build_libs.jai -interp -- force       and tools/make_shared.jai, if the library publishes a shared library for this platform and zig is here
    jaic build_new.jai - libs <library> force        and build_new.jai - shared <library>

The same files must come out, and the same bytes in them. Where the bytes differ, the old build runs again: if it gives the first bytes again, the difference is the new build's, and an error. If it
doesn't, what it can't help changing is left out of the comparison, and it's said what: the times in an archive and, on Windows, in an object. Then every member must have the same name, place and bytes.

On Windows an object can also hold the folder that it was made in, and MSVC has no documented flag against that. If a member differs where two old builds agree, the old build runs once more, in a copy
of the repository in a folder whose path is as long as that of the new build's copy. Then
  - every member that differs between old and new must differ between the old build in its two folders too;
  - against that second one, the members must have the same names and order. With the one random name in the path, and the hashes of it that MSVC and CMake put into names, made the same in both, they have the same bytes (SAME BUT FOR THE FOLDER), or the
    same symbols and sections, but for debug information, and checksums and hashes of what holds the path (SAME BUT FOR DEBUG INFORMATION AND PATHS). A byte of code that's changed must be noticed.

If even that differs between two old builds, members' names and the symbols that each defines and wants must be the same, and it says SYMBOLS ONLY.

With before=<commit>, the old build runs first with every library's tools/ and the repository's as they were at that commit, and must give what it gives now.

It also fails if the new build changed a file that's in git, which the old one didn't.
"""
import hashlib, platform, re, shutil, struct, subprocess, sys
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

# On Windows. With more letters, the old build can't write llama's longest path in the folder that it's compared in, as it stops at 259.
ROOT_LETTERS = 6
if WINDOWS and len(str(REPO)) > ROOT_LETTERS: sys.exit(f"{REPO} has {len(str(REPO))} letters, and this needs a folder with {ROOT_LETTERS} at most, such as D:/s: see ROOT_LETTERS")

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

def plain_place(body):
    """Without the random name in the new build's path, and what's a hash of a path with it: MSVC's of a file for names without a namespace, and CMake's in place of the beginning of an object's long path."""
    body = re.sub(rb"r-[0-9a-f]{16}", b"r-", body)
    return re.sub(rb"(\.dir[\\/])[0-9a-f]{32}(?=[\\/])", rb"\1", re.sub(rb"A0x[0-9a-f]{8}", b"A0x", body))

def coff(body):
    """(sections, symbols) of a COFF object, in order, or None for another member. A section is (name, flags, bytes, relocations), and a symbol (name, value, section, type, class, what follows it)."""
    if body[:2] == b"\x64\x86": big, count, at, symbols_at, symbol_count = False, *struct.unpack_from("<H", body, 2), 20 + struct.unpack_from("<H", body, 16)[0], *struct.unpack_from("<II", body, 8)
    elif body[:4] == b"\0\0\xff\xff" and struct.unpack_from("<H", body, 4)[0] >= 2: big, at, count, symbols_at, symbol_count = True, 56, *struct.unpack_from("<I", body, 44), *struct.unpack_from("<II", body, 48)
    else: return None
    size = 20 if big else 18
    text_at = symbols_at + size * symbol_count
    def text(offset): return body[text_at + offset:body.index(b"\0", text_at + offset)]
    def name_of(raw): return text(struct.unpack_from("<I", raw, 4)[0]) if raw[:4] == b"\0\0\0\0" else raw.rstrip(b"\0")
    sections = []
    for i in range(count):
        h = body[at + 40 * i:at + 40 * i + 40]
        name = h[:8].rstrip(b"\0")
        if name[:1] == b"/" and name[1:].isdigit(): name = text(int(name[1:]))
        length, data_at, relocations_at, relocations, flags = *struct.unpack_from("<III", h, 16), struct.unpack_from("<H", h, 32)[0], struct.unpack_from("<I", h, 36)[0]
        if flags & 0x01000000: relocations = struct.unpack_from("<I", body, relocations_at)[0]     # more than 16 bits hold
        sections.append((name, flags, body[data_at:data_at + length] if data_at else b"", body[relocations_at:relocations_at + 10 * relocations]))
    symbols, i = [], 0
    while i < symbol_count:
        s = body[symbols_at + size * i:symbols_at + size * (i + 1)]
        value, section, kind, storage, more = struct.unpack_from("<IiHBB" if big else "<IhHBB", s, 8)
        after = body[symbols_at + size * (i + 1):symbols_at + size * (i + 1 + more)]
        symbols.append((name_of(s[:8]), value, section, kind, storage, after)); i += 1 + more
    return sections, symbols

def is_debug(section): return section[0].startswith(b".debug$")

def without_hash(name):
    """The symbol of a string constant has a hash of the string in its name, and the string's first 32 letters, with escapes. Those can end in the random name of the new build's folder."""
    if not name.startswith(b"??_C@_"): return name
    return re.sub(rb"(\?4build\?2r\?9)[0-9a-f]{1,16}(?=\?|@)", rb"\1", re.sub(rb"^(\?\?_C@_[01][0-9A-P]+?@)[A-P]+@", rb"\1@", name))

def index_names(body):
    """The names in an archive's index. It has two, and the second is sorted, so a hash in a name decides where that is. Where the members are in the file follows from the members."""
    count = struct.unpack_from(">I", body)[0]
    if 4 + 4 * count <= len(body) and body.count(b"\0", 4 + 4 * count) >= count: names = body[4 + 4 * count:]
    else:
        files = struct.unpack_from("<I", body)[0]; count = struct.unpack_from("<I", body, 4 + 4 * files)[0]; names = body[8 + 4 * files + 2 * count:]
    return sorted(without_hash(plain_place(n)) for n in names.split(b"\0")[:count])

def without_debug_and_paths(body):
    """A COFF object without debug information, and with the random name of its folder taken out. A section's symbol has a checksum of it, .chks64 has a hash of it, and a
    string's symbol has a hash in its name. Those are taken out only where
    the section is for debugging or holds that name."""
    parsed = coff(body)
    if not parsed: return plain_place(body)
    sections, symbols = parsed
    touched = {i + 1 for i, s in enumerate(sections) if is_debug(s) or plain_place(s[2]) != s[2]}
    # MSVC's .chks64 has 8 bytes for each section, a hash of it.
    tables = {i + 1 for i, s in enumerate(sections) if s[0] == b".chks64"}
    def hashes(data): return b"".join(b"\0" * 8 if k // 8 + 1 in touched else data[k:k + 8] for k in range(0, len(data), 8))
    sections = [(n, f, hashes(d) if n == b".chks64" else d, r) for n, f, d, r in sections]
    kept = []
    for name, value, section, kind, storage, after in symbols:
        if storage == 3 and after and value == 0 and section in touched | tables: after = after[:8] + b"\0\0\0\0" + after[12:]
        if section in touched and is_debug(sections[section - 1]): after = b""
        if section in touched: name = without_hash(name)
        kept.append((plain_place(name), value, section, kind, storage, after))
    return [(n, f, b"" if n.startswith(b".debug$") else plain_place(d), b"" if n.startswith(b".debug$") else r) for n, f, d, r in sections], kept

def flipped(body):
    """With one byte of code changed, or None for a member without code."""
    parsed = coff(body)
    code = next((s[2] for s in (parsed[0] if parsed else []) if s[0].startswith(b".text") and len(s[2]) > 16), None)
    if not code: return None
    at = body.index(code); return body[:at] + bytes([body[at] ^ 1]) + body[at + 1:]

def first_difference(p, q):
    """Between two results of without_debug_and_paths, for someone who has only the log."""
    if not isinstance(p, tuple) or not isinstance(q, tuple): return "it isn't an object with sections"
    told = []
    for what, a, b, parts in (("section", p[0], q[0], ("name", "flags", "bytes", "relocations")), ("symbol", p[1], q[1], ("name", "value", "section", "type", "class", "what follows"))):
        if len(a) != len(b): told.append(f"{len(a)} and {len(b)} {what}s")
        different = [i for i, (x, y) in enumerate(zip(a, b)) if x != y]
        if different: told.append(f"{len(different)} {what}s of {len(a)}")
        for i in different[:3]:
            for part, x, y in zip(parts, a[i], b[i]):
                if x == y: continue
                if isinstance(x, bytes):
                    at = next((k for k in range(min(len(x), len(y))) if x[k] != y[k]), min(len(x), len(y)))
                    x, y = (f"{len(v)} bytes, from {at}: {v[max(0, at - 24):at + 40]}" for v in (x, y))
                told.append(f"{what} {i + 1} {a[i][0]}, its {part}: {x} and {y}")
    if sorted(p[0]) == sorted(q[0]): told.append("the sections are the same in another order")
    return "; ".join(told)

def same_but_for_debug_and_paths(new, old):
    """"" if two archives from folders with paths of the same length are the same but for that, or what differs."""
    a, b = members(new), members(old)
    if [plain_place(n.encode()) for n, _ in a] != [plain_place(n.encode()) for n, _ in b]: return "other members, or in another order"
    tried = False
    for (name, x), (_, y) in zip(a, b):
        x, y = timeless(name, x), timeless(name, y)
        if name == "/":
            p, q = index_names(x), index_names(y)
            if p != q: return f"other names in the index: only the new one has {sorted(set(p) - set(q))[:5]}, and only the old one {sorted(set(q) - set(p))[:5]}"
            continue
        p, q = without_debug_and_paths(x), without_debug_and_paths(y)
        if p != q:
            for side, data in ("new", x), ("old-moved", y): (out / f"different-{side}.obj").write_bytes(data)
            return f"{name} differs in more than debug information and paths: {first_difference(p, q)}"
        if not tried and flipped(x):
            tried = True
            if without_debug_and_paths(flipped(x)) == without_debug_and_paths(y): return f"this doesn't notice a changed byte in {name}"
    return "" if tried else "there's no code in it to compare"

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
            # What the folder alone changes: the old build in two folders.
            d = describe(there[f])
            if len(a) != len(b) or len(a) != len(d): return f"{f}: {len(b)} members, and the old build has {len(a)}, or {len(d)} in another folder"
            not_the_folder = [n for (n, p), (_, q), (_, r) in zip(a, b, d) if p != q and p == r]
            if not_the_folder: return f"{f}: members that two old builds in two folders have the same, and the new one doesn't: {not_the_folder[:20]}"
            x, y = placeless(new[f]), placeless(there[f])
            if x == y: print(f"SAME BUT FOR THE FOLDER {name}: {f}, {len(x)} members. {len(ours)} hold the folder they were made in, such as {ours[:3]}"); continue
            if [n for n, _ in x] == [n for n, _ in y]: show_first_difference(new[f], there[f], [n for (n, p), (_, q) in zip(x, y) if p != q][0])
            why = same_but_for_debug_and_paths(new[f], there[f])
            if why: return f"{f}: against the old build in a folder with a path as long: {why}"
            print(f"SAME BUT FOR DEBUG INFORMATION AND PATHS {name}: {f}, {len(a)} members with the same names, order, symbols and sections. {len(ours)} hold the folder they were made in")
            continue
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
