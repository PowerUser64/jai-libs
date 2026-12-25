"""Checks build_new.jai as someone runs it: what `libs` does with damaged, dangerous and interrupted downloads, locks and old builds, what
`test` says of every way a test can end, and that a run which ends early can't look finished.

    python3 -I tests/build/check.py <compiler> <empty scratch folder> [--net] [<part>...]

<compiler> is the path of a Jai compiler. Everything happens in a small repository made in the scratch folder, with this one's build and
made-up libraries, and needs no network: the made-up releases are files. With --net it also asks GitHub for a release that doesn't exist. A part is one of the names at the end
of this file, such as `locks`; without any, it does them all.
JAI_LIBS_OFFLINE is tried too. A server on this machine, on loopback, gives some bad answers.
Nothing outside the scratch folder is written, and what must survive is a file of its own there. On PATH, `jaic` and `jacket` are programs that leave a note, so a build that starts them is found out. On
Windows, where a script can't stand in for a program, the folders that hold them aren't on PATH.
"""
import hashlib, http.server, io, json, os, random, re, shutil, signal, ssl, subprocess, sys, tarfile, threading, time, zipfile
from pathlib import Path

WINDOWS = os.name == "nt"
sys.stdout.reconfigure(errors="replace")
compiler, scratch = sys.argv[1], Path(sys.argv[2]).resolve()
NET = "--net" in sys.argv[3:]
HERE = Path(__file__).resolve().parent.parent.parent
machine = os.uname().machine if not WINDOWS else "AMD64"
HOST = {"linux": "linux", "darwin": "macos", "win32": "windows"}[sys.platform] + ("-arm64" if machine in ("arm64", "aarch64") else "-x64")
scratch.mkdir(parents=True, exist_ok=True)
if any(scratch.iterdir()):
    sys.exit("the scratch folder isn't empty")

repo = scratch / "my repo"  # a space, as people have them
releases = scratch / "releases"
tiny = repo / "bindings" / "tiny"
lib = tiny / "lib" / HOST
ARCHIVE = "tiny.lib" if WINDOWS else "libtiny.a"
ASSET = f"tiny-{HOST}." + ("zip" if WINDOWS else "tar.gz")
GOOD = b"a good archive\n" * 1000
EXTRA = b"a file beside it\n"

failures = checks = 0

def check(ok, what, detail=""):
    global failures, checks
    checks += 1
    print(("ok    " if ok else "FAIL  ") + what, flush=True)
    if not ok:
        failures += 1
        print(str(detail)[-4000:], flush=True)
    return ok

# ---- The made-up repository ----

def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(text if isinstance(text, bytes) else text.encode())

def make_repository():
    repo.mkdir(parents=True)
    shutil.copy(HERE / "build_new.jai", repo)
    shutil.copytree(HERE / "build_new", repo / "build_new")
    (repo / "tools").mkdir()
    for name in ("sha256.jai", "raw_module.jai", "reserved_names.jai", "generator.jai"): shutil.copy(HERE / "tools" / name, repo / "tools")
    shutil.copytree(HERE / "tools" / "translate", repo / "tools" / "translate")
    write(tiny / "jai-libs.toml", 'archive = "tiny"\nversion = "9.9"\n')   # ahead of what's released, as it is while somebody works on the next one
    write(tiny / "module.jai", "TINY :: 1;\n")

shims = scratch / "shims"
started = scratch / "a-compiler-was-started"

def make_shims():
    shims.mkdir()
    for name in ("jaic", "jacket", "jai", "jai-linux"):
        if WINDOWS: continue
        p = shims / name
        p.write_text(f'#!/bin/sh\necho {name} >> "{started}"\nexit 99\n')
        p.chmod(0o755)

def environment(**more):
    env = dict(os.environ)
    env.pop("JAI_LIBS_OFFLINE", None)
    folders = [f for f in env["PATH"].split(os.pathsep) if not (WINDOWS and any((Path(f) / f"{n}.exe").exists() for n in ("jaic", "jacket")))]
    env["PATH"] = os.pathsep.join([str(shims), *folders])
    env.update({k: v for k, v in more.items() if v is not None})
    return env

class Ran:
    def __init__(self, code, out, command, library):
        self.code, self.out = code, out
        path = repo / ".build" / "results" / f"{command}-{library}.txt"
        self.results = path.read_text() if path.exists() else ""
        self.done = bool(self.results.splitlines()) and self.results.splitlines()[-1].startswith("DONE ")

def build(command, library, *words, env={}, cwd=None, before=()):
    args = [*before, compiler, str(repo / "build_new.jai"), "-", command, library, *words]
    p = subprocess.run(args, env=environment(**env), cwd=cwd or scratch, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=600)
    example = next((f"-in-{w[3:]}" for w in words if w.startswith("in=") and w[3:]), "")   # its results have a name of their own
    return Ran(p.returncode, p.stdout.decode(errors="replace"), command, library + example)

BASE = "base=" + releases.as_uri()

def libs(*words, **more):
    return build("libs", "tiny", BASE, *words, **more)

def passes(what, ran, *says, never=()):
    return check(ran.code == 0 and ran.done and all(s in ran.out for s in says) and not any(s in ran.out for s in never), what, ran.out)

def refuses(what, ran, *says, never=()):
    return check(ran.code != 0 and all(s in ran.out for s in says) and not any(s in ran.out for s in never), what, ran.out)

# ---- Made-up releases ----

def package(entries):
    """entries: (name, bytes) for a file, (name, None) for a folder, (name, "->", target) and (name, "==", target) for links."""
    data = io.BytesIO()
    if WINDOWS:
        with zipfile.ZipFile(data, "w", zipfile.ZIP_DEFLATED) as z:
            for e in entries:
                if len(e) == 3:
                    info = zipfile.ZipInfo(e[0]); info.create_system = 3; info.external_attr = 0o120777 << 16
                    z.writestr(info, e[2])
                else:
                    # Straight into the list of names, as Python would clean up a bad one.
                    info = zipfile.ZipInfo("x"); info.filename = e[0] + ("/" if e[1] is None else "")
                    z.writestr(info, e[1] or b"")
    else:
        with tarfile.open(fileobj=data, mode="w:gz") as t:
            for e in entries:
                info = tarfile.TarInfo(e[0])
                if len(e) == 3:
                    info.type = tarfile.SYMTYPE if e[1] == "->" else tarfile.LNKTYPE
                    info.linkname = e[2]
                    t.addfile(info)
                elif e[1] is None:
                    info.type = tarfile.DIRTYPE; info.mode = 0o755
                    t.addfile(info)
                else:
                    info.size = len(e[1])
                    t.addfile(info, io.BytesIO(e[1]))
    return data.getvalue()

INSIDE = f"tiny/lib/{HOST}/"
USUAL = [("tiny", None), ("tiny/module.jai", b"not used"), (INSIDE + ARCHIVE, GOOD), (INSIDE + "more/extra.txt", EXTRA)]

def release(entries, listed=None, version="1.0"):
    data = package(entries)
    write(releases / f"tiny-{version}" / ASSET, data)
    write(tiny / "tools" / "prebuilts.sha256", f"{listed or hashlib.sha256(data).hexdigest()}  {ASSET}\n{'0' * 64}  tiny-another-platform.tar.gz\n{'0' * 64}  tiny-{version}.json\n")

def clear():
    if (tiny / "lib").exists() or (tiny / "lib").is_symlink():
        if (tiny / "lib").is_symlink(): (tiny / "lib").unlink()
        else: shutil.rmtree(tiny / "lib")

def installed():
    stamp = lib / ".prebuilt.sha256"
    return (lib / ARCHIVE).exists() and (lib / ARCHIVE).read_bytes() == GOOD and (lib / "more/extra.txt").read_bytes() == EXTRA and stamp.exists()

def nothing_left():
    return sorted(p.name for p in (tiny / "lib").iterdir()) == [HOST] and [p.name for p in (tiny / ".build").iterdir()] == ["run.lock"]

def snapshot(folder):
    return {str(p.relative_to(folder)): p.read_bytes() for p in sorted(folder.rglob("*")) if p.is_file()}

# ---- libs ----

def fetching():
    release(USUAL)
    passes("a first fetch", libs(), "fetched, and matches its checksums")
    check(installed() and nothing_left(), "it's all in place, and nothing else is", list((tiny / "lib").rglob("*")))
    stamp = (lib / ".prebuilt.sha256").read_text().splitlines()
    want = [hashlib.sha256((releases / "tiny-1.0" / ASSET).read_bytes()).hexdigest(), hashlib.sha256(GOOD).hexdigest() + "  " + ARCHIVE, hashlib.sha256(EXTRA).hexdigest() + "  more/extra.txt"]
    check(sorted(stamp) == sorted(want) and stamp[0] == want[0], "the record has the package's checksum, then each file's", stamp)
    passes("a second run keeps it", libs(), "here, and matches its checksums")
    passes("so does one that's offline and wants a published one", libs("offline", "prebuilt-only"), "here, and matches its checksums")

    good = snapshot(lib)
    for name in (ARCHIVE, "more/extra.txt"):
        write(lib / name, b"damaged")
        damaged = snapshot(lib)
        refuses(f"offline, with a damaged {name}", libs("offline"), "doesn't match its checksum", "offline nothing can be downloaded")
        check(snapshot(lib) == damaged, "that left everything as it was")
        refuses("with nothing at the other end", libs("base=" + (scratch / "nowhere").as_uri()), "GET file://", never=["trying again"])
        check(snapshot(lib) == damaged, "that left everything as it was, as it couldn't be replaced")
        passes("with a network, it's got again", libs(), "getting it again", "fetched, and matches")
        check(snapshot(lib) == good and nothing_left(), "and is as good as new")
    (lib / "more/extra.txt").unlink()
    refuses("offline, with a file gone", libs("offline"), "is missing")
    passes("with a network, that's put right too", libs(), "fetched, and matches")

    stamp_path = lib / ".prebuilt.sha256"
    stamp_path.write_text("1" * 64 + "\n" + "\n".join(want[1:]) + "\n")
    refuses("offline, with one from an older release", libs("offline"), "from an older release")
    check((lib / ARCHIVE).read_bytes() == GOOD, "that left it there")
    passes("with a network, it's replaced", libs(), "from an older release", "fetched, and matches")

    stamp_path.write_text(want[0] + "\n")
    refuses("offline, with a record that lists no files", libs("offline"), "lists no files")
    passes("with a network, that's put right too", libs(), "fetched, and matches")

    clear()
    for words, env in ((("offline",), {}), ((), {"JAI_LIBS_OFFLINE": "1"}), ((), {"JAI_LIBS_OFFLINE": "0"})):
        refuses(f"with nothing here, {words} {env}", libs(*words, env=env), "it isn't here, and offline nothing can be downloaded", never=["GET "])
        check(not lib.exists(), "that fetched nothing")
    passes("JAI_LIBS_OFFLINE set to nothing is online", libs(env={"JAI_LIBS_OFFLINE": ""}), "fetched")

    # Without a record, as after unpacking a package by hand. If it's the published one, it gets its record. What's missing is added.
    good = snapshot(lib)
    stamp_path.unlink()
    unpacked = snapshot(lib)
    refuses("an archive without a record, offline", libs("offline"), "has no record of where it's from", "offline it can't be compared", "libs tiny keep", never=["GET "])
    check(snapshot(lib) == unpacked, "that changed nothing")
    passes("with a network it's compared, and it's the published one", libs(), "comparing it with the published one", "the same as the published one")
    check(snapshot(lib) == good and nothing_left(), "it has its record, and nothing else has changed", snapshot(lib))
    passes("so the next run knows it, offline too", libs("offline"), "here, and matches", never=["GET "])
    stamp_path.unlink(); (lib / "more" / "extra.txt").unlink()
    passes("the archive alone", libs("prebuilt-only"), "the same as the published one")
    check(snapshot(lib) == good and nothing_left(), "what was missing is there again")
    # Of another version, or somebody's own, it's never replaced.
    stamp_path.unlink()
    for name, text in ((ARCHIVE, b"of an older version"), ("more/extra.txt", b"changed by its user")):
        was_there = (lib / name).read_bytes()
        write(lib / name, text)
        other = snapshot(lib)
        for words in ((), ("prebuilt-only",)):
            refuses(f"another {name}, {words}", libs(*words), "has no record of where it's from", f"it isn't the one in tiny-1.0's {ASSET}", "delete that one file", "libs tiny keep", never=["can't build from source"])
            check(snapshot(lib) == other, "that changed nothing", snapshot(lib))
            check([p.name for p in (tiny / "lib").iterdir()] == [HOST], "and nothing that was unpacked is left", list((tiny / "lib").iterdir()))   # a run that failed keeps its own folder, in .build
        write(lib / name, was_there)
    refuses("with nothing at the other end it isn't taken for good", libs("base=http://127.0.0.1:1"), "GET http://127.0.0.1:1")
    # Kept on purpose, which is said once.
    write(lib / ARCHIVE, b"built here")
    refuses("`keep` for no library in particular", build("libs", "keep"), "needs the name of one library")
    passes("`keep` writes down that it's one's own", libs("keep"), "kept from now on as one of your own", never=["GET "])
    check((lib / ARCHIVE).read_bytes() == b"built here" and (lib / ".built-here").exists() and not stamp_path.exists() and nothing_left(), "and changes nothing else")
    for words in ((), ("offline",)): passes(f"from then on it's good {words}", libs(*words), "kept as one of your own", never=["GET "])
    refuses("but it isn't a published one", libs("prebuilt-only"), "was built here and is kept on purpose")
    write(lib / ARCHIVE, b"built again")
    refuses("a change since then", libs(), "doesn't match its checksum", "has changed since", "libs tiny keep")
    passes("which is said to be right", libs("keep"), "kept from now on")
    passes("and is known then", libs(), "kept as one of your own")
    check((lib / ARCHIVE).read_bytes() == b"built again", "and it stays")
    (lib / ARCHIVE).unlink()
    refuses("`keep` with nothing here", libs("keep"), "there's nothing to keep")
    passes("once it's deleted, the published one comes", libs(), "fetched, and matches")
    check(snapshot(lib) == good and nothing_left(), "without the record of the old one", snapshot(lib))
    passes("`keep` of a fetched one changes nothing", libs("keep"), "it was fetched")
    check(snapshot(lib) == good, "its record is the fetch's")
    (lib / ".prebuilt.sha256").unlink(); write(lib / ARCHIVE, b"built here")
    refuses("force, for a library with nothing to build it with", libs("force"), "it has no tools/build_libs.jai")
    check((lib / ARCHIVE).read_bytes() == b"built here", "and it stays")

    clear()
    release(USUAL)
    write(tiny / "tools" / "prebuilts.sha256", f"{'0' * 64}  tiny-another-platform.tar.gz\n")
    refuses("a platform with nothing published, and how to build it", libs(), "has none for", "To build it from source", "libs tiny force")
    write(lib / ARCHIVE, b"built here")
    passes("there an archive without a record is all that can be had", libs(), "nothing is published for")
    refuses("but it isn't a published one either", libs("prebuilt-only"), "nothing is published for")
    clear()
    if NET:
        release(USUAL)
        refuses("a release that GitHub doesn't have", build("libs", "tiny"), "GET https://github.com/PowerUser64/jai-libs/releases/download/tiny-1.0/", "404", never=["trying again"])
    release(USUAL)
    refuses("a connection that fails, tried three times", libs("base=http://127.0.0.1:1"), "GET http://127.0.0.1:1", "trying again in 2 s", "trying again in 8 s")

def bad_packages():
    outside = scratch / "outside.txt"
    victim = scratch / "victim"
    write(victim / "kept.txt", "kept")
    good = USUAL[2:]
    release(USUAL, listed="2" * 64)
    clear()
    refuses("a package with another checksum", libs(), "isn't the package it should be, so nothing was unpacked")
    check(not (lib / ARCHIVE).exists() and not list((tiny / "lib").glob("*.*")), "that installed and left nothing")
    # A checksum that's almost right. One digit is as wrong as all of them.
    release(USUAL)
    right = hashlib.sha256((releases / "tiny-1.0" / ASSET).read_bytes()).hexdigest()
    for place in (0, 1, 31, 63):
        wrong = right[:place] + ("1" if right[place] == "0" else "0") + right[place + 1:]
        write(tiny / "tools" / "prebuilts.sha256", f"{wrong}  {ASSET}\n{'0' * 64}  tiny-1.0.json\n")
        refuses(f"a checksum whose digit {place + 1} alone is wrong", libs(), "isn't the package it should be")
        check(not (lib / ARCHIVE).exists(), "that installed nothing")
    write(tiny / "tools" / "prebuilts.sha256", f"{right}  {ASSET}\n{'0' * 64}  tiny-1.0.json\n")
    passes("with that digit right", libs(), "fetched")
    clear()
    cases = [
        ("a path with ..", good + [(INSIDE + "../../../../../outside.txt", b"out")], "unsafe path"),
        ("a path with .. elsewhere in the package", [("../outside.txt", b"out")] + good, "unsafe path"),
        ("an absolute path", good + [(outside.as_posix(), b"out")], "unsafe path"),
        ("no archive in it", [(INSIDE + "other.txt", b"x")], f"holds no {ARCHIVE}"),
        ("a record of its own", good + [(INSIDE + ".prebuilt.sha256", b"x")], "holds a .prebuilt.sha256"),
        ("a link", good + [(INSIDE + "link.txt", "->", str(victim / "kept.txt"))], "link"),
        ("a link in the archive's place", [(INSIDE + ARCHIVE, "->", str(victim / "kept.txt"))], "link"),
    ]
    if not WINDOWS:
        cases += [
            ("a path with a backslash", good + [(INSIDE + "a\\b.txt", b"out")], "unsafe path"),   # Windows' tar lists it as a slash
            ("a hard link", good + [(INSIDE + "hard.txt", "==", INSIDE + ARCHIVE)], "link"),
            ("a link to a folder, and a file through it", [(INSIDE + "way", "->", str(victim))] + good + [(INSIDE + "way/new.txt", b"out")], "link"),
            ("the folder itself as a link", [(f"tiny/lib/{HOST}", "->", str(victim))] + good, ""),
            ("a path with a space", good + [(INSIDE + "a b.txt", b"x")], "unsafe path"), ("a path with ./ in it", good + [(INSIDE + "./" + ARCHIVE, b"x")], "unsafe path"),
            ("a name that begins with -", good + [("-x", b"x")], "unsafe path"), ("one name twice but for its case", good + [(INSIDE + ARCHIVE.upper(), b"another")], "twice"),
            ("one name twice", good + [(INSIDE + ARCHIVE, b"another")], "twice"),
        ]
    for what, entries, says in cases:
        release(entries)
        for before in ("nothing", "an older one"):
            clear()
            if before != "nothing":
                write(lib / ARCHIVE, b"older")
                write(lib / ".prebuilt.sha256", "1" * 64 + "\n" + hashlib.sha256(b"older").hexdigest() + "  " + ARCHIVE + "\n")
            was = snapshot(lib) if lib.exists() else {}
            refuses(f"{what}, with {before} here", libs(), *([says] if says else []))
            check((snapshot(lib) if lib.exists() else {}) == was, "that changed nothing")
            check(not outside.exists() and snapshot(victim) == {"kept.txt": b"kept"}, "and wrote nothing outside")
    release(USUAL)
    clear()
    passes("after all that, a good one is fetched", libs(), "fetched")
    check(installed() and nothing_left(), "and nothing is left of the others", list((tiny / "lib").rglob("*")))

marker_folder = scratch / "victim"

def link_to(target, at):
    at.parent.mkdir(parents=True, exist_ok=True)
    if WINDOWS: subprocess.run(["cmd", "/c", "mklink", "/J", str(at), str(target)], check=True, stdout=subprocess.DEVNULL)
    else: at.symlink_to(target)

def remove_link(at):
    if WINDOWS: at.rmdir()
    else: at.unlink()

def outside():
    """Nothing the build reads can send it outside its own places: not a manifest, a link, the environment, or a link that's swapped in while it works."""
    kept = marker_folder / "kept.txt"
    def unharmed(what, was): check(snapshot(marker_folder) == was, f"{what}: what's outside is as it was", snapshot(marker_folder))
    shutil.rmtree(marker_folder, ignore_errors=True)
    write(kept, "kept")
    was = snapshot(marker_folder)
    x = repo / "libs" / "x"
    def fresh():
        shutil.rmtree(x, ignore_errors=True)
        write(x / "jai-libs.toml", 'version = "1"\n'); write(x / "module.jai", "X :: 1;\n")
        write(x / "tests" / "t.jai", '#import "jai_libs_testing";\na :: () { expect(true); } @test\n')

    for key in ("run", "compile", "needs"):
        fresh()
        demo = x / "examples" / "demo"
        (demo / ".build" / "programs").mkdir(parents=True)
        for start in (demo, demo / ".build", demo / ".build" / "programs", x, x / ".build" / "r-0123456789abcdef" / "p1"):
            up = Path(os.path.relpath(kept, start)).as_posix()
            write(demo / "jai-libs.toml", f'{key} = ["{up}"]\n')
            refuses(f"an example's {key} = [\"{up}\"]", build("examples", "x"), "can't be")
        write(demo / "jai-libs.toml", f'{key} = ["{kept.as_posix()}"]\n')
        refuses(f"an absolute path in {key}", build("examples", "x"), "can't be")
        write(demo / "jai-libs.toml", "")
        write(x / "jai-libs.toml", f'version = "1"\n{key} = ["../../../victim/kept.txt"]\n')
        refuses(f"the library's own {key}", build("examples", "x"), "can't be")
        unharmed(key, was)

    # Folders of the build's that are links.
    for where in (".build", ".build/results", "libs/x/.build", "libs/x"):
        fresh()
        place = repo / where
        aside = scratch / "aside"
        if place.exists(): place.rename(aside)
        else: place.parent.mkdir(parents=True, exist_ok=True); aside.mkdir()
        before = snapshot(aside)
        link_to(aside, place)
        refuses(f"{where} as a link", build("test", "x"), "is a link")
        check(snapshot(aside) == before, "what it leads to is as it was", snapshot(aside))
        remove_link(place)
        shutil.rmtree(aside)
    if not WINDOWS:
        fresh()
        results = repo / ".build" / "results" / "test-x.txt"
        results.parent.mkdir(parents=True, exist_ok=True)
        if results.exists(): results.unlink()
        results.symlink_to(kept)
        passes("a results file that's a link is replaced", build("test", "x"))
        check(not results.is_symlink(), "it's a file now")
        unharmed("the results file", was)

    release(USUAL)
    for where in ("lib", f"lib/{HOST}", f"lib/{HOST}/more", "."):
        clear()
        place = tiny / where
        aside = scratch / "aside"
        if where == ".": tiny.rename(aside); place = tiny
        else: write(aside / "extra.txt", "mine"); write(aside / ARCHIVE, "damaged"); write(aside / ".prebuilt.sha256", "1" * 64 + "\nx\n")
        before = snapshot(aside)
        link_to(aside, place)
        refuses(f"bindings/tiny/{where} as a link, and something to fetch", libs(), "is a link")
        check(snapshot(aside) == before, "what it leads to is as it was", list(snapshot(aside)))
        if where not in (".", "lib"): check(not (tiny / "lib" / f"{HOST}.lock").exists() and len(list((tiny / "lib").iterdir())) == 1, "and no lock is left", list((tiny / "lib").iterdir()))
        remove_link(place)
        if where == ".": aside.rename(tiny)
        else: shutil.rmtree(aside)
    clear()
    passes("with none of those", libs(), "fetched")

    # The environment.
    nobody = str(scratch / "nobody")
    clear()
    passes("a home folder that isn't there", libs(env={"HOME": nobody, "USERPROFILE": nobody}), "fetched")
    check(nothing_left(), "leaves no lock either", list((tiny / "lib").iterdir()))
    for options in (f"--transform=s,^tiny,{marker_folder}/tiny, -P", f"-C {marker_folder}", "--exclude=*extra*"):
        clear()
        (marker_folder / "files").mkdir(exist_ok=True)
        passes(f"TAR_OPTIONS={options}", libs(env={"TAR_OPTIONS": options, "TAR_READER_OPTIONS": "nonsense"}), "fetched")
        check(installed(), "changes nothing")
        (marker_folder / "files").rmdir()
        unharmed("TAR_OPTIONS", was)

    # A link that's swapped in for a folder while a killed run's files are cleared: before the build gets to the folder, and while it's clearing it. What the link leads to has a
    # file with the name of the last one there, so a call that goes by the path would delete it. The folder that was moved away is the run's own, and may be emptied.
    if not WINDOWS:
        fresh()
        swapped = []
        for i in range(8):
            killed = x / ".build" / "r-0123456789abcdef"
            folder = killed / "t" / "m"
            inside = i % 2 == 1
            for k in range(1200): write((folder if inside else killed / "t") / f"a{k:04}", "")
            write(folder / "kept.txt", "not that one")
            first = (folder if inside else killed / "t") / "a0000"
            stop = threading.Event()
            def swap():
                while first.exists() and not stop.is_set(): pass
                try: folder.rename(scratch / f"moved-{i}"); folder.symlink_to(marker_folder); swapped.append(inside)
                except OSError: pass
            thread = threading.Thread(target=swap); thread.start()
            ran = build("test", "x")
            stop.set(); thread.join()
            if ran.code != 0 or snapshot(marker_folder) != was: check(False, f"round {i}, swapped {'inside' if inside else 'before'}", ran.out[-1500:] + str(snapshot(marker_folder)))
            # What couldn't be removed then goes in the next run.
            build("test", "x")
            if killed.exists() or killed.is_symlink(): check(False, f"round {i}: the killed run's folder stays", list(killed.rglob("*"))[:5])
            write(kept, "kept")
        check(True in swapped and False in swapped, f"links were swapped in before and inside: {swapped}")
        unharmed("a link swapped in", was)
    # A link that takes the place of a program's folder while it's compiled: the test file's own compile-time code puts it there, so it's always in time. On Linux the compiler has the
    # folder itself, so it can't be sent elsewhere.
    if sys.platform == "linux":
        fresh()
        write(marker_folder / "tests", "mine"); write(marker_folder / "i" / "mine.txt", "mine")
        with_those = snapshot(marker_folder)
        write(x / "tests" / "t.jai", '#import "jai_libs_testing";\n#import "Process";\n#run swap();\nswap :: () { run_command("sh", "-c", "for p in .build/r-*/p1-*; do mv \\"$p\\" \\"$p-was\\" && ln -s \'' + str(marker_folder) + '\' \\"$p\\" && echo x >> swapped; done"); }\na :: () { expect(true); } @test\n')
        refuses("a link put in the place of a program's folder while it's compiled", build("test", "x"), "something else is changing it")
        check((x / "swapped").exists() and snapshot(marker_folder) == with_those, "the compiler wrote nothing where the link leads", snapshot(marker_folder))
        shutil.rmtree(marker_folder / "i"); (marker_folder / "tests").unlink()

    # A library that can't be written, with its archive there.
    if not WINDOWS and os.geteuid() != 0:
        clear()
        libs()
        shutil.rmtree(tiny / ".build", ignore_errors=True)
        for p in (tiny / "lib", tiny): p.chmod(0o555)
        try:
            passes("a library that can't be written, with a good archive", libs("offline"), "here, and matches")
            check(not (tiny / ".build").exists() and not list((repo / ".build").glob("r-*")), "its run was in the repository's own .build, and is gone")
        finally:
            for p in (tiny, tiny / "lib"): p.chmod(0o755)

    # On Linux a folder can be called a\\b, and it isn't b in a.
    if sys.platform == "linux":
        one, other = scratch / "clones" / "a\\b", scratch / "clones" / "a" / "b"
        for clone in (one, other): shutil.copytree(repo, clone, symlinks=True, ignore=shutil.ignore_patterns(".build", "lib"))
        p = subprocess.run([compiler, str(one / "build_new.jai"), "-", "libs", "tiny", BASE], env=environment(), cwd=scratch, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        check((one / "bindings/tiny/lib" / HOST / ARCHIVE).exists() and not (other / "bindings/tiny/lib").exists() and not (other / ".build").exists(), "a clone with a backslash in its path is the one that's changed", p.stdout.decode(errors="replace"))
        shutil.rmtree(scratch / "clones")
    shutil.rmtree(x, ignore_errors=True)
    clear()

def programs_in_the_way(**scripts):
    """A PATH whose first folder has these programs."""
    folder = scratch / "programs in the way"
    shutil.rmtree(folder, ignore_errors=True)
    for name, text in scripts.items():
        write(folder / name, "#!/bin/sh\n" + text)
        (folder / name).chmod(0o755)
    return {"PATH": os.pathsep.join([str(folder), environment()["PATH"]])}

def server_answers():
    """Which of a server's answers are tried again: 502, 503 and 504, three times in all, and no other."""
    release(USUAL)
    data = (releases / "tiny-1.0" / ASSET).read_bytes()
    asked, answers = [], []
    class Answer(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a): pass
        def do_GET(self):
            answer = answers[min(len(asked), len(answers) - 1)]   # the last one, from then on
            asked.append(self.path)
            body = answer if isinstance(answer, bytes) else b"an error page"
            self.send_response(200 if isinstance(answer, bytes) else answer); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Answer)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    def get(*those, **more):
        clear()
        asked.clear(); answers[:] = those
        return libs(f"base=http://127.0.0.1:{server.server_address[1]}", **more)
    def times(want, ran): check(len(asked) == want, f"it asked {len(asked)} times, want {want}", ran.out)
    for status in (502, 503, 504):
        ran = get(status, status, data)
        passes(f"a {status} twice, then the package", ran, "fetched, and matches its checksums")
        times(3, ran)
        check(installed() and nothing_left(), "it's all in place, and nothing else is", list((tiny / "lib").rglob("*")))
        ran = get(status)
        refuses(f"a {status} each time", ran, "GET http", f"error: {status}", "trying again in 2 s", "trying again in 8 s")
        times(3, ran)
        check([p.name for p in (tiny / "lib").iterdir()] == [HOST] and not list(lib.iterdir()), "that installed nothing, and left nothing beside it", list((tiny / "lib").rglob("*")))
    for status in (400, 403, 404, 429, 500, 501, 505):
        ran = get(status)
        refuses(f"a {status}", ran, "GET http", f"error: {status}", never=["trying again"])
        times(1, ran)
    ran = get(504, data[:len(data) // 2])
    refuses("a 504, then another package", ran, "isn't the package")
    times(2, ran)
    # Some curls end with 56 for an error over HTTP/2, which is a lost connection's. The answer decides, whatever the exit code.
    if not WINDOWS:   # the system's curl is started by its full path there
        for code in (56, 0):
            other = programs_in_the_way(curl=f'{shutil.which("curl")} "$@"\nr=$?\n[ $r = 22 ] && exit {code}\nexit $r\n')
            for status, want in ((404, 1), (500, 1), (503, 3)):
                ran = get(status, env=other)
                refuses(f"a {status} from a curl that ends with {code} then", ran, "GET http", f"{status}")
                times(want, ran)
    server.shutdown()

    # A certificate that nobody signed.
    files = HERE / "tests" / "submodule" / "self_signed"
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(files / "certificate.pem", files / "key.pem")
    class Secure(http.server.ThreadingHTTPServer):
        def get_request(self):
            connection, address = super().get_request()
            connections.append(address)
            connection.settimeout(10)
            try: return context.wrap_socket(connection, server_side=True), address
            except OSError: connection.close(); raise
    connections = []
    server = Secure(("127.0.0.1", 0), Answer)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    base = f"base=https://127.0.0.1:{server.server_address[1]}"
    clear(); asked.clear(); answers[:] = [data]
    ran = libs(base)
    refuses("a certificate that nobody signed", ran, "GET https", never=["trying again"])
    check(len(connections) == 1 and not asked, f"it connected {len(connections)} times, want 1, and asked for nothing", ran.out)
    if not WINDOWS:   # curl uses the system's certificates there
        passes("the same server, once its certificate is trusted", libs(base, env={"CURL_CA_BUNDLE": str(files / "certificate.pem")}), "fetched")
    server.shutdown()
    clear()

def changes_under_way():
    """Another process changes things while the archive is fetched. Programs in the way of the real ones do it at the worst moment."""
    if WINDOWS: return   # the system's programs are started by their full paths there
    release(USUAL)
    fetcher, unpacker = shutil.which("curl"), shutil.which("tar")
    def older():
        clear()
        write(lib / ARCHIVE, "older"); write(lib / "more/extra.txt", "older extra")
        write(lib / ".prebuilt.sha256", "1" * 64 + "\n" + hashlib.sha256(b"older").hexdigest() + "  " + ARCHIVE + "\n")
        return snapshot(lib)
    def unchanged(what, was): check(snapshot(lib) == was and len(list((tiny / "lib").iterdir())) == 1, f"{what}: the old one is as it was", list((tiny / "lib").rglob("*")))

    other = scratch / "other.tar.gz"
    other.write_bytes(package([(INSIDE + ARCHIVE, b"NOT THE PUBLISHED ONE"), (INSIDE + "more/extra.txt", b"x")]))
    was = older()
    refuses("another package put in place after the checksum", libs(env=programs_in_the_way(tar=f'cp "{other}" package\nexec {unpacker} "$@"\n')), "changed while it was unpacked")
    unchanged("that", was)
    was = older()
    refuses("a file that unpacking adds", libs(env=programs_in_the_way(tar=f'{unpacker} "$@" || exit 1\n[ "$1" = -x ] && echo x > files/{INSIDE}new.txt\nexit 0\n')), "which it didn't list")
    unchanged("that", was)
    was = older()
    refuses("a link that unpacking writes", libs(env=programs_in_the_way(tar=f'{unpacker} "$@" || exit 1\n[ "$1" = -x ] && rm files/{INSIDE}more/extra.txt && ln -s {marker_folder}/kept.txt files/{INSIDE}more/extra.txt\nexit 0\n')), "wrote a link")
    unchanged("that", was)
    was = older()
    refuses("a file that unpacking leaves out", libs(env=programs_in_the_way(tar=f'{unpacker} "$@" || exit 1\n[ "$1" = -x ] && rm files/{INSIDE}more/extra.txt\nexit 0\n')), "didn't write it")
    unchanged("that", was)

    # The lock goes to another run while this one downloads, as when its compiler was killed and it went on.
    was = older()
    lock = tiny / "lib" / f"{HOST}.lock"
    ran = libs(env=programs_in_the_way(curl=f'{fetcher} "$@" || exit 1\necho 2147483644 > "{lock}/pid"\n'))
    refuses("a lock that's no longer this run's", ran, "no longer holds tiny's lock")
    check(snapshot(lib) == was, "that installed nothing")

    # A lock that changes hands between a look at it and taking it over. Both owners are gone, so each look finds it free to take.
    clear()
    seen = 0
    for i in range(30):
        lock.mkdir(parents=True, exist_ok=True)
        (lock / "pid").write_text("2147483643\n")
        stop = threading.Event()
        def change_hands():
            n = 0
            while not stop.is_set():
                n += 1
                try:
                    (scratch / "next pid").write_text(f"{2147483643 + n % 2}\n"); os.replace(scratch / "next pid", lock / "pid")
                except OSError: pass
        thread = threading.Thread(target=change_hands); thread.start()
        ran = libs("offline")
        stop.set(); thread.join()
        seen += "another `libs` is working on it. If none is running" in ran.out
        shutil.rmtree(tiny / "lib", ignore_errors=True)
        if seen: break
    check(seen > 0, f"a lock that changed hands isn't taken over (seen after {i + 1} runs)", ran.out)

    # What the downloader is told.
    told = scratch / "told"
    clear()
    ran = build("libs", "tiny", env=programs_in_the_way(curl=f'printf "%s\\n" "$@" > "{told}"\nenv > "{told}.env"\nexit 22\n') | {"CURL_HOME": str(scratch), "https_proxy": "http://127.0.0.1:1", "SOMETHING": "else"})
    refuses("the usual release host, with a downloader that gives up", ran, "GET https://github.com/PowerUser64/jai-libs/releases/download/tiny-1.0/", never=["trying again"])
    words = told.read_text().splitlines()
    after = {w: words[i + 1] for i, w in enumerate(words[:-1])}
    check(words[0] == "-q", "the user's own settings are turned off, first of all", words)
    check(after.get("--proto") == "=https" and after.get("--proto-redir") == "=https" and after.get("--max-redirs") == "10", "only https, also after a redirect, and only so many of those", words)
    names = {line.partition("=")[0] for line in (scratch / "told.env").read_text().splitlines()}
    check("https_proxy" in names and not names & {"CURL_HOME", "SOMETHING", "HOME"}, "it gets the proxy, and nothing else of the user's", names)

    # What a server can do.
    data = (releases / "tiny-1.0" / ASSET).read_bytes()
    for what, says in (("half of it", "curl: (18)"), ("half of it, with the length of that", "isn't the package"), ("a redirect to http", "GET http"), ("redirects without end", "GET http")):
        asked = []
        class Answer(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a): pass
            def do_GET(self):
                asked.append(self.path)
                if "redirect" in what and (what.endswith("end") or self.path != "/there"):
                    self.send_response(302); self.send_header("Location", f"http://127.0.0.1:{server.server_address[1]}/there"); self.end_headers(); return
                body = data if "redirect" in what else data[:len(data) // 2]
                self.send_response(200); self.send_header("Content-Length", str(len(data) if what == "half of it" else len(body))); self.end_headers(); self.wfile.write(body)
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Answer)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        was = older()
        refuses(f"a server that gives {what}", libs(f"base=http://127.0.0.1:{server.server_address[1]}"), says)
        unchanged("that", was)
        if "redirect" in what: check("/there" not in asked, "it isn't followed to http", asked)
        server.shutdown()

    # Installing that can't be finished, and one that was killed in the middle.
    was = older()
    (lib / "more/extra.txt").unlink(); write(lib / "more/extra.txt/mine.txt", "mine")
    was = snapshot(lib)
    refuses("a folder where a file should go", libs(), "in the way")
    unchanged("that", was)
    if os.geteuid() != 0:
        was = older()
        (lib / "more").chmod(0o555)
        try: refuses("a folder that can't be written", libs(), "is there again")
        finally: (lib / "more").chmod(0o755)
        unchanged("that", was)
    was = older()
    old = tiny / "lib" / f"{HOST}.unpacking-0123456789abcdef" / "old"
    for name in (ARCHIVE, ".prebuilt.sha256", "more/extra.txt"): (old / name).parent.mkdir(parents=True, exist_ok=True); (lib / name).rename(old / name)
    write(lib / "more/extra.txt", EXTRA)
    refuses("offline, after a fetch that was killed as it put files in place", libs("offline"), "so the old ones are back", "from an older release")
    unchanged("that", was)
    # One of them can't go back. Nothing that's aside is lost, however often it's tried.
    clear()
    for name, text in ((ARCHIVE, "older"), ("more/extra.txt", "older extra"), (".prebuilt.sha256", "1" * 64 + "\n")): write(old / name, text)
    write(lib / "more/extra.txt/mine.txt", "mine")
    for i in (1, 2):
        refuses(f"old files that can't all go back, try {i}", libs("offline"), "can't be put back", "in the way")
        check((old / ARCHIVE).read_text() == "older" and (old / "more/extra.txt").read_text() == "older extra" and not (lib / ARCHIVE).exists(), "they're still aside", list((tiny / "lib").rglob("*")))
    shutil.rmtree(lib / "more/extra.txt")
    refuses("once nothing is in the way", libs("offline"), "so the old ones are back")
    check((lib / ARCHIVE).read_text() == "older" and (lib / "more/extra.txt").read_text() == "older extra", "they're back")
    clear()
    write(lib / ARCHIVE, "built here"); write(lib / ".prebuilt.sha256", "")
    refuses("an archive with an empty record has none", libs(), "has no record of where it's from")
    check((lib / ARCHIVE).read_text() == "built here", "and stays")
    clear()

# ---- Locks ----

def locks():
    release(USUAL)
    clear()
    passes("getting it", libs())
    good = snapshot(lib)
    lock = tiny / "lib" / f"{HOST}.lock"
    GONE = 2147483644

    def locked(text):
        shutil.rmtree(lock, ignore_errors=True)
        lock.mkdir()
        if text is not None: (lock / "pid").write_text(text, newline="\n")

    def stays(what, text, *says):
        locked(text)
        refuses(what, libs(), *says, never=["taking it over"])
        check(lock.exists() and snapshot(lib) == good, "that changed nothing")

    stays("a lock that names nobody", None, "names no process", "delete the folder")
    stays("a lock that names an impossible process", "99999999999\n", "names no process")
    stays("a lock that names a negative process", "-1\n", "names no process")
    stays("a lock that names a process with more after it", "12 rm\n", "names no process")
    stays("a lock whose process is alive", f"{os.getpid()}\n", f"process {os.getpid()}", "delete the folder")
    stays("a lock from another machine", f"{GONE}\nsome other machine\n", "some other machine", "delete the folder")
    locked(f"{GONE}\n")
    passes("a lock whose process is gone", libs(), "taking it over")
    # A run that was killed as it let go of the lock, or took one over: the lock has its other name, with or without what was in it.
    for what in ("pid", None):
        aside = lock.with_name(f"{lock.name}.stale-{GONE}")
        aside.mkdir()
        if what: (aside / what).write_text(f"{GONE}\n")
        alive = lock.with_name(f"{lock.name}.stale-{os.getpid()}")
        alive.mkdir()
        passes("what a run left that was killed as it let go of the lock", libs())
        check(not aside.exists() and alive.exists() and not lock.exists() and snapshot(lib) == good, "it's gone, and one of a process that's running isn't")
        alive.rmdir()
    check(nothing_left() and snapshot(lib) == good, "it's gone, and nothing else is")

    # Who this machine is, from a lock that a real run holds.
    text = None
    write(lib / ARCHIVE, b"damaged")
    p = subprocess.Popen([compiler, str(repo / "build_new.jai"), "-", "libs", "tiny", "base=http://127.0.0.1:1"], env=environment(), cwd=scratch, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **own_group())
    for _ in range(600):
        try:
            text = (lock / "pid").read_text()
            if text.count("\n") == 2: break
        except OSError: pass
        time.sleep(0.02)
    check(bool(text) and text.startswith(f"{p.pid}\n"), "a run holds a lock with its process in it", text)
    refuses("a second run meanwhile", libs(), "another run of this build is working in")
    check(kill(p), "it was still at work when it was killed")
    passes("a run after that one is killed", libs(), "taking it over", "fetched")
    check(nothing_left() and snapshot(lib) == good, "it's all in place, and nothing else is", list((tiny / "lib").rglob("*")))
    me = text.splitlines()[1]
    locked(f"{GONE}\n{me}\n")
    passes("a lock from this machine whose process is gone", libs(), "taking it over")
    m = re.match(r"(.* machine )(\S+)(.*)", me)
    if check(bool(m), "a lock names the machine's ID", me):
        other = ("1" if m[2][0] == "0" else "0") + m[2][1:]
        stays("a lock from another machine ID", f"{GONE}\n{m[1]}{other}{m[3]}\n", "another machine")
    if not WINDOWS and check(" boot " in me, "a lock names this start of the machine", me):
        other = me[:me.index(" boot ")] + " boot 00000000-0000-0000-0000-000000000000"
        stays("a lock from another start of it, but written since this one", f"{GONE}\n{other}\n", "before a restart")
        for pid in (GONE, os.getpid()):
            locked(f"{pid}\n{other}\n")
            os.utime(lock / "pid", (946684800, 946684800))
            passes(f"a lock from before a restart, naming process {pid}", libs(), "before it restarted, so taking it over")
            check(nothing_left(), "it's gone")
    shutil.rmtree(lock, ignore_errors=True)

    # A read-only lib/ can't be locked, and what's there may be all that's wanted.
    if not WINDOWS and os.geteuid() != 0:
        (tiny / "lib").chmod(0o555)
        try:
            passes("a lib/ that can't be written, with its archive there", libs(), "here, and matches")
            write(lib / ARCHIVE, b"damaged")
            refuses("and with a damaged one", libs(), "can't be written")
        finally:
            (tiny / "lib").chmod(0o755)
        check((lib / ARCHIVE).read_bytes() == b"damaged", "which stays")
        passes("once it can be written", libs(), "fetched")

def own_group():
    return {"creationflags": subprocess.CREATE_NEW_PROCESS_GROUP} if WINDOWS else {"start_new_session": True}

def kill(p):
    """All of it at once, as a closed terminal or a cancelled job does. Says whether that ended it: it can have ended by itself just before."""
    if WINDOWS: subprocess.run(["taskkill", "/T", "/F", "/PID", str(p.pid)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        # Not waited for yet, so its ID is its own, and started as the leader of a session: see own_group.
        own = {0, 1, os.getpid(), os.getppid(), os.getpgrp(), os.getpgid(os.getppid())}
        ours = p.returncode is None and p.pid not in own
        try:
            if ours and os.getpgid(p.pid) == p.pid: os.killpg(p.pid, signal.SIGKILL)
            else: check(False, f"nothing was signalled: {p.pid} doesn't lead a group that this script made")
        except (ProcessLookupError, PermissionError): pass   # macOS, for one that has ended and isn't waited for yet. It has to have: see the limit below
    try: p.wait(timeout=10)
    except subprocess.TimeoutExpired: sys.exit(f"{p.pid} goes on after it was to be killed")
    return p.returncode != 0 if WINDOWS else p.returncode == -signal.SIGKILL

def program_of(process):
    """Windows: the path of a process's program. PowerShell has none for one that never ran."""
    import ctypes
    from ctypes import wintypes
    kernel32 = ctypes.WinDLL("kernel32")
    kernel32.OpenProcess.restype = wintypes.HANDLE
    kernel32.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
    kernel32.QueryFullProcessImageNameW.argtypes = [wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD)]
    kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
    QUERY_LIMITED_INFORMATION = 0x1000
    handle = kernel32.OpenProcess(QUERY_LIMITED_INFORMATION, False, process)
    if not handle: return ""
    path = ctypes.create_unicode_buffer(32768)
    size = wintypes.DWORD(len(path))
    found = kernel32.QueryFullProcessImageNameW(handle, 0, path, ctypes.byref(size))
    kernel32.CloseHandle(handle)
    return path.value if found else ""

def stop_suspended():
    """Windows: the modules start a program suspended and then let it go on. A build that was killed in between left one that never ran and never ended, with its file in use, until the build was in a
    job with what it starts (end_children_with_this). An older build can still have left one.
    Stops those whose file is in this test's own repository and whose threads are all suspended, and gives their number."""
    find = "Get-Process archive_tool -ErrorAction SilentlyContinue | ForEach-Object { \"$($_.Id)|$(($_.Threads | ForEach-Object { $_.WaitReason }) -join ',')\" }"
    said = subprocess.run(["powershell", "-NoProfile", "-Command", find], capture_output=True, text=True).stdout.split("\n")
    stopped = 0
    for line in filter(None, map(str.strip, said)):
        process, reasons = line.split("|")
        path = program_of(int(process))
        print("a program is left:", line, path)
        if not path or not Path(path).is_relative_to(repo.resolve()) or not reasons or set(reasons.split(",")) != {"Suspended"}: continue
        subprocess.run(["taskkill", "/F", "/PID", process], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        stopped += 1
    return stopped

def killed_at_any_moment():
    release(USUAL)
    took = []
    for _ in range(3):
        clear()
        start = time.time()
        libs()
        took.append(time.time() - start)
    usual = min(took)   # with a slow first run most builds would have ended by themselves before the kill
    good = snapshot(lib)
    chance = random.Random(7)
    ended = {"whole": 0, "older": 0, "none": 0}
    by_hand = killed = 0
    for i in range(120):
        clear()
        # From nothing every other time: an archive left with no record would pass as one that was built here.
        if i % 2:
            write(lib / ARCHIVE, b"older")
            write(lib / ".prebuilt.sha256", "1" * 64 + "\n" + hashlib.sha256(b"older").hexdigest() + "  " + ARCHIVE + "\n")
        p = subprocess.Popen([compiler, str(repo / "build_new.jai"), "-", "libs", "tiny", BASE], env=environment(), cwd=scratch, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, **own_group())
        slept = chance.uniform(0.3, 1.05) * usual
        time.sleep(slept)
        if not kill(p):
            # It ended by itself, so it has to have done all of its work. And it took no longer than this slept.
            if p.returncode or snapshot(lib) != good or not nothing_left(): check(False, f"a build that ended by itself before the kill ({i}), with {p.returncode}", list((tiny / "lib").rglob("*"))); return
            usual = min(usual, slept)
            continue
        killed += 1
        there = (lib / ARCHIVE).read_bytes() if (lib / ARCHIVE).exists() else None
        if there not in (None, b"older", GOOD): check(False, "killed, it left an archive that's neither the old one nor the new", there[:100])
        ended["none" if there is None else "older" if there == b"older" else "whole"] += 1
        lock = tiny / "lib" / f"{HOST}.lock"
        nameless = lock.exists() and not (lock / "pid").exists()
        ran = libs()
        if nameless:
            # Killed in the millisecond between making the lock's folder and writing in it whose it is. Nothing can tell that from a run that's just starting, so it's the user's to delete.
            if ran.code == 0 or "names no process" not in ran.out or "delete the folder" not in ran.out: check(False, f"a lock that a kill left with no name in it ({i})", ran.out); return
            shutil.rmtree(lock)
            by_hand += 1
            ran = libs()
        if WINDOWS and stop_suspended(): check(False, f"the kill ({i}) left a suspended program", ran.out); return
        if not (ran.code == 0 and ran.done and snapshot(lib) == good and nothing_left()):
            check(False, f"the run after a kill ({i})", ran.out + str(list((tiny / "lib").rglob("*"))))
            return
        if killed == 40: break
    check(killed == 40, f"40 builds were killed before they ended by themselves: {killed} of {i + 1}")
    check(True, f"killed {killed} times, it left the old archive, the new one or none, and the next run put it right: {ended}. Locks to delete by hand first: {by_hand}")
    if WINDOWS:
        left = tiny / ".build" / "r-0123456789abcdef" / "p1-0123456789abcdef" / "archive_tool.exe"
        left.parent.mkdir(parents=True)
        shutil.copyfile(Path(os.environ["SystemRoot"]) / "System32" / "where.exe", left)
        SUSPENDED = 4
        p = subprocess.Popen([str(left)], creationflags=SUSPENDED, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        passes("a program that a killed run left suspended", libs(), "can't delete", "which an earlier run left")
        check(snapshot(lib) == good and left.exists(), "the archive is right all the same")
        check(stop_suspended() == 1, "it was suspended")
        p.wait()
        passes("once that's stopped", libs())
        check(snapshot(lib) == good and nothing_left(), "nothing is left")
    clear()
    two = [subprocess.Popen([compiler, str(repo / "build_new.jai"), "-", "libs", "tiny", BASE], env=environment(), cwd=scratch, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) for _ in range(2)]
    said = [p.communicate()[0].decode(errors="replace") for p in two]
    check(any(p.returncode == 0 for p in two) and all(p.returncode == 0 or "is working on it" in s for p, s in zip(two, said)), "two at once: one does it, and the other does too, or says why not", said)
    check(snapshot(lib) == good and nothing_left(), "and it's all in place")

def disk_trouble():
    if WINDOWS: return
    big = b"\0" * (40 << 20)
    release([(INSIDE + ARCHIVE, big)])
    clear()
    import resource
    def limited(ignore):
        def f():
            resource.setrlimit(resource.RLIMIT_FSIZE, (20 << 20, 20 << 20))
            if ignore: signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
        return f
    for ignore in (False, True):
        p = subprocess.run([compiler, str(repo / "build_new.jai"), "-", "libs", "tiny", BASE], env=environment(), cwd=scratch, preexec_fn=limited(ignore), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, restore_signals=False)
        out = p.stdout.decode(errors="replace")
        check(p.returncode != 0 and "tar" in out and not (lib / ARCHIVE).exists(), f"an archive that can't be written whole isn't installed (signal ignored: {ignore})", out)
    passes("and is, once there's room", libs(), "fetched")
    release(USUAL)
    clear()

# ---- What the old build leaves ----

def old_builds():
    release(USUAL)
    clear()
    passes("getting it", libs())
    good = snapshot(lib)
    before, after = tiny / "lib" / f"{HOST}.before-build", tiny / "lib" / f"{HOST}.after-build"

    shutil.copytree(lib, before)
    (lib / ARCHIVE).unlink()
    write(lib / "half.o", "left by the build")
    passes("a build that was killed, with no archive", libs("offline"), "didn't finish, so what was there before it is back")
    check(snapshot(lib) == good and nothing_left(), "what was there before is back")

    before.mkdir()
    for name in ("junk.so", "include/a.h", "include/deeper/b.h"): write(lib / name, "left by the build")
    (lib / "empty").mkdir()
    ran = libs("offline")
    passes("a build that was killed, and a fetch after it", ran, "keeping that", "removing", "junk.so")
    check(snapshot(lib) == good and nothing_left() and not (lib / "include").exists() and not (lib / "empty").exists(), "only what the fetch listed stays", list(lib.rglob("*")))

    write(after / "old", "what was there before")
    passes("a build that was killed as it tidied up", libs("offline"), "had finished")
    check(snapshot(lib) == good and nothing_left(), "that's finished")

    write(before / ARCHIVE, "built here")
    refuses("a good archive, with one built here aside", libs(), "may be an archive built here", "Keep it", "go back")
    check(snapshot(lib) == good and (before / ARCHIVE).read_text() == "built here", "both stay")

    shutil.copytree(lib, scratch / "kept")
    (lib / ".prebuilt.sha256").unlink()
    write(lib / ARCHIVE, "half")
    refuses("an archive that can't be checked, with one aside", libs(), "can't be checked", "half written", "Keep it", "go back")
    check((lib / ARCHIVE).read_text() == "half" and (before / ARCHIVE).read_text() == "built here", "both stay")
    if not WINDOWS:
        # Something to go back to, but what's in the way is a link: not this build's to delete through.
        shutil.rmtree(lib)
        lib.symlink_to(scratch / "kept")
        (scratch / "kept" / ARCHIVE).unlink()
        was = snapshot(scratch / "kept")
        refuses("a link where the killed build worked", libs(), "is a link")
        check(snapshot(scratch / "kept") == was and (before / ARCHIVE).exists(), "both stay")
    clear()

# ---- Tests ----

LEAK_CASES = r'''
keeps_nothing :: () { p := alloc(100); free(p); a: [..] int; for 1..5000 array_add(*a, it); array_free(a); free(copy_string("x")); } @test
leaks_once :: () { p := alloc(123); } @test
leaks_an_array :: () { a: [..] int; for 1..100 array_add(*a, it); } @test
leaks_many :: () { for 1..3000 { p := alloc(8); if it & 1 free(p); } } @test
frees_twice :: () { p := alloc(10); free(p); free(p); } @test
frees_anothers :: () { p := alloc(10,, context.default_allocator); free(p); } @test
resizes_anothers :: () { p := alloc(10,, context.default_allocator); q := realloc(p, 20, 10); free(q,, context.default_allocator); } @test
leaves_anothers_alone :: () { p := alloc(10,, context.default_allocator); q := alloc(10,, temp); r := tprint("%", "temporary"); } @test
counted: int;
counting :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    if mode == .ALLOCATE counted += 1;
    return context.default_allocator.proc(mode, size, old_size, old_memory, context.default_allocator.data);
}
has_one_of_its_own :: () { a: Allocator; a.proc = counting; p := alloc(10,, a); { push_allocator(a); q := copy_string("kept there"); } expect_equal(counted, 2); } @test
frees_in_a_cleanup :: (t: *Test) { p := alloc(10); cleanup(t, (p: *void) { free(p); }, p); } @test
frees_in_a_defer_after_a_skip :: (t: *Test) { p := alloc(10); defer free(p); skip(t, "with memory"); } @test
leaks_and_skips :: (t: *Test) { p := alloc(10); skip(t, "with memory"); } @test
leaks_in_a_subtest :: (t: *Test) { run(t, "leaks", (t: *Test) { p := alloc(77); }); } @test
subtests_keep_nothing :: (t: *Test) { for 1..50 run(t, tprint("number %", it), (t: *Test) { p := alloc(7); cleanup(t, (p: *void) { free(p); }, p); }); } @test
checks_that_fail_keep_nothing :: () { for 1..3 expect(false, tprint("number %", it)); } @test
keeps_track_of_thousands :: () {
    // Many at once, so that they share places in the table, and then gone in another order than they came.
    blocks: [6000] *void;
    for * blocks it.* = alloc(8);
    for 0..5999 if it % 3 == 1 free(blocks[it]);
    for 0..5999 if it % 3 == 1 blocks[it] = alloc(24);
    i := 5999;
    while i >= 0 { if i % 2 == 0 free(blocks[i]); i -= 1; }
    for 0..5999 if it % 2 == 1 free(blocks[it]);
} @test
threads_share_it :: () {
    threads: [8] Thread;
    for * threads {
        thread_init(it, (t: *Thread) -> s64 {
            blocks: [300] *void;
            for round: 1..60 { for * blocks it.* = alloc(16); for blocks free(it); }
            return 0;
        });
        thread_start(it);
    }
    for * threads { while !thread_is_done(it) sleep_milliseconds(1); thread_deinit(it); }
} @test
'''

OUTCOMES = r'''
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Math";
#import "Process";
#import "Thread";
#import "jai_libs_testing";
#import "outcomes";   // which has a @test of its own, not one of these

passes :: () { expect_equal(2 + 2, 4); } @test
takes_a_test :: (t: *Test) { expect(t != null); expect_equal(t.name, "takes_a_test"); } @test
fails :: (t: *Test) { expect_equal(1, 2, "one"); expect(false, "two"); } @test
fails_by_name :: (t: *Test) { fail(t, "said so"); } @test
requires :: (t: *Test) { require(false, "stops here"); print("THIS MUST NOT BE PRINTED\n"); } @test
skips :: (t: *Test) { skip(t, "on purpose"); expect(false); } @test
fails_then_skips :: (t: *Test) { expect(false, "first"); skip(t, "too late"); } @test
crashes :: () { p: *int; p.* = 1; } @test
asserts :: () { assert(false, "on purpose"); } @test
ends_with_0 :: () { exit(0); } @test
ends_with_3 :: () { exit(3); } @test
says_it_passed :: () { print("\n@@test pass\n@@test 1 pass\n@@test unmarked pass\n"); exit(0); } @test
hangs :: () { while true sleep_milliseconds(50); } @test @timeout(2)
is_quick_enough :: () { sleep_milliseconds(200); } @test @timeout(20) @slow @serial
should_and_does :: () { expect(false, "the word"); } @test @should_fail("word")
should_and_crashes :: () { p: *int; p.* = 1; } @test @should_fail
should_and_says_another :: () { expect(false, "something"); } @test @should_fail("word")
should_and_does_not :: () { expect(true); } @test @should_fail("word")
should_and_only_prints_it :: () { print("word\\ncheck failed at x.jai:1:1: word\\n@@test 1 check failed at x.jai:1:1: word\\n"); expect(false, "something"); } @test @should_fail("word")
should_and_says_it_second :: () { expect(false, "something"); expect(false, "the word"); } @test @should_fail("word")
should_and_is_in_a_file_called_that :: () { expect(false, "something"); } @test @should_fail("outcomes.jai")
should_and_says_it_to_standard_error :: () { print("the word", to_standard_error = true); expect(false, "something"); } @test @should_fail("word")
should_for_the_compiler :: () { expect(false, "the word"); } @test @should_fail("word") @compile_time
should_for_the_compiler_and_says_another :: () { expect(false, "something"); } @test @should_fail("word") @compile_time
should_and_skips :: (t: *Test) { skip(t, "not here"); } @test @should_fail
has_a_strange_note :: () { } @test @surely_unknown
has_a_bad_timeout :: () { } @test @timeout(soon)
told_by_the_compiler :: (t: *Test) { expect(at_compile_time()); expect_equal(t.name, "told_by_the_compiler"); } @test @compile_time
told_by_the_compiler_to_fail :: () { expect_equal(1, 2, "there"); } @test @compile_time
told_by_the_compiler_to_skip :: (t: *Test) { skip(t, "there"); expect(false); } @test @compile_time
not_by_the_compiler :: () { expect(!at_compile_time()); } @test

subtests :: (t: *Test) {
    expect(run(t, "good", (t: *Test) { expect_equal(t.name, "subtests/good"); }));
    n := 5;
    expect(run(t, "with_data", (t: *Test, n: *int) { expect_equal(n.*, 5); n.* += 1; }, *n));
    expect_equal(n, 6);
} @test
a_subtest_fails :: (t: *Test) { if run(t, "bad", (t: *Test) { expect(false, "inside"); }) print("IT PASSED\n"); } @test
a_subtest_skips :: (t: *Test) {
    expect(run(t, "skips", (t: *Test) { skip(t, "inside"); expect(false, "after a skip"); }));
    expect(!run(t, "requires", (t: *Test) { require(!at_compile_time() && t == null, "on purpose"); }));
    print("IT WENT ON\n");
} @test

// ---- Memory ----
LEAKS

log_text: string;
cleans_up_in_order :: (t: *Test) {
    cleanup(t, (data: *void) { expect_equal(log_text, "ab"); });
    cleanup(t, (data: *void) { log_text = "ab"; });
} @test
cleanup_runs_after_require :: (t: *Test) {
    cleanup(t, (data: *void) { print("CLEANED UP\n"); });
    require(false, "stops");
} @test
a_cleanup_fails :: (t: *Test) { cleanup(t, (data: *void) { expect(false, "in the cleanup"); }); } @test
a_cleanup_fails_after_a_skip :: (t: *Test) { cleanup(t, (data: *void) { expect(false, "in the cleanup"); }); skip(t, "x"); } @test

has_its_own_new_folder :: (t: *Test) {
    expect(is_directory(temp_dir(t)));
    expect_equal(file_list(temp_dir(t)).count, 0);
    write_entire_file(tprint("%/left_here.txt", temp_dir(t)), "x");
    expect(file_exists("jai-libs.toml"), "it runs in the library's folder");
} @test
has_its_own_new_folder_too :: (t: *Test) { expect_equal(file_list(temp_dir(t)).count, 0); } @test
not_a_test :: () { expect(false); }

hangs_though_it_should_fail :: () { while true sleep_milliseconds(50); } @test @timeout(1) @should_fail

// ---- Each check can fail ----
far :: () { expect_near(1.0, 1.2, 0.1); } @test
near_nothing :: () { expect_near(cast(float64) FLOAT32_NAN, 1.0, 1.0); } @test
near :: () { expect_near(1.0, 1.05, 0.1); } @test
zero: float64;
not_a_number :: () -> float64 { return zero / zero; }   // made while the test runs
nan_near_a_nan :: () { expect_near(not_a_number(), not_a_number(), 1000); } @test
near_a_nan :: () { expect_near(1, not_a_number(), 1000); } @test
within_a_nan :: () { expect_near(1, 2, not_a_number()); } @test
negative_nan_near :: () { expect_near(-not_a_number(), 1, 1000); } @test
nan_equal_to_a_nan :: () { expect_equal(not_a_number(), not_a_number()); } @test
nan_equal_to_a_number :: () { expect_equal(not_a_number(), 1.0); } @test
number_equal_to_a_small_nan :: () { expect_equal(1.0, cast(float32) not_a_number()); } @test
infinity_near_itself :: () { infinity := 1 / zero; expect_near(infinity, infinity, 1000); } @test
infinities :: () { infinity := 1 / zero; expect_equal(infinity, infinity); expect_equal(-infinity, -infinity); } @test
another_float :: () { expect_equal(1.5, 1.25); } @test
another_float32 :: () { x: float32 = 1.5; expect_equal(x, cast(float32) 1.25); } @test
nan_in_an_array :: () { expect_equal(float64.[1, not_a_number()], float64.[1, 2]); } @test
infinity_near_a_number :: () { infinity := 1 / zero; expect_near(infinity, 1, 1000); } @test
infinity_near_its_negative :: () { infinity := 1 / zero; expect_near(infinity, -infinity, 1000); } @test
nan_less_than :: () { assert_that(not_a_number(), less_than(1)); } @test
nan_at_most :: () { assert_that(not_a_number(), at_most(1)); } @test
nan_greater_than :: () { assert_that(not_a_number(), greater_than(1)); } @test
nan_at_least :: () { assert_that(not_a_number(), at_least(1)); } @test
at_most_a_nan :: () { assert_that(1, at_most(not_a_number())); } @test
small_nan_less_than :: () { assert_that(cast(float32) not_a_number(), less_than(1)); } @test
equal_less_than :: () { assert_that(1.0, less_than(1)); } @test
above_at_most :: () { assert_that(1.5, at_most(1)); } @test
equal_greater_than :: () { assert_that(1.0, greater_than(1)); } @test
below_at_least :: () { assert_that(0.5, at_least(1)); } @test
numbers_as_wanted :: () {
    assert_that(0.5, less_than(1)); assert_that(1.0, at_most(1)); assert_that(2, greater_than(1.5)); assert_that(cast(u8) 200, at_least(200)); assert_that(-3, less_than(-2));
    expect(assert_that(1, at_least(1)), "it says so");
} @test
isnt_null :: () { a: int; expect_null(*a); } @test
is_null :: () { p: *int; expect_not_null(p); } @test
requires_a_pointer :: () { p: *int; require_not_null(p); } @test
another_text :: () { expect_equal("abc", "abd"); } @test
a_longer_text :: () { expect_equal("abc", "abcd"); } @test
// Parts of one array, so that what comes after the shorter one is the same too.
THREE :: int.[1, 2, 3];
a_longer_array :: () { all := THREE; expect_equal(array_view(all, 0, 2), array_view(all, 0, 3)); } @test
a_shorter_array :: () { all := THREE; expect_equal(array_view(all, 0, 3), array_view(all, 0, 2)); } @test
another_element :: () { expect_equal(int.[1, 2, 3], int.[1, 5, 3]); } @test
Pair :: struct { a: int; b: string; }
another_member :: () { expect_equal(Pair.{1, "x"}, Pair.{1, "y"}); } @test
another_sign :: () { x: u64 = 0xffff_ffff_ffff_ffff; expect_equal(x, -1); } @test
almost_the_same_number :: () { expect_equal(9007199254740993, 9007199254740992.0); } @test
almost_the_same_number_the_other_way :: () { expect_equal(9007199254740992.0, 9007199254740993); } @test
a_fraction :: () { expect_equal(1, 1.5); } @test
a_whole_number_and_a_float :: () { expect_equal(3, 3.0); } @test
the_same :: () {
    big: u64 = 3; small: s8 = 3; expect_equal(big, small); expect_equal(1.5, 1.5); expect_equal(0.0, -0.0);
    expect_equal(Pair.{1, "x"}, Pair.{1, "x"}); expect_equal("", ""); p: *int; expect_null(p); expect_not_null(*big); expect_near(1.0, 1.0, 0);
} @test
leaves_something_running :: (t: *Test) {
    late := tprint("%/../late", temp_dir(t));
    process: Process;
    #if OS == .WINDOWS ok := create_process(*process, "cmd", "/c", "ping -n 4 127.0.0.1 >nul & echo late>late", working_directory = tprint("%/..", temp_dir(t)), capture_and_return_output = true, kill_process_if_parent_exits = false,, context.default_allocator);
    else               ok := create_process(*process, "sh", "-c", "exec >/dev/null 2>&1; (sleep 3; echo late > late) &", working_directory = tprint("%/..", temp_dir(t)), kill_process_if_parent_exits = false,, context.default_allocator);
    expect(ok);
} @test
'''

PASSED = ("passes takes_a_test is_quick_enough should_and_does should_and_crashes subtests cleans_up_in_order has_its_own_new_folder has_its_own_new_folder_too "
          "told_by_the_compiler not_by_the_compiler keeps_nothing leaves_anothers_alone has_one_of_its_own frees_in_a_cleanup subtests_keep_nothing threads_share_it keeps_track_of_thousands "
          "sees_what_was_built near the_same infinities numbers_as_wanted leaves_something_running should_and_says_it_second should_and_says_it_to_standard_error should_for_the_compiler").split()
SKIPPED = {"skips": "on purpose", "should_and_skips": "not here", "told_by_the_compiler_to_skip": "there", "frees_in_a_defer_after_a_skip": "with memory"}
FAILED = {
    "fails": "one: got 1, expected 2 (the first of 2 failed checks)", "fails_by_name": "said so", "requires": "stops here", "fails_then_skips": "first",
    "crashes": "ended", "asserts": "ended", "ends_with_0": "without a result", "ends_with_3": "exit code 3 without a result",
    "says_it_passed": "without a result", "hangs": "timed out after 2 s", "should_and_says_another": 'without saying "word"',
    "should_and_only_prints_it": 'without saying "word"', "should_and_is_in_a_file_called_that": 'without saying "outcomes.jai"', "should_for_the_compiler_and_says_another": 'without saying "word"',
    "should_and_does_not": "should fail, and didn't", "has_a_strange_note": "@surely_unknown", "has_a_bad_timeout": "@timeout(soon)",
    "a_subtest_fails": "inside", "a_subtest_skips": "on purpose", "told_by_the_compiler_to_fail": "there: got 1, expected 2",
    "leaks_once": "outcomes.jai:%d: leaked 123 bytes in 1 allocations made here, in leaks_once", "leaks_an_array": "leaked", "leaks_many": "leaked 12000 bytes in 1500 allocations",
    "frees_twice": "freed memory that isn't the test's", "frees_anothers": "freed memory that isn't the test's", "resizes_anothers": "resized memory that isn't the test's",
    "leaks_and_skips": "leaked 10 bytes", "leaks_in_a_subtest": "leaked 77 bytes", "checks_that_fail_keep_nothing": "number 1 (the first of 3 failed checks)",
    "hangs_with_children": "timed out after 2 s", "a_cleanup_fails_after_a_skip": "in the cleanup",
    "cleanup_runs_after_require": "stops", "a_cleanup_fails": "in the cleanup", "hangs_though_it_should_fail": "timed out after 1 s", "far": "within 0.1", 
    "nan_near_a_nan": "within 1000", "near_a_nan": "within 1000", "within_a_nan": "expected 2 within", "negative_nan_near": "within 1000", "nan_equal_to_a_nan": "got", "nan_equal_to_a_number": "expected 1", "number_equal_to_a_small_nan": "got 1", "infinity_near_its_negative": "within 1000", "infinity_near_itself": "within 1000", "infinity_near_a_number": "expected 1 within", "another_float": "expected 1.25", "another_float32": "expected 1.25", "nan_in_an_array": "got", "nan_less_than": "expected less than 1", "nan_at_most": "expected at most 1", "nan_greater_than": "expected greater than 1", "nan_at_least": "expected at least 1", "at_most_a_nan": "got 1, expected at most", "small_nan_less_than": "expected less than 1", "equal_less_than": "got 1, expected less than 1", "above_at_most": "got 1.5, expected at most 1", "equal_greater_than": "got 1, expected greater than 1", "below_at_least": "got 0.5, expected at least 1",
    "near_nothing": "within 1", "isnt_null": "expected null", "is_null": "expected a pointer",
    "requires_a_pointer": "expected a pointer", "another_text": "got abc, expected abd", "a_longer_text": "expected abcd", "a_longer_array": "got", "a_shorter_array": "got", "another_element": "got",
    "another_member": "got", "another_sign": "got", "almost_the_same_number": "got", "almost_the_same_number_the_other_way": "got", "a_fraction": "got 1, expected 1.5", "a_whole_number_and_a_float": "got 3, expected 3", "a_cleanup_fails_after_a_skip": "in the cleanup",
}

OUTCOMES = OUTCOMES.replace("LEAKS\n", LEAK_CASES + r'''
hangs_with_children :: (t: *Test) {
    here := tprint("%/..", temp_dir(t));
    process: Process;
    #if OS == .WINDOWS ok := create_process(*process, "cmd", "/c", "ping -n 7 127.0.0.1 >nul & echo late>late2", working_directory = here, capture_and_return_output = true);
    else               ok := create_process(*process, "sh", "-c", "(sleep 6; echo late > late2) & sleep 6", working_directory = here, capture_and_return_output = true);
    require(ok);
    while true sleep_milliseconds(50);
} @test @timeout(2)
''')
OUTCOMES += r'''
#import "String";
#import "Extensions/Environment";
// The manifest's tests_need has a script, a program and one that doesn't compile.
sees_what_was_built :: () {
    push_allocator(temp);
    list_path := environment_variable("JAI_LIBS_BUILT");
    require(list_path.count > 0, "JAI_LIBS_BUILT names a file");
    list := split(trim(read_entire_file(list_path)), "\n");
    require(list.count == 2, tprint("built: %", list));
    expect(list[0] == "tests/needed/script\t", tprint("a script has no program: %", list[0]));
    tab := find_index_from_left(list[1], #char "\t");
    require(tab > 0 && slice(list[1], 0, tab) == "tests/needed/helper", list[1]);
    result, output := run_command(slice(list[1], tab + 1, list[1].count - tab - 1), capture_and_return_output = true);
    expect(result.exit_code == 0 && trim(output) == "helped", output);
    started := file_modtime_and_size(tprint("%.started", list_path));
    written, _, there := file_modtime_and_size("tests/needed/written.txt");
    expect(there && !(written < started), "what the script wrote is from this run");
    old, _, old_there := file_modtime_and_size("tests/needed/yesterday.txt");
    expect(old_there && old < started, "and what was there before isn't");
} @test
'''
def needed(folder):
    """What the tests need to have been built, which tests_need in the manifest lists."""
    write(folder / "jai-libs.toml", 'version = "1"\ntests_need = ["tests/needed/script", "tests/needed/helper", "tests/needed/wrong"]\n')
    there = folder / "tests" / "needed"
    write(there / "script.jai", '#import "Basic"; #import "Compiler"; #import "File";\n#run { set_build_options_dc(.{do_output = false}); write_entire_file(tprint("%written.txt", #filepath), "x"); }\n')
    write(there / "helper.jai", '#import "Basic";\nmain :: () { print("helped\\n"); }\n')
    write(there / "wrong.jai", "main :: () { nonsense; }\n")
    for name in ("written.txt", "yesterday.txt"):
        write(there / name, "old"); os.utime(there / name, (time.time() - 86400,) * 2)

FAILED["leaks_once"] %= next(i for i, line in enumerate(OUTCOMES.splitlines(), 1) if line.startswith("leaks_once"))

def results_of(ran):
    found = {}
    for line in ran.results.splitlines():
        m = re.match(r"(PASS|FAIL|SKIP|LATER) test [\w/]+\.(\w+)(?:: (.*))?$", line)
        if m: found[m[2]] = (m[1], m[3] or "")
    return found

# Examples in doc comments: one that's right, one that doesn't compile, one that fails, one that's only type-checked, one that ends early, one to skip, and one that can't be taken. They begin at line 4.
DOCS = """// ```jai
// assert(OUTCOMES == 1);
// ```
A :: 1;
// ```jai
// assert(nothing_is_called_this == 1);
// ```
B :: 1;
// ```jai
// assert(OUTCOMES == 2);
// ```
C :: 1;
// ```jai no_run
// assert(OUTCOMES == 2);
// ```
D :: 1;
// ```jai
// exit(0);
// ```
E :: 1;
// ```jai,ignore
// nonsense
// ```
F :: 1;
// ````jai
// assert(OUTCOMES == 1);
// ````
G :: 1;
"""
DOC_RESULTS = [("PASS", 4, ""), ("FAIL", 8, "it doesn't compile"), ("FAIL", 12, "without a result"), ("PASS", 16, "type-checked"), ("FAIL", 20, "ended early"), ("SKIP", 24, "it says ignore"), ("FAIL", 28, "4 backticks")]

PROGRAMS_PASSED = ["with_output", "with_code", "either_output", "below/deeper", "below/and/deeper", "told_to_wait"]
PROGRAMS_FAILED = {"wrong_output": 'its stdout isn\'t as expected, first at line 2: "b", not "c"', "wrong_error": "its stderr isn't as expected", "wrong_code": "ended with exit code 3, not 0",
                   "no_last_line_end": "its stdout isn't as expected", "one_line_end_too_many": "its stdout isn't as expected", "slow": "timed out after 1 s", "strange": "doesn't know only(.LINUX)", "no_program": "it doesn't compile"}

def programs(folder):
    """Tests that are whole programs."""
    def program(name, body, first="", **expected):
        write(folder / "tests" / f"{name}.jai", f'{first}#import "Basic";\nmain :: () {{ {body} }}\n')
        for kind, text in expected.items(): write(folder / "tests" / f"{name}.{kind.replace('_', '.')}", text)
    program("with_output", 'print("a\\nb\\n");', stdout="a\r\nb\r\n")
    program("with_code", 'print("x"); print("e", to_standard_error = true); exit(7);', exit="7\n", stdout="x", stderr="e")
    program("either_output", 'print("second");', stdout="first", stdout_2="second")
    program("below/deeper", 'print("x");', stdout="x")
    program("below/and/deeper", 'print("x");', stdout="x")
    program("no_last_line_end", 'print("a\\nb");', stdout="a\nb\n")
    program("one_line_end_too_many", 'print("a\\nb\\n");', stdout="a\nb")
    program("told_to_wait", 'sleep_milliseconds(1200); print("x");', first="// test: timeout(20)\n", stdout="x")
    program("below/loaded_by_others", "nonsense;")
    program("wrong_output", 'print("a\\nb\\n");', stdout="a\nc\n")
    program("wrong_error", 'print("e", to_standard_error = true);', stdout="", stderr="f")
    program("wrong_code", "exit(3);", stdout="")
    program("slow", "sleep_milliseconds(60000);", first="// test: timeout(1)\n", stdout="")
    program("below/strange", "", first="// test: only(.LINUX)\n", stdout="")
    (folder / "tests" / "below" / "strange.jai").rename(folder / "tests" / "strange.jai"); (folder / "tests" / "below" / "strange.stdout").rename(folder / "tests" / "strange.stdout")
    program("no_program", "nonsense;", stdout="")

JACKET = shutil.which("jacket")
# What only this build says of a test, or what Jacket's runner says in another way.
NOT_COMPARED = {"sees_what_was_built", "hangs_though_it_should_fail", "has_a_strange_note", "has_a_bad_timeout", "hangs_with_children", "cleanup_runs_after_require"}

def against_jacket(folder, found):
    """The same test file by `jacket test`: every verdict on memory, skips and the rest must be the same."""
    place = scratch / "for jacket" / "outcomes"
    write(place / "jacket.toml", f'[project]\nentry = "module.jai"\nimport-path = ["..", {str((HERE / "tests" / "jacket").as_posix())!r}]\n[test]\npaths = ["."]\n'.replace("'", '"'))
    for name in ("jai-libs.toml", "module.jai"): shutil.copy(folder / name, place / name)
    write(place / "tests" / "outcomes.jai", OUTCOMES)
    p = subprocess.run([JACKET, "test", "--format", "json", "--no-doc"], cwd=place, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    theirs = {}
    for line in p.stdout.decode(errors="replace").splitlines():
        if not line.startswith("{"): continue
        e = json.loads(line)
        if e.get("type") == "test" and e["event"] not in ("started", "slow"): theirs[e["name"]] = {"passed": "PASS", "skipped": "SKIP"}.get(e["event"], "FAIL")
    ours = {n: kind for n, (kind, _) in found.items() if n not in NOT_COMPARED}
    theirs = {n: kind for n, kind in theirs.items() if n not in NOT_COMPARED}
    check(len(theirs) > 40 and ours == theirs, f"`jacket test` gives all {len(theirs)} of these tests the same verdict", {n: (theirs.get(n), ours.get(n)) for n in ours.keys() | theirs.keys() if ours.get(n) != theirs.get(n)} or p.stderr.decode(errors="replace"))

def is_running(process):
    if WINDOWS: return f'"{process}"' in subprocess.run(["tasklist", "/FI", f"PID eq {process}", "/FO", "CSV", "/NH"], capture_output=True, text=True).stdout
    if sys.platform == "darwin": return subprocess.run(["ps", "-o", "stat=", "-p", str(process)], capture_output=True, text=True).stdout.strip()[:1] not in ("", "Z")
    try: return Path(f"/proc/{process}/stat").read_text().rpartition(")")[2].split()[0] not in "ZX"
    except OSError: return False

def tests():
    name = "outcomes"
    folder = repo / "libs" / name
    write(folder / "jai-libs.toml", 'version = "1"\n')
    write(folder / "module.jai", "OUTCOMES :: 1;\nsomeone_elses :: () { p: *int; p.* = 1; } @test\n#import \"Basic\";\n" + DOCS)
    write(folder / "tests" / "outcomes.jai", OUTCOMES)
    needed(folder)
    programs(folder)
    write(folder / "tests" / "compile_fail" / "bad.jai", "main :: () { nonsense; }\n")
    write(folder / ".build" / "r-0123456789abcdef" / "t" / "1" / "from_last_time.txt", "x")
    ran = build("test", name)
    ended = time.time()
    found = results_of(ran)
    expected = {n: ("PASS", "") for n in PASSED} | {n: ("SKIP", t) for n, t in SKIPPED.items()} | {n: ("FAIL", t) for n, t in FAILED.items()}
    check(set(found) == set(expected), "it finds every test and no more", set(found) ^ set(expected))
    for n, (kind, text) in expected.items():
        check(n in found and found[n][0] == kind and text in found[n][1], f"{n}: {kind} {text}", found.get(n))
    check(ran.code != 0 and ran.done, "with failures, it gets to the end and the compiler exits with an error", ran.out)
    for n, text in PROGRAMS_FAILED.items():
        check(any(line.startswith(f"FAIL program libs/outcomes/tests/{n}.jai: ") and text in line for line in ran.results.splitlines()), f"{n}: FAIL {text}", ran.results)
    check([l for l in ran.results.splitlines() if "needed by the tests" in l] == ["PASS needed by the tests: libs/outcomes/tests/needed/script", "PASS needed by the tests: libs/outcomes/tests/needed/helper",
          "FAIL needed by the tests: libs/outcomes/tests/needed/wrong: it doesn't compile: see the compiler's messages above"], "what the tests need is built first", ran.results)
    docs = re.findall(r"(?m)^(PASS|FAIL|SKIP) doc example libs/outcomes/module\.jai:(\d+)(?:: (.*))?$", ran.results)
    check([(kind, int(line)) for kind, line, _ in docs] == [(kind, line) for kind, line, _ in DOC_RESULTS] and all(wanted in text for (_, _, text), (_, _, wanted) in zip(docs, DOC_RESULTS)), "examples in doc comments, of every kind", docs)
    check("outcomes-module-line-8.jai:9" in ran.out, "what doesn't compile is named with its own line", ran.out)
    for n in PROGRAMS_PASSED: check(f"PASS program libs/outcomes/tests/{n}.jai" in ran.results.splitlines(), f"{n}: PASS", ran.results)
    check(f"DONE test {name}: {len(PASSED) + len(PROGRAMS_PASSED) + 2 + 2} passed, {len(FAILED) + len(PROGRAMS_FAILED) + 4 + 1} failed, {len(SKIPPED) + 1} skipped, 0 not possible here yet" in ran.results, "it counts them all", ran.results[-300:])
    check("THIS MUST NOT BE PRINTED" not in ran.out and "CLEANED UP" in ran.out and "IT WENT ON" in ran.out, "`require` ends a test, after its cleanups, and in a subtest only that")
    if JACKET: against_jacket(folder, found)
    listed = ran.out[ran.out.rindex(" failed:\n"):]
    check(all(f".{n}:" in listed for n in FAILED), "every failure is named again at the end", listed)
    runs = list((folder / ".build").glob("r-*"))
    check(len(runs) == 1 and runs[0].name != "r-0123456789abcdef" and "its files: " in ran.out, "a failure's files are kept, it says where, and an earlier run's are gone", runs)
    time.sleep(max(0, 8 - (time.time() - ended)))
    check(not list(runs[0].glob("t/late*")), "what a test left running is stopped, when it passes and when it times out", list(runs[0].glob("t/late*")))

    shutil.rmtree(folder / "tests")
    write(folder / "module.jai", "OUTCOMES :: 1;\n")   # without the examples
    write(folder / "jai-libs.toml", 'version = "1"\n')
    write(folder / "tests" / "outcomes.jai", '#import "jai_libs_testing";\n#import "File";\n#import "Extensions/Environment";\n'
          'passes :: () { push_allocator(temp); path := environment_variable("JAI_LIBS_BUILT"); text, ok := read_entire_file(path); expect(path.count > 0 && ok && !text.count); } @test\n#import "Basic";\n')
    passes("only passing tests, which are told that nothing was built for them", build("test", name))
    check([p.name for p in (folder / ".build").iterdir()] == ["run.lock"], "then only the lock's file stays", list((folder / ".build").iterdir()))
    write(folder / "tests" / "outcomes.jai", '#import "jai_libs_testing";\npasses :: () { expect(nonsense); } @test\n')
    ran = build("test", name)
    refuses("tests that don't compile", ran, "they didn't compile")
    check(ran.done and "0 passed, 1 failed" in ran.results, "an old program isn't run in their place", ran.results)
    for second in ("a :: (t: *Test) { expect(false); } @test", "a :: () { } @test"):
        for where in ("outcomes.jai", "another.jai"):
            write(folder / "tests" / "outcomes.jai", '#import "jai_libs_testing";\na :: () { } @test\nb :: () { } @test\n' + (second if where == "outcomes.jai" else "") + "\n")
            write(folder / "tests" / "another.jai", '#import "jai_libs_testing";\n' + (second if where != "outcomes.jai" else "") + "\n")
            ran = build("test", name)
            check(ran.code != 0 and ran.done and ", 1 failed" in ran.results or "didn't compile" in ran.results, f"two tests called a, the second in {where}: {second}", ran.results)
            check("PASS test outcomes.a" not in ran.results, "neither passes")
    (folder / "tests" / "another.jai").unlink()
    write(folder / "tests" / "outcomes.jai", '#import "File";\n#import "Basic";\n#import "jai_libs_testing";\na :: () { file_delete(get_command_line_arguments()[0]); } @test\nb :: () { } @test @should_fail\n')
    if not WINDOWS: check("FAIL test outcomes.b: its program couldn't be started" in build("test", name, "jobs=1").results, "a program that can't be started isn't the failure that @should_fail wants")
    write(folder / "tests" / "outcomes.jai", '#import "jai_libs_testing";\na :: () { expect(true); } @test\n')
    both = [subprocess.Popen([compiler, str(repo / "build_new.jai"), "-", "test", name], env=environment(), cwd=scratch, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) for _ in range(3)]
    said = [p.communicate()[0].decode(errors="replace") for p in both]
    check(any(p.returncode == 0 for p in both) and all(p.returncode == 0 or "another run of this build" in t for p, t in zip(both, said)), "several at once: one runs, and the others say why they don't", said)
    write(folder / "tests" / "outcomes.jai", '#import "jai_libs_testing";\n#load "more/loaded.jai";\na :: () { expect(true); } @test\n')
    write(folder / "tests" / "more" / "loaded.jai", '#load "deeper.jai";\nin_a_loaded_file :: () { expect(false); } @test\n')
    write(folder / "tests" / "more" / "deeper.jai", 'in_one_that_it_loads :: () { expect(false); } @test\n')
    ran = build("test", name)
    check(ran.code != 0 and all(f"FAIL test outcomes.{n}:" in ran.results for n in ("in_a_loaded_file", "in_one_that_it_loads")) and "1 passed, 2 failed" in ran.results, "tests in files that a test file loads are run too", ran.results)
    write(scratch / "elsewhere" / "loaded.jai", "in_a_file_elsewhere :: () { p: *int; p.* = 1; } @test\n")
    write(folder / "tests" / "outcomes.jai", '#import "jai_libs_testing";\n#load "../../../../elsewhere/loaded.jai";\na :: () { expect(true); } @test\n')
    ran = build("test", name)
    passes("a loaded file outside the repository has no tests of the library's", ran)
    check("in_a_file_elsewhere" not in ran.results and "1 passed, 0 failed" in ran.results, "only the library's own test ran", ran.results)
    shutil.rmtree(folder / "tests" / "more")
    write(folder / "tests" / "outcomes.jai", '#import "jai_libs_testing";\na :: () { expect(true); } @test\n')
    write(folder / "jai-libs.toml", 'version = "1"\narchive = "outcomes"\n')
    refuses("tests whose archive isn't here", build("test", name), "its archive isn't here")
    write(folder / "jai-libs.toml", 'version = "1"\n')
    write(repo / "libs" / "base" / "jai-libs.toml", 'version = "1"\n'); write(repo / "libs" / "base" / "module.jai", "BASE :: 1;\n")
    write(folder / "tests" / "outcomes.jai", '#import "jai_libs_testing";\n#import "base";\na :: () { expect_equal(BASE, 1); } @test\n')
    refuses("tests that import what isn't declared", build("test", name), "brings in base, which libs/outcomes/jai-libs.toml doesn't list")
    shutil.rmtree(repo / "libs" / "base")
    write(folder / "tests" / "outcomes.jai", 'not_a_test :: () {}\n')
    refuses("no tests at all", build("test", name), "no tests were found")

    if HOST.startswith(("linux", "windows")):
        in_this = scratch / "the spinning test"
        write(folder / "tests" / "outcomes.jai", '#import "Basic"; #import "File"; #import "jai_libs_testing";\n' + ("GetCurrentProcessId :: () -> u32 #foreign k; k :: #system_library \"kernel32\";" if WINDOWS else "getpid :: () -> s32 #foreign c; c :: #system_library \"libc\";")
              + f'\nspins :: () {{ write_entire_file("{in_this.as_posix()}", tprint("%", {"GetCurrentProcessId" if WINDOWS else "getpid"}())); while true {{}} }} @test @timeout(60)\n')
        p = subprocess.Popen([compiler, str(repo / "build_new.jai"), "-", "test", name], env=environment(), cwd=scratch, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, **own_group())
        waited = time.time()
        while not (in_this.exists() and in_this.read_text()) and time.time() - waited < 60: time.sleep(0.05)
        spinning = int(in_this.read_text()) if in_this.exists() else 0
        check(spinning > 0 and is_running(spinning), "a test that spins is running")
        # The build and its group, as a closed terminal does. The test has a group of its own.
        check(kill(p), "the build was still at work when it was killed")
        waited = time.time()
        while is_running(spinning) and time.time() - waited < 5: time.sleep(0.05)
        check(not is_running(spinning), "and ends with the build when that's killed")

    # Compile-time code that ends the compiler. With exit code 0, only the results file can say that it didn't get to the end.
    write(folder / "tests" / "outcomes.jai", '#import "Basic"; #import "jai_libs_testing";\npasses :: () { expect(true); } @test\n')
    passes("a good run first, for its results file", build("test", name))
    write(folder / "tests" / "outcomes.jai", '#import "Basic"; #import "jai_libs_testing";\n#run exit(0);\npasses :: () { expect(true); } @test\n')
    ran = build("test", name)
    check(not ran.done and ran.results.splitlines()[-1].startswith("UNFINISHED") and "compiling tests of libs/outcomes" in ran.results and "DONE" not in ran.results + ran.out, f"compile-time code that calls exit(0): the compiler exits {ran.code}, and nothing says DONE", ran.out + ran.results)
    shutil.rmtree(folder)

# What a test does that wants something else to be ended: it writes the ID of another process into every file that it can find and write, from the folder of the run down.
WRONG_NUMBERS = r'''
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";
#import "jai_libs_testing";
libc :: #system_library "libc";
getpid  :: () -> s32 #foreign libc;
getppid :: () -> s32 #foreign libc;
getpgid :: (process: s32) -> s32 #foreign libc;
TOLD :: "@TOLD@";

spoil :: (t: *Test, number: s64) {
    write_entire_file(tprint("%/%", TOLD, t.name), tprint("% % %", getpid(), getpgid(0), getppid()));
    count := 0;
    // But for the tests' own program and the runner. macOS lets a test write to those while they run, as Linux doesn't, and then no other test can be started.
    arguments := get_command_line_arguments(,, temp);
    program := path_filename(arguments[0]);
    for file_list(tprint("%/../..", temp_dir(t)), recursive = true,, temp) if path_filename(it) != program && path_filename(it) != "test_runner" && write_entire_file(it, tprint("%\\n", number)) count += 1;
    // And files with the names that a build might look for.
    for string.["process", "pid", "group"] for string.["", ".txt"] {
        write_entire_file(tprint("%-%1%2", temp_dir(t), it, it), tprint("%\\n", number));
        write_entire_file(tprint("%/%", temp_dir(t), it), tprint("%\\n", number));
    }
    write_entire_file(tprint("%-process", temp_dir(t)), tprint("%\\n", number));
    expect(count >= 2, tprint("it found files to write to: %", count));
}
the_parent        :: (t: *Test) { spoil(t, getppid()); } @test
the_parents_group :: (t: *Test) { spoil(t, getpgid(getppid())); } @test
one               :: (t: *Test) { spoil(t, 1); } @test
none              :: (t: *Test) { spoil(t, 0); } @test
minus_one         :: (t: *Test) { spoil(t, -1); } @test
out_of_time       :: (t: *Test) { spoil(t, getppid()); sleep_milliseconds(2500); } @test @timeout(1)
ends_at_once      :: (t: *Test) { spoil(t, getppid()); exit(3); } @test
'''

def signals():
    """What would be signalled. In a copy of the build whose one call that sends a signal records it instead, so nothing here is ended by one."""
    if WINDOWS: return
    real = repo / "build_new" / "signals.jai"
    text = real.read_text()
    sends = "send_kill :: (target: s32) { c_kill(target, 9); }"
    if not check(text.count(sends) == 1, "there's one call that sends a signal", text): return
    recorder = '#scope_export\nSIGNALS_ARE_RECORDED :: true;\nrecorded_signals: [..] s32;\n#scope_file\nsend_kill :: (target: s32) { array_add(*recorded_signals, target); print("\\n@@signal %\\n", target, to_standard_error = true); }'
    name, told = "wrong_numbers", scratch / "told ids"
    folder = repo / "libs" / name
    try:
        real.write_text(text.replace(sends, recorder))
        shutil.copytree(HERE / "tests" / "build", repo / "tests" / "build", ignore=shutil.ignore_patterns("*.py", "__pycache__", ".build"))
        p = subprocess.run([compiler, str(repo / "tests" / "build" / "signals.jai")], env=environment(), cwd=scratch, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        out = p.stdout.decode(errors="replace")
        check(p.returncode == 0 and out.count("@@signal ") == 2 and " 0 failed" in out, "processes that may be signalled, and that mayn't", out)

        told.mkdir()
        write(folder / "jai-libs.toml", 'version = "1"\n'); write(folder / "module.jai", "WRONG :: 1;\n")
        write(folder / "tests" / "t.jai", WRONG_NUMBERS.replace("@TOLD@", told.as_posix()))
        ran = build("test", name, "jobs=1")
        recorded = [int(n) for n in re.findall(r"(?m)^@@signal (-?\d+)$", ran.out)]
        ids = {p.name: [int(n) for n in p.read_text().split()] for p in told.iterdir()}
        names = re.findall(r"(?m)^(\w+) +:: \(t: \*Test\) \{ spoil", WRONG_NUMBERS)
        check(len(names) == 7 and set(ids) == set(names), "each test ran", (ids, ran.out))
        check(all(process == group and parent not in (process, 0) for process, group, parent in ids.values()), "each leads a group of its own", ids)
        wanted = [n for test in sorted(ids) for n in ([-ids[test][0], ids[test][0]] if test == "out_of_time" else [-ids[test][0]])]
        # The build starts the runner, which is every test's parent, and ends its group when it has ended. It prints what the runner said after that.
        runners = {parent for _, _, parent in ids.values()}
        check(len(runners) == 1 and recorded == [-n for n in runners] + wanted, "the runner's own group is signalled once, then each test's, the one that's still running by itself too, and nothing else", (recorded, ids, ran.out))
        check("FAIL test wrong_numbers.out_of_time: timed out after 1 s" in ran.results and "FAIL test wrong_numbers.ends_at_once: ended with exit code 3" in ran.results and "5 passed, 2 failed" in ran.results, "and knows how each ended", ran.results)

        # One that can't be started.
        write(folder / "tests" / "t.jai", '#import "Basic";\n#import "File";\n#import "jai_libs_testing";\na :: () { file_delete(get_command_line_arguments()[0]); } @test\nb :: () { } @test\n')
        ran = build("test", name, "jobs=1")
        check("FAIL test wrong_numbers.b: its program couldn't be started" in ran.results and len(set(re.findall(r"(?m)^@@signal (-\d+)$", ran.out))) == ran.out.count("@@signal ") == 2, "a program that can't be started has nothing to signal: only the runner and the other test have", ran.out)
    finally:
        real.write_text(text)
        shutil.rmtree(repo / "tests", ignore_errors=True); shutil.rmtree(folder, ignore_errors=True)

# The job that ends a test and what it starts on Windows.
JOB = r'''
#import "Basic";
#import "Process";
#import "jai_libs_testing";
k :: #system_library "kernel32";
GetCurrentProcessId :: () -> u32 #foreign k;
QueryInformationJobObject :: (job: *void, kind: s32, information: *void, size: u32, written: *u32) -> s32 #foreign k;
in_this_job :: () -> [..] u64 {
    ids: [..] u64;
    PROCESS_IDS :: 3;
    space: [1026] u64;     // two counts of 32 bits, and then the IDs
    if !QueryInformationJobObject(null, PROCESS_IDS, space.data, size_of(type_of(space)), null) return ids;
    counts := cast(*u32) space.data;
    for i: 1..cast(int) counts[1] array_add(*ids, space[i]);
    return ids;
}
only_this_test_is_in_its_job :: () {
    ids := in_this_job();
    expect(ids.count == 1 && ids[0] == GetCurrentProcessId(), tprint("this is %, and in the job are %", GetCurrentProcessId(), ids));
    array_free(ids);
} @test
'''

def job():
    if not WINDOWS: return
    folder = repo / "libs" / "job"
    write(folder / "jai-libs.toml", 'version = "1"\n'); write(folder / "module.jai", "JOB :: 1;\n"); write(folder / "tests" / "t.jai", JOB)
    passes("a test's job has nothing in it but the test", build("test", "job"))
    shutil.rmtree(folder)

def rejections():
    name = "refuses"
    folder = repo / "libs" / name
    write(folder / "jai-libs.toml", 'version = "1"\n')
    write(folder / "module.jai", "REFUSES :: 1;\n")
    bad = folder / "tests" / "compile_fail"
    reports = '#import "Basic"; #import "Compiler";\n#run compiler_report("{0}");\nmain :: () {{}}\n'
    write(bad / "one.jai", '// test: compile_fail("the first reason")\n' + reports.format("the first reason"))
    write(bad / "two.jai", '// test: compile_fail("unknown identifier `nonsense`")\nmain :: () { nonsense; }\n')
    log = scratch / "rejections.log"

    def run(*words):
        ran = build("rejections", name, *words)
        log.write_text(ran.out, newline="\n")
        named = re.search(r"(?m)^CHECK WITH (.*?) <that file> ", ran.out)
        if named: shutil.copy2(named[1], scratch / ("check_rejections.exe" if WINDOWS else "check_rejections"))
        results = repo / ".build" / "results" / f"rejections-{name}{'-' + words[0].replace('/', '-of-') if words else ''}.txt"
        return ran, results

    def read(results, log=log):
        # The next run clears the folder that it's in, so it's copied from the last run that made one.
        reader = scratch / ("check_rejections.exe" if WINDOWS else "check_rejections")
        p = subprocess.run([str(reader), str(log), str(results)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        return p.returncode, p.stdout.decode(errors="replace")

    def right(what, results, count, log=log):
        code, out = read(results, log)
        check(code == 0 and f"DONE check_rejections: {count} right, 0 wrong" in out, what, out)

    def wrong(what, results, says, log=log):
        code, out = read(results, log)
        check(code == 1 and says in out, what, out)

    ran, results = run()
    check(ran.code != 0 and "0 failed" in results.read_text() and "2 rejected for reasons still to be checked" in results.read_text(), "two programs are rejected", ran.out)
    right("each for its own reason", results, 2)
    # The other forms of a text, with the same output: the reader takes the text from the file.
    two = (bad / "two.jai").read_text()
    def says(text): write(bad / "two.jai", two.replace('"unknown identifier `nonsense`"', f'"{text}"'))
    for text in ("error[unknown-identifier]: unknown identifier `nonsense`", "error[unknown-identifier]: unknown", "two.jai:2:14: error[unknown-identifier]: unknown identifier `nonsense`"):
        says(text); right(f"a text such as {text}", results, 2)
    for text in ("error[call-mismatch]: unknown identifier `nonsense`", "error[unknown-identifier]: unknown identifier `sense`", "two.jai:3:14: error[unknown-identifier]: unknown identifier `nonsense`", "one.jai:2:14: error[unknown-identifier]: unknown"):
        says(text); wrong(f"not {text}", results, "the compiler should say")
    write(bad / "two.jai", two)
    whole = log.read_text()
    for part in ("1/2", "2/2"):
        ran, part_results = run(part)
        right(f"part {part} has one of them", part_results, 1)
    refuses("a part that isn't one", build("rejections", name, "3/2"), "isn't a part")
    refuses("a part with nothing in it", run("3/3")[0], "part 3 of 3 is empty")

    # The text has to be in the error's own message.
    for what, body in (
        ("in the source line that's shown", 'main :: () { x: int = "the first reason"; }\n'),
        ("in a comment that's shown",       "main :: () { nonsense; }   // the first reason\n"),
        ("printed by compile-time code",    '#import "Basic";\n#run print("the first reason\\n");\nmain :: () { nonsense; }\n'),
        ("in a warning",                    '#import "Compiler";\n#run compiler_report("the first reason", mode = .WARNING);\nmain :: () { nonsense; }\n'),
    ):
        write(bad / "one.jai", '// test: compile_fail("the first reason")\n' + body)
        ran, results = run()
        wrong(f"the text is only {what}", results, 'should say "the first reason"')
    write(bad / "one.jai", '// test: compile_fail("one.jai")\nmain :: () { nonsense; }\n')
    ran, results = run()
    wrong("the text is only in the file's name", results, 'should say "one.jai"')
    write(bad / "one.jai", '// test: compile_fail("note")\nf :: (x: int) {}\nmain :: () { f("a"); }\n')
    ran, results = run()
    check("note: " in ran.out, "an error with a note", ran.out)
    wrong("the text is only what the compiler calls it", results, 'should say "note"')
    write(bad / "one.jai", '// test: compile_fail("the first reason")\n#import "Compiler";\n#run compiler_report("It goes on:\\nthe first reason");\nmain :: () { nonsense; }\n')
    ran, results = run()
    right("the text is in the message's second line", results, 2)
    write(bad / "one.jai", '// test: compile_fail("the first reason")\n' 'f :: (x: int) {}\nf :: (x: $T) #modify { return false, "the first reason"; } {}\nmain :: () { f("a"); }\n')
    ran, results = run()
    right("the text is in a note that belongs to the error", results, 2)
    write(bad / "one.jai", '// test: compile_fail("the first reason")\nmain :: () { #insert "/* the first reason */ nonsense;"; }\n')
    ran, results = run()
    right("the text is in the inserted line that's shown", results, 2)
    write(bad / "one.jai", '// test: compile_fail("the first reason")\n#import "Compiler";\n#run compiler_report("It goes on:\\nthe first reason");\nmain :: () { nonsense; }\n')
    ran, results = run()
    # A text that is a whole line of the compiler's: its place counts.
    at_line = re.search(r"one\.jai:\d+:\d+: error\[[\w-]+\]: ", log.read_text())[0] + "It goes on"
    for text, fine in ((at_line, True), (at_line.replace("one.jai:", "one.jai:1"), False), (at_line.replace("one.jai", "ne.jai"), False), (at_line.replace("error[", "error[x"), False), (at_line.replace("It goes on", "It stops"), False), (at_line.replace(": It goes on", ""), True)):
        write(bad / "one.jai", f'// test: compile_fail("{text}")\n#import "Compiler";\n#run compiler_report("It goes on:\\nthe first reason");\nmain :: () {{ nonsense; }}\n')
        ran, results = run()
        if fine: right(f"a text with a place: {text}", results, 2)
        else:    wrong(f"a text with a place: {text}", results, "should say")
    write(bad / "one.jai", '// test: compile_fail("the first reason")\n' + reports.format("the first reason"))
    ran, results = run()
    right("as it was at first", results, 2)
    whole = log.read_text()

    # What was printed, spoilt in each way that it could be.
    log.write_text(whole, newline="\n")
    spoilt = scratch / "spoilt.log"
    def spoil(text): spoilt.write_text(text, newline="\n"); return spoilt
    ends = whole.index("@@rejection ends ")
    wrong("output that stops in the middle", results, "isn't in the output", spoil(whole[:ends]))
    second = whole.rindex("@@rejection ends ")
    wrong("output that loses its end", results, "doesn't end", spoil(whole[:second]))
    wrong("no output", results, "isn't in the output", spoil(""))
    swapped = whole.replace("the first reason", "another reason")
    wrong("another reason", results, 'should say "the first reason"', spoil(swapped))
    moved = whole.replace("the first reason", "another reason").replace("@@rejection begins libs/refuses/tests/compile_fail/two.jai\n", "@@rejection begins libs/refuses/tests/compile_fail/two.jai\nthe first reason\n")
    wrong("the right reason, said of another program", results, 'should say "the first reason"', spoil(moved))
    one = whole[whole.index("@@rejection begins libs/refuses/tests/compile_fail/one.jai"):]; one = one[:one.index("\n", one.index("@@rejection ends")) + 1]
    wrong("a program that's there twice", results, "in the output twice", spoil(whole.replace(one, one + one)))
    # As the official compiler writes them.
    def official(one_says): return spoil("".join(f"@@rejection begins libs/refuses/tests/compile_fail/{n}.jai\n{text}@@rejection ends libs/refuses/tests/compile_fail/{n}.jai\n" for n, text in
        (("one", one_says), ("two", "\n/home/me/a b/two.jai:2,13: Error: unknown identifier `nonsense`\n\n    main :: () { nonsense; }\n"))))
    right("errors as the official compiler writes them", results, 2, official("/home/me/one.jai:2,6: Error: the first reason\n\n    #run bad();\n"))
    right("with its own kind of note", results, 2, official("/home/me/one.jai:2,6: Error: another\n\n    f(1);\n\n/home/me/one.jai:3,6: Info: the first reason\n"))
    for text in ("/home/me/one.jai:2,6: Warning: the first reason\n", "/home/me/one.jai:2,6: Error: another\n\n    the first reason\n", "/home/the first reason/one.jai:2,6: Error: another\n", "/home/me/one.jai:2,6: Warning: another\n/home/me/one.jai:3,6: Info: the first reason\n/home/me/one.jai:4,6: Error: another\n"):
        wrong(f"not in the error: {text!r}", results, 'should say "the first reason"', official(text))
    right("colors in what the compiler says", results, 2, spoil(whole.replace("the first reason", "the \x1b[31mfirst\x1b[0m reason")))
    unfinished = scratch / "unfinished.txt"
    unfinished.write_text(results.read_text().replace("DONE rejections", "UNFINISHED rejections"))
    wrong("a run that didn't get to its end", unfinished, "didn't get to its end")
    unfinished.write_text("\n".join(l for l in results.read_text().splitlines() if "two.jai" not in l) + "\n")
    wrong("a program missing from the results", unfinished, "not in the results")
    wrong("the results of another run", repo / ".build" / "results" / f"rejections-{name}-1-of-2.txt", "not in the results")

    write(bad / "one.jai", '// test: compile_fail("the first reason")\n' + reports.format("something else"))
    ran, results = run()
    check("0 failed" in results.read_text(), "rejected for another reason: the first step can't know", ran.out)
    wrong("the second step does", results, "something else")
    write(bad / "one.jai", '// test: compile_fail("the first reason")\nmain :: () {}\n')
    ran, results = run()
    refuses("a program that compiles, and must not", ran, "FAIL libs/refuses/tests/compile_fail/one.jai: it compiles, and must not")
    wrong("which the second step says too", results, "it compiles, and must not")
    for first in ("", '// test: compile_fail\n', '// test: compile_fail("x") only(.LINUX)\n'):
        write(bad / "one.jai", first + "main :: () { nonsense; }\n")
        ran, results = run()
        refuses(f"a first line of {first!r}", ran, "FAIL libs/refuses/tests/compile_fail/one.jai: ")
        code, out = read(results)
        check(code == 1, "and the second step fails as well", out)
    shutil.rmtree(bad)

    warns = folder / "tests" / "warns"
    write(warns / "w.jai", '// test: warns("take care")\n#import "Basic"; #import "Compiler";\n#run compiler_report("take care", mode = .WARNING);\nmain :: () { print("x"); }\n')
    write(warns / "w.stdout", "x")
    ran, results = run()
    passes("a program that must compile with a warning", ran)
    right("with that warning", results, 1)
    write(warns / "w.stdout", "y")
    refuses("the same with another output", run()[0], "its stdout isn't as expected")
    write(warns / "w.stdout", "x")
    write(warns / "w.jai", (warns / "w.jai").read_text().replace('report("take care"', 'report("whatever"'))
    ran, results = run()
    wrong("with another warning", results, 'should say "take care"')
    shutil.rmtree(folder / "tests")
    passes("a library with no such programs", build("rejections", name), "it has no such programs")
    shutil.rmtree(folder)

def imports():
    for name, needs, body in (("base", "", "BASE :: 1;\n"), ("middle", "", '#import "base";\nmiddle :: () -> int { return BASE; }\n')):
        folder = repo / "libs" / name
        write(folder / "jai-libs.toml", f'version = "1"\nneeds = [{needs}]\nrun = ["hello"]\n')
        write(folder / "module.jai", body)
        write(folder / "examples" / "hello.jai", f'#import "Basic";\nmain :: () {{ print("%\\n", {"BASE" if name == "base" else "middle()"}); }}\n#import "{name}";\n')
    passes("an example that imports its own library", build("imports", "base"))
    refuses("a library that imports one it doesn't declare", build("imports", "middle"), "brings in base, which libs/middle/jai-libs.toml doesn't list")
    refuses("the same when the example is built", build("examples", "middle"), "brings in base, which libs/middle/jai-libs.toml doesn't list")
    write(repo / "libs" / "middle" / "jai-libs.toml", 'version = "1"\nneeds = ["base"]\nrun = ["hello"]\n')
    passes("once it's declared", build("imports", "middle"))
    passes("and the example runs", build("examples", "middle"), "builds and runs")
    write(repo / "libs" / "middle" / "jai-libs.toml", 'version = "1"\nrun = ["hello"]\n')
    write(repo / "libs" / "middle" / "module.jai", "middle :: () -> int { return 1; }\n")
    write(repo / "libs" / "middle" / "examples" / "hello.jai", '#import "Basic";\n#load "../../base/module.jai";\nmain :: () { print("%\\n", BASE); }\n')
    refuses("an example that loads another library's file", build("imports", "middle"), "loads a file of base")
    write(repo / "libs" / "middle" / "examples" / "hello.jai", '#import "Basic";\nmain :: () { exit(5); }\n')
    refuses("an example that fails", build("examples", "middle"), "exit code 5")
    write(repo / "libs" / "middle" / "examples" / "hello.jai", 'main :: () { nonsense; }\n')
    for command in ("imports", "examples"): refuses(f"`{command}` of an example that doesn't compile", build(command, "middle"), "FAIL ", "it doesn't compile")
    limit = repo / "build_new" / "examples.jai"
    text = limit.read_text()
    limit.write_text(text.replace("EXAMPLE_TIME_LIMIT_S :: 120;", "EXAMPLE_TIME_LIMIT_S :: 2;"))
    write(repo / "libs" / "middle" / "examples" / "hello.jai", '#import "Basic";\nmain :: () { sleep_milliseconds(60000); }\n')
    refuses("an example that hangs", build("examples", "middle"), "stopped after 2 s, with what it had started")
    if not WINDOWS:
        write(repo / "libs" / "middle" / "examples" / "hello.jai", '#import "Basic";\n#import "Process";\nmain :: () { p: Process; create_process(*p, "sh", "-c", "sleep 6 &", kill_process_if_parent_exits = false); }\n')
        ran = build("examples", "middle")
        if sys.platform == "linux": refuses("an example that ends well and leaves something running", ran, "something it started was still running")
        else: passes("the same on macOS, where the runner only ends it", ran)
    limit.write_text(text)
    # The tests of an example that's a project of its own. They may use what its manifest lists, and testkit, which isn't here.
    more = repo / "libs" / "middle" / "examples" / "tested"
    write(more / "jai-libs.toml", 'needs = ["base"]\ntests_need = ["made"]\n')
    write(more / "made.jai", 'main :: () {}\n')
    write(more / "tests" / "t.jai", '#import "jai_libs_testing";\n#import "File_Utilities";\n#import "base";\nworks :: () { expect(BASE == 1); } @test\nruns_in_its_own_folder :: () { expect(file_exists("made.jai")); } @test\n')
    passes("the tests of an example folder", build("test", "middle", "in=tested"), "PASS needed by the tests: libs/middle/examples/tested/made", "PASS test middle/tested.works", "PASS test middle/tested.runs_in_its_own_folder", "DONE test middle-in-tested: 4 passed")
    # A workflow's empty variable mustn't run other tests than were meant.
    for word in ("in=", "only="): refuses(f"`{word}` with nothing after it", build("test", "middle", word), f"`{word}` needs", never=["PASS test"])
    shutil.rmtree(more)
    # An archive that isn't here, on purpose: comparing real libraries can't show this where every archive is. `absent` is what an example's folder needs, and the library doesn't.
    absent = repo / "libs" / "absent"
    write(absent / "jai-libs.toml", 'version = "1"\narchive = "absent"\n')
    write(absent / "module.jai", '#run { C :: #import "Compiler"; C.compiler_report("absent\'s own message"); }\nABSENT :: 1;\n')
    write(repo / "libs" / "middle" / "module.jai", "middle :: () -> int { return 1; }\n")
    write(repo / "libs" / "middle" / "examples" / "hello.jai", "main :: () {}\n")
    write(repo / "libs" / "middle" / "examples" / "more" / "jai-libs.toml", 'needs = ["middle", "absent"]\nrun = ["more"]\n')
    write(repo / "libs" / "middle" / "examples" / "more" / "more.jai", '#import "Basic";\n#import "absent";\nmain :: () { print("%\\n", ABSENT); }\n')
    ran = build("imports", "middle")
    refuses("`imports` of an example whose folder needs an archive that isn't here", ran, "FAIL imports of libs/middle/examples/more: it needs archives that aren't here: absent. Run:", "- libs absent", "PASS imports of libs/middle/examples/hello.jai", never=["absent's own message", "GET "])
    check(not (absent / "lib").exists(), "and it fetched nothing")
    for name in ("base", "middle", "absent"): shutil.rmtree(repo / "libs" / name)

# ---- Generated bindings ----

MADE_H = """#define MADE_SIZE 12
// A point.
typedef struct { int x; int y; } made_point;
typedef enum { MADE_RED = 1, MADE_BLUE = 2 } made_color;
typedef struct { made_point at; made_color color; } made_dot;
"""

# What every real one does, and then what a test adds.
GENERATOR = """#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";
#load "../../../tools/generator.jai";
main :: () {
    set_working_directory(tprint("%..", #filepath));
    o := usual_options();
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/made.h");
    OPTIONS
    if !generate_bindings(o, "c/module.jai") exit(1);
    THEN
}
"""

def generating():
    made = repo / "bindings" / "made"
    raw, header, script = made / "c" / "module.jai", made / "vendor" / "include" / "made.h", made / "tools" / "generate.jai"
    comparable = HOST == "linux-x64"   # where the files in git are made
    marker_folder = scratch / "generated outside"
    write(marker_folder / "mine.txt", "mine")
    outside_was = snapshot(marker_folder)

    def fresh(then="", options="", raw_text=None, listed=False):
        if (made / "c").is_symlink(): (made / "c").unlink()
        shutil.rmtree(made, ignore_errors=True)
        write(made / "jai-libs.toml", 'version = "1"\n')
        write(made / "module.jai", 'MADE :: 1;\n')
        write(made / "README.md", "words\n")
        write(made / "tests" / "t.jai", "not even Jai\n")
        write(header, MADE_H)
        write(script, ("// Also writes: more.jai\n" if listed else "") + GENERATOR.replace("OPTIONS", options).replace("THEN", then))
        write(raw, good if raw_text is None else raw_text)
        return in_git()
    def in_git():
        return {k: v for k, v in snapshot(made).items() if not k.startswith(".build")}
    def cleared():
        return [p.name for p in (made / ".build").iterdir()] == ["run.lock"]
    def untouched(what, was):
        check(in_git() == was, f"that changed nothing: {what}", in_git())

    # What comes out is taken from a first run, wherever this is. A run that fails keeps its folder.
    good = ""
    was = fresh(raw_text="OLD :: 1;\n")
    ran = build("generate", "made", "check")
    if os.environ.get("NO_GENERATOR_HERE"):   # by xcodes.sh, on a Mac whose Xcodes all have a libclang that's too old. When it works one day, this fails
        refuses("no generator can run with this Xcode", ran, "FAIL generated files of made: no generator can run with this Xcode: its libclang has no ", "1 failed")
        untouched("a generator that can't run", was)
        shutil.rmtree(made)
        return
    if comparable:
        refuses("what's in git isn't what comes out", ran, "new: ", "MADE_SIZE", "made_point", "1 gone: OLD", "it isn't what the generator writes", "without `check`")
        untouched("a check", was)
        passes("so it's replaced", build("generate", "made"), "1 gone: OLD", "bindings/made/c/module.jai: written", "test made")
        good = raw.read_text()
        check("MADE_SIZE ::" in good and {k: v for k, v in in_git().items() if k != "c/module.jai"} == {k: v for k, v in was.items() if k != "c/module.jai"} and cleared(), "only that file, and the run's folder is gone", in_git())
        if not WINDOWS: check(raw.stat().st_mode & 0o777 == 0o666 & ~current_umask(), "with the permissions of any new file")
        before = raw.stat().st_mtime_ns, raw.stat().st_ino
        for words in ([], ["check"]):
            passes(f"generate {words} with nothing to do", build("generate", "made", *words), "the same as what's in this folder", "Whether git has that isn't known")
            check((raw.stat().st_mtime_ns, raw.stat().st_ino) == before and cleared(), "the file wasn't written")
    else:
        passes("on another platform it's tried, and not compared", ran, "UNCOMPARED generated files of made", "they come out and compile", "linux-x64", "1 tried and not compared")
        passes("nor replaced", build("generate", "made"), "not replaced")
        untouched("either of them", was)
        good = "OLD :: 1;\n"

    if comparable:
        # A new header: what changed is told by name.
        fresh()
        write(header, MADE_H.replace("int y;", "int y; int z;").replace("#define MADE_SIZE 12", "#define MADE_WIDTH 12").replace("// A point.", "// Another."))
        ran = build("generate", "made", "check")
        refuses("a header that changed", ran, "1 new: MADE_WIDTH", "1 gone: MADE_SIZE", "2 changed: made_point (lines that begin with #)")
        check("made_color" not in ran.out.split("----")[2].split("first at")[0], "and nothing else is named", ran.out)
        was = fresh(raw_text=good.replace("MADE_SIZE ::", "// A word.\nMADE_SIZE ::"))
        refuses("only a comment differs", build("generate", "made", "check"), "no declaration is new, gone or changed", "first at line")
        untouched("it", was)
        # A text with // in it isn't a comment.
        fresh('text, _ := read_entire_file("c/module.jai"); write_entire_file("c/module.jai", tprint("%\\nURI :: \\"http://b\\";\\n", text));', raw_text=good + '\nURI :: "http://a";\n')
        refuses("a link that changed", build("generate", "made", "check"), "1 changed: URI")

        was = fresh(); raw.unlink()
        refuses("a new binding, which has none yet", build("generate", "made", "check"), "c/module.jai is new", "it isn't what the generator writes")
        check(not raw.exists(), "a check doesn't make it")
        passes("it's made", build("generate", "made"), "bindings/made/c/module.jai: written")
        check(in_git() == was, "and is the same", in_git())

        # A second file, which has to say that it's generated.
        second = 'write_entire_file("more.jai", "// Generated by tools/generate.jai. Don\'t edit.\\nMORE :: 2;\\n");'
        fresh(second, listed=True)
        write(made / "more.jai", "// Generated by tools/generate.jai. Don't edit.\nMORE :: 1;\n")
        passes("a generated file beside the raw module", build("generate", "made"), "bindings/made/more.jai: written")
        check("MORE :: 2" in (made / "more.jai").read_text() and raw.read_text() == good, "and only that one")
        was = fresh(second)
        write(made / "more.jai", "MORE :: 1;   // by hand\n"); was = in_git()
        refuses("one that was written by hand", build("generate", "made"), "changes more.jai, which isn't generated")
        untouched("a file by hand", was)
        was = fresh(second)
        refuses("one that isn't in the library", build("generate", "made"), "writes more.jai, which isn't in the library")
        untouched("a file that isn't there", was)

    # What a generator mustn't do. Everything it does is in the copy.
    for what, then, says in (
        ("writes nothing",            'file_delete("c/module.jai");', "doesn't write c/module.jai"),
        ("fails",                     'print("so it is\\n"); exit(3);', "ended with exit code 3"),
        ("changes a header",          'write_entire_file("vendor/include/made.h", "");', "changes vendor/include/made.h, which isn't generated"),
        ("changes the wrapper",       'write_entire_file("module.jai", "");', "changes module.jai, which isn't generated"),
        ("deletes a file",            'file_delete("README.md");', "deletes README.md"),
        ("leaves a file behind",      'write_entire_file("c/temp.txt", "x");', "leaves c/temp.txt behind"),
        ("writes what isn't Jai",     'write_entire_file("c/module.jai", "A :: ;;;\\n");', "with mistakes"),
        ("writes what doesn't check", 'write_entire_file("c/module.jai", "f :: () { x := NOTHING; }\\n");', "with mistakes"),
        ("has a reserved word",       'write_entire_file("c/module.jai", "E :: enum { A; continue :: A; }\\n");', "`continue` is a reserved word"),
        ("hides a name",              'write_entire_file("c/module.jai", "#scope_file\\nHIDDEN :: 1;\\n");', "users can't reach `HIDDEN`"),
    ):
        was = fresh(then)
        refuses(f"a generator that {what}", build("generate", "made"), says)
        untouched(f"one that {what}", was)
    was = fresh(); write(script, "main :: () {}\n"); was = in_git()
    refuses("a generator that does nothing at all", build("generate", "made"), "doesn't write c/module.jai")
    untouched("it", was)
    was = fresh(options="nonsense;")
    refuses("a generator that doesn't compile", build("generate", "made"), "doesn't compile")
    untouched("it", was)
    was = fresh('make_directory_if_it_does_not_exist(".build"); write_entire_file(".build/input.h", "x"); text := read_entire_file("lib/%s/kept.txt"); if text != "kept" exit(4);' % HOST)
    kept = made / "lib" / HOST / "kept.txt"
    write(kept, "kept"); was = in_git()
    passes("a generator finds what's in lib/, and what it only needs as it runs goes in .build", build("generate", "made"))
    untouched("such a generator", was)
    # Everything in its copy that isn't its to write, in one run.
    was = fresh(f'make_directory_if_it_does_not_exist("tests"); write_entire_file("tests/values.jai", "x"); make_directory_if_it_does_not_exist("examples"); write_entire_file("examples/e.jai", "x"); '
                f'write_entire_file("lib/{HOST}/new.txt", "x"); write_entire_file("lib/{HOST}/kept.txt", "spoilt"); write_entire_file("../../tools/generator.jai", "spoilt");')
    write(kept, "kept"); was = in_git()
    refuses("a generator that writes where it mustn't", build("generate", "made"), "leaves tests/values.jai behind", "leaves examples/e.jai behind", f"leaves bindings/made/lib/{HOST}/new.txt behind", f"changes bindings/made/lib/{HOST}/kept.txt", "changes tools/generator.jai")
    untouched("the library, as it only spoilt its copy", was)
    fresh(); script.unlink(); was = in_git()
    refuses("a library with no generator", build("generate", "made"), "no tools/generate.jai")
    untouched("it", was)

    if not WINDOWS:
        # Links in the place of what's replaced.
        fresh(raw_text="OLD :: 1;\n"); raw.unlink(); write(marker_folder / "module.jai", "OLD :: 1;\n"); raw.symlink_to(marker_folder / "module.jai")
        ran = build("generate", "made")
        if comparable: refuses("the raw module is a link", ran, "isn't a file")
        check(raw.is_symlink() and (marker_folder / "module.jai").read_text() == "OLD :: 1;\n", "what it leads to is as it was")
        fresh(); shutil.rmtree(made / "c"); (made / "c").symlink_to(marker_folder)
        refuses("c/ is a link", build("generate", "made"), "is a link")
        check((marker_folder / "module.jai").read_text() == "OLD :: 1;\n", "what that leads to is as it was")
        (made / "c").unlink(); (marker_folder / "module.jai").unlink()
        fresh(); (made / "vendor" / "more").symlink_to(marker_folder)
        refuses("a folder of the library is a link", build("generate", "made"), "vendor/more is a link")
        was = fresh(f'run_command("ln", "-s", "{marker_folder.as_posix()}", "vendor/more");')
        refuses("a generator that makes a link to a folder", build("generate", "made"), "its generator made a link")
        untouched("a link in the copy", was)
    check(snapshot(marker_folder) == outside_was, "nothing was written outside")

    # The repository as a folder in another one of git's, where git gives some paths from the top of that one. And a file that git doesn't have, which a generator overwrites.
    if comparable and shutil.which("git"):
        def git(*words): subprocess.run(["git", "-c", "user.name=x", "-c", "user.email=x@x", "-c", "commit.gpgsign=false", *words], cwd=scratch, check=True, capture_output=True)
        write(scratch / ".gitignore", ".build/\n")   # as the real one has
        fresh(); git("init", "-q"); git("add", "--", ".gitignore", repo.name); git("commit", "-q", "-m", "x")
        try:
            passes("in a folder of another git repository", build("generate", "made", "check"), "the same as what's in git")
            write(header, MADE_H.replace("// A point.", "// Another."))
            ran = build("generate", "made")   # its raw module has the comment too
            passes("a header and a raw module that aren't committed, there", build("generate", "made", "check"), "which isn't what's in the last commit: ", "bindings/made/vendor/include/made.h")
            theirs = repo / "bindings" / "theirs.txt"; write(theirs, "theirs"); os.utime(theirs, (time.time() - 60,) * 2)
            fresh(f'write_entire_file("{theirs.as_posix()}", "spoilt");')
            refuses("a generator that overwrites a file that git doesn't have", build("generate", "made", "check"), "something changed in the repository", "bindings/theirs.txt")
            theirs.unlink()
        finally: shutil.rmtree(scratch / ".git"); (scratch / ".gitignore").unlink()
    # Headers of a library that it needs, as llama's are ggml's.
    other = repo / "bindings" / "other"
    write(other / "jai-libs.toml", 'version = "1"\n'); write(other / "module.jai", "OTHER :: 1;\n"); write(other / "vendor" / "include" / "other.h", "#define OTHER_SIZE 3\ntypedef int other_int;\n")
    fresh(options='array_add(*o.include_paths, "../other/vendor/include");', raw_text="OLD :: 1;\n")
    write(made / "jai-libs.toml", 'version = "1"\nneeds = ["other"]\n'); write(header, '#include "other.h"\n' + MADE_H)
    ran = build("generate", "made")
    passes("a header of a library that it needs", ran, *(["OTHER_SIZE"] if comparable else []))
    shutil.rmtree(made); shutil.rmtree(other)

def current_umask():
    mask = os.umask(0); os.umask(mask)
    return mask

def modules_inside():
    """Tests of modules inside a library, at any depth: sqlite has orm, and orm has json."""
    folder, base = repo / "libs" / "deep", repo / "libs" / "base"
    write(base / "jai-libs.toml", 'version = "1"\n'); write(base / "module.jai", "BASE :: 1;\n")
    write(folder / "jai-libs.toml", 'version = "1"\n')
    TEST = '#import "Extensions/Testing";\n{0} :: (t: *Test) {{ expect({1}); }} @test\n'
    places = {"": "at_the_top", "one/two": "two_down", "one/two/three": "three_down", "plain/four": "below_a_folder_that_is_no_module"}
    for place in (*places, "one", "c", "tests/helper"): write(folder / place / "module.jai", "HERE :: 1;\n")
    for place, name in (*places.items(), ("c", "in_the_raw_module"), ("tests/helper", "in_a_module_for_tests")): write(folder / place / "tests" / "t.jai", TEST.format(name, "true"))
    write(folder / "one/two/three/module.jai", "// ```jai\n// assert(HERE == 1);\n// ```\nHERE :: 1;\n")
    def tests_of(ran): return {line for line in ran.results.splitlines() if " test " in line and not line.startswith(("DONE", "LATER"))}
    ran = build("test", "deep")
    check(ran.code == 0 and tests_of(ran) == {f"PASS test {('deep/' + place).rstrip('/')}.{name}" for place, name in places.items()}, "the tests of modules inside are found at any depth, by their own names, and no others", ran.results)
    check("PASS doc example libs/deep/one/two/three/module.jai:1" in ran.results.splitlines(), "and the examples in their comments", ran.results)
    write(folder / "one/two/three/tests/t.jai", TEST.format("three_down", "false"))
    ran = build("test", "deep")
    check(ran.code != 0 and any(line.startswith("FAIL test deep/one/two/three.three_down") for line in ran.results.splitlines()), "one that fails there fails the build", ran.results)
    passes("their imports are checked", build("imports", "deep"), "imports of the tests of libs/deep/one/two/three")
    write(folder / "one/two/three/tests/t.jai", '#import "base";\n' + TEST.format("three_down", "BASE == 1"))
    refuses("a library that only a test three levels down imports", build("imports", "deep"), "brings in base, which libs/deep/jai-libs.toml doesn't list")
    write(folder / "one/two/three/tests/compile_fail/bad.jai", '// test: compile_fail("unknown identifier `nonsense`")\nmain :: () { nonsense; }\n')
    ran = build("rejections", "deep")
    check("1 rejected for reasons still to be checked" in ran.results, "programs that must not compile are found there too", ran.out)
    for name in (folder, base): shutil.rmtree(name)

# ---- README programs ----

# libs/pages/README.md: each block, and what becomes of it. A program in a folder that isn't empty, or in the one that another used, fails.
IN_A_FOLDER_OF_ITS_OWN = '#import "Basic";\n#import "File";\n#import "File_Utilities";\n#import "pages";\n\nmain :: () {\n    if file_exists("mine.txt") || file_exists("jai-libs.toml") || file_exists("README.md") exit(4);\n    up := ""; for 1..12 { up = tprint("%../", up); if file_exists(tprint("%build_new.jai", up)) exit(5); }\n    write_entire_file("mine.txt", "x");\n    print("PAGES %\\n", PAGES);\n}\n'
PAGE_BLOCKS = [   # the words after the fence, its indentation, the code, and what becomes of it
    ("jai", "", IN_A_FOLDER_OF_ITS_OWN, "PASS", "builds and runs"),
    ("jai", "", IN_A_FOLDER_OF_ITS_OWN, "PASS", "builds and runs"),
    ("jai,no_run", "", '#import "Basic";\nmain :: () { exit(3); }\n', "PASS", "builds"),
    ("jai,ignore", "", "nonsense\n", "SKIP", "a part of a program"),
    ("jai", "", "x := PAGES;\n", "SKIP", "no `main`"),
    ("jai", "   ", '#import "Basic";\nmain :: () {\n    print("in a step\\n");\n}\n', "PASS", "builds and runs"),
    ("jai,nonsense", "", "main :: () {}\n", "FAIL", "doesn't know `nonsense`"),
    ("jai", "", "main :: () {\n    nonsense;\n}\n", "FAIL", "it doesn't compile"),
    ("jai", "", '#import "Basic";\nmain :: () { exit(2); }\n', "FAIL", "exit code 2"),
    ("jai", "", '#import "Basic";\n#import "tiny";\n#import "helper";\nmain :: () { assert(TINY == 1 && HELPER == 2); }\n', "PASS", "builds and runs"),
]
NOT_COMPILED_BLOCK = 7

def readme_page():
    """The page, and for each block the line of its fence, and what becomes of it."""
    lines, wanted = ["# pages", "", "What it is."], []
    for words, indent, code, kind, says in PAGE_BLOCKS:
        lines.append("")
        if indent: lines += ["1. In a step:", ""]
        lines.append(indent + "```" + words)
        wanted.append((len(lines), kind, says))
        lines += [indent + l if l else "" for l in code.splitlines()]
        lines.append(indent + "```")
    lines += ["", "````md", "```jai", "main :: () { exit(9); }", "```", "````", "", "Write ```jai`, as here."]
    return "\n".join(lines) + "\n", wanted

def readmes():
    folder, helper = repo / "libs" / "pages", repo / "libs" / "helper"
    write(helper / "jai-libs.toml", 'version = "1"\n'); write(helper / "module.jai", "HELPER :: 2;\n")
    write(folder / "jai-libs.toml", 'version = "1"\n'); write(folder / "module.jai", "PAGES :: 7;\n")
    write(folder / "tests" / "t.jai", '#import "jai_libs_testing";\na :: () { expect(true); } @test\n')
    page, wanted = readme_page()
    write(folder / "README.md", page)
    # The repository's README: its first program imports pages first, and is tested with it. The second imports tiny first.
    write(repo / "README.md", "# Libraries\n\n1. Save this:\n\n   ```jai\n   #import \"Basic\";\n   #import \"pages\";\n   main :: () { print(\"root %\\n\", PAGES); }\n   ```\n\n```jai\n#import \"tiny\";\n#import \"pages\";\nmain :: () {}\n```\n")
    clear(); release(USUAL)
    outside = scratch / "temporary"   # as TMPDIR: beside the repository, not in it
    outside.mkdir(exist_ok=True)
    TEMP = {"TMPDIR": str(outside), "TEMP": str(outside), "TMP": str(outside)}
    ran = build("test", "pages", BASE, env=TEMP)
    found = re.findall(r"(?m)^(PASS|FAIL|SKIP) README program libs/pages/README\.md:(\d+)(?:: (.*))?$", ran.results)
    check([(kind, int(line)) for kind, line, _ in found] == [(kind, line) for line, kind, _ in wanted] and all(says in text for (_, _, text), (_, _, says) in zip(found, wanted)),
          "every block of a README, as the rules of its fences say", (found, wanted, ran.results))
    check(ran.code != 0 and ran.done and "PASS test pages.a" in ran.results, "with failures, it gets to the end, and the compiler exits with an error", ran.out)
    check(f"libs-pages-README-line-{wanted[NOT_COMPILED_BLOCK][0]}.jai:{wanted[NOT_COMPILED_BLOCK][0] + 2}" in ran.out, "what doesn't compile is named with the README's own line", ran.out)
    check("PASS README program README.md:5: builds and runs" in ran.results.splitlines() and "README.md:11" not in ran.results, "the repository's README: the program that imports the library first, and not the other", ran.results)
    check("PASS archive of tiny" in ran.results and installed(), "the archive of a library that a program imports is provided first", ran.results)
    places = list(outside.glob("jai-libs-r-*"))
    check(len(places) == 1 and len(list(places[0].glob("t*/mine.txt"))) == 2 and not list(repo.rglob("mine.txt")),
          "each program runs in a folder of its own that was empty, outside the repository and with none above it, and it's kept when something failed", [str(p) for p in scratch.rglob("mine.txt")])
    shutil.rmtree(places[0], ignore_errors=True)
    ran = build("test", "pages", "only=program README.md:5", BASE, env=TEMP)
    check(ran.done and [l for l in ran.results.splitlines() if l.startswith(("PASS", "FAIL", "SKIP")) and "archive" not in l] == ["PASS README program README.md:5: builds and runs"], "`only` chooses among them too", ran.results)
    check(ran.code == 0 and not list(outside.iterdir()), "the folder outside is cleared when they passed", list(outside.iterdir()))
    inside = repo / "inside"
    inside.mkdir()
    ran = build("test", "pages", "only=program README.md:5", BASE, env={k: str(inside) for k in TEMP})
    check(ran.code != 0 and "is in the repository" in ran.results and not list(inside.iterdir()), "nor where the folder for temporary files is in the repository", ran.results)
    inside.rmdir()
    # What isn't a library here isn't on its import path.
    write(folder / "README.md", "```jai\n#import \"Basic\";\n#import \"nothing_here\";\nmain :: () {}\n```\n")
    ran = build("test", "pages", BASE, env=TEMP)
    check(ran.code != 0 and ran.done and "FAIL README program libs/pages/README.md:1: it doesn't compile" in ran.results, "a module that's nobody's doesn't compile", ran.results)
    (folder / "README.md").unlink()
    passes("without a README, the tests as before", build("test", "pages", BASE, env=TEMP), "PASS test pages.a")
    shutil.rmtree(outside)
    (repo / "README.md").unlink()
    for name in (folder, helper): shutil.rmtree(name)

# ---- all ----

def build_all(*words, results="all"):
    p = subprocess.run([compiler, str(repo / "build_new.jai"), "-", "all", *words], env=environment(), cwd=scratch, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=1200)
    return Ran(p.returncode, p.stdout.decode(errors="replace"), "all", results)

def steps_of(ran):
    return [re.sub(r":.*", "", line) for line in ran.results.splitlines() if line.startswith(("PASS ", "FAIL "))]

def every_library():
    """`all`: every library, or those named, in steps that are runs of their own."""
    made = []
    for name, test in (("first", "true"), ("second", "false"), ("third", "true")):
        folder = repo / "libs" / name
        made.append(folder)
        write(folder / "jai-libs.toml", 'version = "1"\nrun = ["hello"]\n')
        write(folder / "module.jai", f"{name.upper()} :: 1;\n")
        write(folder / "examples" / "hello.jai", '#import "Basic";\nmain :: () { print("hello\\n"); }\n')
        write(folder / "tests" / "t.jai", f'#import "jai_libs_testing";\na :: () {{ expect({test}); }} @test\n')
    example = repo / "libs" / "third" / "examples" / "own"
    write(example / "jai-libs.toml", 'needs = ["third"]\n')
    write(example / "tests" / "t.jai", '#import "jai_libs_testing";\n#import "third";\nb :: () { expect(THIRD == 1); } @test\n')
    for old in ("all-several.txt", "test-first.txt"): (repo / ".build" / "results" / old).unlink(missing_ok=True)

    ran = build_all("first", "second", "third", BASE, results="several")
    wanted = ["PASS libs several", "PASS test first", "PASS examples first", "FAIL test second", "PASS examples second", "PASS test third", "PASS test third-in-own", "PASS examples third"]
    check(steps_of(ran) == wanted, "the named libraries, a step each, in order, and those after a failure too", ran.results)
    check(ran.code != 0 and ran.done and ran.results.splitlines()[-1].startswith("DONE all several: 7 passed, 1 failed"), "a step that failed: the compiler exits with an error, and the last line counts the steps", ran.out[-3000:])
    own = {name: (repo / ".build" / "results" / f"{name}.txt") for name in ("test-first", "test-second", "examples-third", "test-third-in-own", "libs-several")}
    check(all(p.exists() and p.read_text().splitlines()[-1].startswith(f"DONE {name.split('-')[0]} ") for name, p in own.items()), "each step has its own results, as a run of its own would", {n: p.exists() for n, p in own.items()})
    text = {name: p.read_text() if p.exists() else "" for name, p in own.items()}
    check("FAIL test second.a" in text["test-second"] and "test-second.txt" in next((l for l in ran.results.splitlines() if l.startswith("FAIL test second")), ""), "the step's line names its file, which has the failure", ran.results)
    check("PASS test third/own.b" in text["test-third-in-own"], "an example folder's tests are a step too", text["test-third-in-own"])
    check(not list((repo / "libs" / "first" / ".build").glob("r-*")) and len(list((repo / "libs" / "second" / ".build").glob("r-*"))) == 1 and len(list((repo / ".build").glob("r-*"))) == 1,
          "a step's folder is in its library's .build, cleared if it passed and kept if not, also when a later step is in the same library, and all's own in the repository's is kept too", [str(p) for p in repo.rglob("r-*")])

    # A library that another run is working on: that step fails, and says why, and the others go on. The lock is held here, as a run holds it: no second build is started.
    if not WINDOWS:
        import fcntl
        lock = repo / "libs" / "second" / ".build" / "run.lock"
        lock.parent.mkdir(exist_ok=True)
        with open(lock, "a") as held:
            fcntl.flock(held, fcntl.LOCK_EX)
            ran = build_all("first", "second", "third", BASE, results="several")
        line = next((l for l in ran.results.splitlines() if l.startswith("FAIL test second")), "")
        check("another run of this build is working in" in line and steps_of(ran)[-1] == "PASS examples third" and ran.done and ran.code != 0, "a step whose library is locked fails with the reason, and the next go on", ran.results)
        lock = repo / ".build" / "run.lock"
        with open(lock, "a") as held:
            fcntl.flock(held, fcntl.LOCK_EX)
            refuses("`all` while another run has the repository's .build", build_all("first", BASE, results="first"), "another run of this build is working in")

    # Without names: every library, and integration and demo, which use them all.
    for program, label in (("tests/integration/all_bindings.jai", "integration test"), ("tests/demo/demo.jai", "demo")):
        write(repo / program, f'#import "Basic";\nmain :: () {{ print("{label}: 3 checks passed\\n"); }}\n')
    write(repo / "libs" / "second" / "tests" / "t.jai", '#import "jai_libs_testing";\na :: () { expect(true); } @test\n')
    ran = build_all(BASE)
    names = sorted(p.parent.name for group in ("bindings", "libs", "ports") for p in (repo / group).glob("*/jai-libs.toml"))
    steps = steps_of(ran)
    check(steps[0] == "PASS libs all" and steps[-2:] == ["PASS integration all", "PASS demo all"] and all(any(s.endswith(f"test {n}") for s in steps) for n in names), "every library, then integration and demo", steps)
    check(ran.done and ran.results.splitlines()[-1].startswith("DONE all all: "), "its own file is all-all.txt", ran.results[-500:])
    for p in ("tests/integration", "tests/demo"): shutil.rmtree(repo / p)
    for name in made: shutil.rmtree(name)

    refuses("`all` with a test's `only`", build_all("tiny", "only=a", results="tiny"), "no library, and no word that `all` takes, is called only=a")
    refuses("`all` with `in=`", build_all("in=own", results="all"), "is called in=own")
    refuses("`all` with `keep`", build_all("keep", results="all"), "is called keep")
    refuses("`all` with a library that isn't there", build_all("nobody", results="all"), "is called nobody")

def refusals():
    for name in ("one", "two"):
        write(repo / "libs" / name / "jai-libs.toml", 'version = "1"\nrun = ["hello"]\n')
        write(repo / "libs" / name / "examples" / "hello.jai", "main :: () {}\n")
    was = snapshot(repo)
    refuses("two libraries in one run", build("test", "one", "two"), "one library a run, and this names 2: one, two", "or `all` with those names")
    refuses("a library that isn't there", build("test", "three"), "is called three")
    refuses("a command that isn't there", build("frobnicate", "one"), "no command `frobnicate`")
    refuses("`integration` with a name", build("integration", "one"), "uses every library, so it takes no name")
    check(snapshot(repo) == was, "none of that wrote a file")

make_repository()
make_shims()
wanted = [a for a in sys.argv[3:] if a != "--net"]
PARTS = (fetching, bad_packages, outside, server_answers, changes_under_way, locks, killed_at_any_moment, disk_trouble, old_builds, tests, signals, job, rejections, imports, modules_inside, generating, readmes, every_library, refusals)
if set(wanted) - {p.__name__ for p in PARTS}: sys.exit(f"the parts are {[p.__name__ for p in PARTS]}")
for part in PARTS:
    if wanted and part.__name__ not in wanted: continue
    print(f"---- {part.__name__}", flush=True)
    part()
check(not started.exists(), "no compiler was started by name", started.read_text() if started.exists() else "")
print(f"DONE check: {checks} checks, {failures} failed")
sys.exit(1 if failures else 0)
