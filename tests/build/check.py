"""Checks build_new.jai as someone runs it: what `libs` does with damaged, dangerous and interrupted downloads, locks and old builds, what
`test` says of every way a test can end, and that a run which ends early can't look finished.

    python3 -I tests/build/check.py <compiler> <empty scratch folder> [--net] [<part>...]

<compiler> is the path of a Jai compiler. Everything happens in a small repository made in the scratch folder, with this one's build and
made-up libraries, and needs no network: the made-up releases are files. With --net it also asks GitHub for a release that doesn't exist. A part is one of the names at the end
of this file, such as `locks`; without any, it does them all.
Nothing outside the scratch folder is written. On PATH, `jaic` and `jacket` are programs that leave a note, so a build that starts them is found out. On
Windows, where a script can't stand in for a program, the folders that hold them aren't on PATH.
"""
import hashlib, io, os, random, re, shutil, signal, subprocess, sys, tarfile, time, zipfile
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
    shutil.copy(HERE / "tools" / "sha256.jai", repo / "tools")
    write(tiny / "jai-libs.toml", 'archive = "tiny"\nversion = "1.0"\n')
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
    return Ran(p.returncode, p.stdout.decode(errors="replace"), command, library)

BASE = "base=" + releases.as_uri()

def libs(*words, **more):
    return build("libs", "tiny", BASE, *words, **more)

def passes(what, ran, *says):
    return check(ran.code == 0 and ran.done and all(s in ran.out for s in says), what, ran.out)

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
    write(tiny / "tools" / "prebuilts.sha256", f"{listed or hashlib.sha256(data).hexdigest()}  {ASSET}\n{'0' * 64}  tiny-another-platform.tar.gz\n")

def clear():
    if (tiny / "lib").exists() or (tiny / "lib").is_symlink():
        if (tiny / "lib").is_symlink(): (tiny / "lib").unlink()
        else: shutil.rmtree(tiny / "lib")

def installed():
    stamp = lib / ".prebuilt.sha256"
    return (lib / ARCHIVE).exists() and (lib / ARCHIVE).read_bytes() == GOOD and (lib / "more/extra.txt").read_bytes() == EXTRA and stamp.exists()

def nothing_left():
    return sorted(p.name for p in (tiny / "lib").iterdir()) == [HOST]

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

    # Built here: nothing can check it, and nothing can bring it back.
    stamp_path.unlink()
    write(lib / ARCHIVE, b"built here")
    passes("one that was built here is kept", libs(), "built here")
    refuses("but isn't a published one", libs("prebuilt-only"), "wasn't fetched, so nothing can check it")
    check((lib / ARCHIVE).read_bytes() == b"built here", "and it stays")
    refuses("force isn't here yet, and says so", libs("force"), "isn't in this build yet")
    check((lib / ARCHIVE).read_bytes() == b"built here", "and it stays")

    clear()
    release(USUAL)
    write(tiny / "tools" / "prebuilts.sha256", f"{'0' * 64}  tiny-another-platform.tar.gz\n")
    refuses("a platform with nothing published", libs(), "can't build from source yet")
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
    check(not (lib / ARCHIVE).exists() and not (tiny / "lib" / f"{HOST}.unpacking").exists(), "that installed and left nothing")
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

def links_in_the_checkout():
    if WINDOWS: return
    elsewhere = scratch / "shared"
    release(USUAL)
    for where in ("lib", f"lib/{HOST}"):
        clear()
        shutil.rmtree(elsewhere, ignore_errors=True)
        folder = elsewhere if where != "lib" else elsewhere / HOST
        write(folder / ARCHIVE, b"damaged")
        write(folder / ".prebuilt.sha256", "1" * 64 + "\nx\n")
        (tiny / where).parent.mkdir(parents=True, exist_ok=True)
        (tiny / where).symlink_to(elsewhere)
        was = snapshot(folder)
        refuses(f"{where} as a link to a shared folder", libs(), "is a link")
        check(snapshot(folder) == was, "the shared folder's archive is as it was")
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
    refuses("a second run meanwhile", libs(), f"process {p.pid}")
    kill(p)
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
    """All of it at once, as a closed terminal or a cancelled job does."""
    if WINDOWS: subprocess.run(["taskkill", "/T", "/F", "/PID", str(p.pid)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        try: os.killpg(p.pid, signal.SIGKILL)
        except ProcessLookupError: pass
    p.wait()

def killed_at_any_moment():
    release(USUAL)
    clear()
    start = time.time()
    libs()
    usual = time.time() - start
    good = snapshot(lib)
    chance = random.Random(7)
    ended = {"whole": 0, "older": 0, "none": 0}
    for i in range(40):
        clear()
        # From nothing every other time: an archive left with no record would pass as one that was built here.
        if i % 2:
            write(lib / ARCHIVE, b"older")
            write(lib / ".prebuilt.sha256", "1" * 64 + "\n" + hashlib.sha256(b"older").hexdigest() + "  " + ARCHIVE + "\n")
        p = subprocess.Popen([compiler, str(repo / "build_new.jai"), "-", "libs", "tiny", BASE], env=environment(), cwd=scratch, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, **own_group())
        time.sleep(chance.uniform(0.3, 1.05) * usual)
        kill(p)
        there = (lib / ARCHIVE).read_bytes() if (lib / ARCHIVE).exists() else None
        if there not in (None, b"older", GOOD): check(False, "killed, it left an archive that's neither the old one nor the new", there[:100])
        ended["none" if there is None else "older" if there == b"older" else "whole"] += 1
        ran = libs()
        if not (ran.code == 0 and ran.done and snapshot(lib) == good and nothing_left()):
            check(False, f"the run after a kill ({i})", ran.out + str(list((tiny / "lib").rglob("*"))))
            return
    check(True, f"killed 40 times, it left the old archive, the new one or none, and the next run put it right: {ended}")
    clear()
    two = [subprocess.Popen([compiler, str(repo / "build_new.jai"), "-", "libs", "tiny", BASE], env=environment(), cwd=scratch, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) for _ in range(2)]
    said = [p.communicate()[0].decode(errors="replace") for p in two]
    check(any(p.returncode == 0 for p in two) and all(p.returncode == 0 or "another `libs`" in s for p, s in zip(two, said)), "two at once: one does it, and the other does too, or says why not", said)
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

OUTCOMES = r'''
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Extensions/Testing";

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
has_a_strange_note :: () { } @test @surely_unknown
has_a_bad_timeout :: () { } @test @timeout(soon)
waits_for_the_compiler :: () { } @test @compile_time

subtests :: (t: *Test) {
    expect(run(t, "good", (t: *Test) { expect_equal(t.name, "subtests/good"); }));
    n := 5;
    expect(run(t, "with_data", (t: *Test, n: *int) { expect_equal(n.*, 5); n.* += 1; }, *n));
    expect_equal(n, 6);
} @test
a_subtest_fails :: (t: *Test) { if run(t, "bad", (t: *Test) { expect(false, "inside"); }) print("IT PASSED\n"); } @test
a_subtest_skips :: (t: *Test) { run(t, "bad", (t: *Test) { skip(t, "inside"); }); } @test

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
'''

PASSED = "passes takes_a_test is_quick_enough should_and_does should_and_crashes subtests cleans_up_in_order has_its_own_new_folder has_its_own_new_folder_too".split()
SKIPPED = {"skips": "on purpose"}
LATER = {"waits_for_the_compiler": "@compile_time", "a_subtest_skips": "inside"}
FAILED = {
    "fails": "one: got 1, expected 2 (the first of 2 failed checks)", "fails_by_name": "said so", "requires": "stops here", "fails_then_skips": "first",
    "crashes": "ended", "asserts": "ended", "ends_with_0": "without a result", "ends_with_3": "exit code 3 without a result",
    "says_it_passed": "without a result", "hangs": "timed out after 2 s", "should_and_says_another": 'without saying "word"',
    "should_and_does_not": "should fail, and didn't", "has_a_strange_note": "@surely_unknown", "has_a_bad_timeout": "@timeout(soon)",
    "a_subtest_fails": "inside", "cleanup_runs_after_require": "stops", "a_cleanup_fails": "in the cleanup", "a_cleanup_fails_after_a_skip": "in the cleanup",
}

def results_of(ran):
    found = {}
    for line in ran.results.splitlines():
        m = re.match(r"(PASS|FAIL|SKIP|LATER) test [\w/]+\.(\w+)(?:: (.*))?$", line)
        if m: found[m[2]] = (m[1], m[3] or "")
    return found

def tests():
    name = "outcomes"
    folder = repo / "libs" / name
    write(folder / "jai-libs.toml", 'version = "1"\n')
    write(folder / "module.jai", "OUTCOMES :: 1;\n")
    write(folder / "tests" / "outcomes.jai", OUTCOMES)
    write(folder / "tests" / "with_output.jai", '#import "Basic"; main :: () { print("x"); }\n')
    write(folder / "tests" / "with_output.stdout", "x")
    write(folder / "tests" / "compile_fail" / "bad.jai", "main :: () { nonsense; }\n")
    write(folder / ".build" / "tests" / "1" / "from_last_time.txt", "x")
    ran = build("test", name)
    found = results_of(ran)
    expected = {n: ("PASS", "") for n in PASSED} | {n: ("SKIP", t) for n, t in SKIPPED.items()} | {n: ("LATER", t) for n, t in LATER.items()} | {n: ("FAIL", t) for n, t in FAILED.items()}
    check(set(found) == set(expected), "it finds every test and no more", set(found) ^ set(expected))
    for n, (kind, text) in expected.items():
        check(n in found and found[n][0] == kind and text in found[n][1], f"{n}: {kind} {text}", found.get(n))
    check(ran.code != 0 and ran.done, "with failures, it gets to the end and the compiler exits with an error", ran.out)
    check(f"DONE test {name}: {len(PASSED)} passed, {len(FAILED)} failed, 1 skipped, 4 not possible here yet" in ran.results, "it counts them all", ran.results[-300:])
    check("THIS MUST NOT BE PRINTED" not in ran.out and "CLEANED UP" in ran.out, "`require` ends a test, after its cleanups")
    listed = ran.out[ran.out.rindex(" failed:\n"):]
    check(all(f".{n}:" in listed for n in FAILED), "every failure is named again at the end", listed)
    check((folder / ".build" / "tests").exists() and "its files: " in ran.out, "a failure's files are kept, and it says where")

    write(folder / "tests" / "outcomes.jai", '#import "Extensions/Testing";\npasses :: () { expect(true); } @test\n')
    passes("only passing tests", build("test", name))
    check(not (folder / ".build" / "tests").exists(), "then no temporary folders stay")
    write(folder / "tests" / "outcomes.jai", '#import "Extensions/Testing";\npasses :: () { expect(nonsense); } @test\n')
    ran = build("test", name)
    refuses("tests that don't compile", ran, "they didn't compile")
    check(ran.done and "0 passed, 1 failed" in ran.results, "an old program isn't run in their place", ran.results)
    write(folder / "tests" / "outcomes.jai", 'not_a_test :: () {}\n')
    refuses("no tests at all", build("test", name), "no tests were found")

    # Compile-time code that ends the compiler. With exit code 0, only the results file can say that it didn't get to the end.
    write(folder / "tests" / "outcomes.jai", '#import "Basic"; #import "Extensions/Testing";\npasses :: () { expect(true); } @test\n')
    passes("a good run first, for its results file", build("test", name))
    write(folder / "tests" / "outcomes.jai", '#import "Basic"; #import "Extensions/Testing";\n#run exit(0);\npasses :: () { expect(true); } @test\n')
    ran = build("test", name)
    check(not ran.done and ran.results.splitlines()[-1].startswith("UNFINISHED") and "compiling tests of libs/outcomes" in ran.results and "DONE" not in ran.results + ran.out, f"compile-time code that calls exit(0): the compiler exits {ran.code}, and nothing says DONE", ran.out + ran.results)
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
    for name in ("base", "middle"): shutil.rmtree(repo / "libs" / name)

def refusals():
    for name in ("shell", "one", "two"):
        write(repo / "libs" / name / "jai-libs.toml", 'version = "1"\nrun = ["hello"]\n')
        write(repo / "libs" / name / "examples" / "hello.jai", "main :: () {}\n")
    was = snapshot(repo)
    for command in ("libs", "test", "examples", "imports"):
        refuses(f"{command} of the paused library", build(command, "shell"), "paused by the user")
    refuses("two libraries in one run", build("test", "one", "two"), "one library a run, and this names 2: one, two")
    refuses("a library that isn't there", build("test", "three"), "is called three")
    refuses("a command that isn't there", build("frobnicate", "one"), "no command `frobnicate`")
    for command in ("generate", "integration", "all"): refuses(f"`{command}`, which isn't here", build(command, "one"), command)
    check(snapshot(repo) == was, "none of that wrote a file")

make_repository()
make_shims()
wanted = [a for a in sys.argv[3:] if a != "--net"]
PARTS = (fetching, bad_packages, links_in_the_checkout, locks, killed_at_any_moment, disk_trouble, old_builds, tests, imports, refusals)
if set(wanted) - {p.__name__ for p in PARTS}: sys.exit(f"the parts are {[p.__name__ for p in PARTS]}")
for part in PARTS:
    if wanted and part.__name__ not in wanted: continue
    print(f"---- {part.__name__}", flush=True)
    part()
check(not started.exists(), "no compiler was started by name", started.read_text() if started.exists() else "")
print(f"DONE check: {checks} checks, {failures} failed")
sys.exit(1 if failures else 0)
