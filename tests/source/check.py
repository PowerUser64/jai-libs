"""Checks what `build_new.jai libs <library> force` and `shared` do when things go wrong, and what they leave. No network, and a C compiler is all it needs.

    python3 -I tests/source/check.py <jaic> <folder, not there yet>

It works in a copy of the parts of this repository that it needs, made in that folder, with a made-up library in it. Linux and macOS, and Windows from a Visual Studio prompt.
"""
import hashlib, io, shutil, subprocess, sys, tarfile, zipfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent.parent
JAIC, TOP = sys.argv[1], Path(sys.argv[2]).resolve()
WINDOWS = sys.platform == "win32"
repo = TOP / "repo"
made = repo / "bindings" / "made"
checks = failures = 0

def check(ok, what, out=""):
    global checks, failures
    checks += 1
    if not ok: failures += 1; print(f"FAIL {what}\n{out[-3000:]}", flush=True)

def build(*words):
    done = subprocess.run([JAIC, str(repo / "build_new.jai"), "-", *words], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, cwd=TOP)
    return done.returncode, done.stdout.decode(errors="replace")

def passes(what, words, *says):
    code, out = build(*words)
    check(code == 0 and "DONE" in out and all(s in out for s in says), what, out)

def refuses(what, words, *says):
    code, out = build(*words)
    check(code != 0 and all(s in out for s in says), what, out)

def script(body, top=""):
    (made / "tools" / "build_libs.jai").write_text(f'{top}#load "../../../tools/build_common.jai";\nmain :: () {{\n    set_working_directory(tprint("%..", #filepath));\n{body}\n}}\n', encoding="utf-8")

ARCHIVE = "made.lib" if WINDOWS else "libmade.a"
PLATFORM = None
COMPILE = '    archive_objects(compile_c(.["tools/made.c"], ".build/obj", .[]), OUT);\n'
def out_of(body): return f'    #if OS == .WINDOWS file := "made.lib"; else file := "libmade.a";\n    OUT := tprint("lib/%/%", host_platform(), file);\n{body}'

TOP.mkdir()
for d in ("build_new", "tools"): shutil.copytree(REPO / d, repo / d, ignore=shutil.ignore_patterns("__pycache__"))
shutil.copy(REPO / "build_new.jai", repo)
for d in ("tools", "vendor"): (made / d).mkdir(parents=True)
(made / "jai-libs.toml").write_text('archive = "made"\nversion = "1.0"\nrun = []\ncompile = []\n')
(made / "module.jai").write_text("")
(made / "tools" / "made.c").write_text("int made(void) { return 1; }\n")
(made / "vendor" / "made.h").write_text("old\n")

script(out_of(COMPILE + '    write_entire_file("vendor/made.h", "new\\n");\n    print("words:");\n    for get_command_line_arguments() if it_index print(" %", it);\n    print("\\n");'))
passes("a first build", ["libs", "made", "force", "jobs=3"], "PASS archive of made: built from source", "words: force jobs=3")
lib = next(p for p in (made / "lib").iterdir() if p.is_dir())
PLATFORM = lib.name
check([p.name for p in (made / "lib").iterdir()] == [PLATFORM], "nothing is left beside the archive")
check(sorted(p.name for p in lib.iterdir()) == sorted([ARCHIVE, ".built-here"]), "and nothing but the archive is in it, and the build's record of it")
# The record says where the archive is from, so the next `libs` keeps it (and doesn't compare it with a published one) and knows it from one that its user keeps.
check((lib / ".built-here").read_text().startswith("Built from source here"), "which says that it was built from source", (lib / ".built-here").read_text())
check((made / "vendor" / "made.h").read_text() == ("new\n" if PLATFORM == "linux-x64" else "old\n"), "what comes from the sources is replaced on linux-x64")
check(not (made / ".build" / "obj").exists(), "the script wrote nothing in the library itself")
time = (made / "vendor" / "made.h").stat().st_mtime_ns
code, out = build("libs", "made", "force")
check(code == 0 and "vendor/made.h: written" not in out and (made / "vendor" / "made.h").stat().st_mtime_ns == time, "where nothing differs, nothing is written or named", out)
if PLATFORM == "linux-x64":
    (made / "vendor" / "made.h").write_text("an edit\n")
    passes("an edit in vendor/ is replaced, as by the old build, and named", ["libs", "made", "force"], "bindings/made/vendor/made.h: written")
    check((made / "vendor" / "made.h").read_text() == "new\n", "with what the sources have")
good = (lib / ARCHIVE).read_bytes()
passes("an archive that was built here is kept", ["libs", "made"], "here, built here from source, and as it was")
code, out = build("libs", "made")
check(code == 0 and "kept as one of your own" not in out, "and isn't taken for one that its user keeps", out)

(lib / "beside.txt").write_text("kept")
for what, body, says in (
    ("a script that fails", COMPILE + '    die("on purpose");', "ended with exit code 1"),
    ("a script that writes nothing", "", "wrote no"),
    ("a script that writes something else", '    make_directory_if_it_does_not_exist(tprint("lib/%", host_platform()), recursive = true); write_entire_file(OUT, "not an archive");', "isn't an archive of objects"),
    ("an archive that's cut off", COMPILE + '    text := read_entire_file(OUT); text.count -= 100; write_entire_file(OUT, text);', "cut off"),
    ("a script that doesn't compile", "    nonsense();", "doesn't compile"),
    ("a download in an offline build", '    download("https://127.0.0.1:1/x", ".build/x");', "JAI_LIBS_OFFLINE"),
):
    script(out_of(body))
    refuses(what, ["libs", "made", "force", "offline"], says)
    check((lib / ARCHIVE).read_bytes() == good and (lib / "beside.txt").exists() and [p.name for p in (made / "lib").iterdir()] == [PLATFORM], f"{what}: what was there is as it was")

# A source that's here already, in .build/downloads: used, and checked each time. As a .zip, which Linux' tar can't read.
downloads = made / ".build" / "downloads"
downloads.mkdir(parents=True)
with zipfile.ZipFile(downloads / "made.zip", "w") as z: z.writestr("made-1/from_zip.c", "int from_zip(void) { return 2; }\n")
digest = hashlib.sha256((downloads / "made.zip").read_bytes()).hexdigest()
unpack = '    fetch_and_unpack("https://127.0.0.1:1/made.zip", "%s", ".build/made.zip", ".build");\n    archive_objects(compile_c(.[".build/made-1/from_zip.c"], ".build/obj", .[]), OUT);'
script(out_of(unpack % digest))
passes("sources that are here, offline", ["libs", "made", "force", "offline"], "built from source")
check(b"from_zip" in (lib / ARCHIVE).read_bytes() and not (lib / "beside.txt").exists(), "the new archive takes the place of all that was there")
good = (lib / ARCHIVE).read_bytes()
script(out_of(unpack % ("0" * 64)))
refuses("sources that aren't what they should be", ["libs", "made", "force", "offline"], "ended with exit code 1", "sha256 mismatch")
check((lib / ARCHIVE).read_bytes() == good and (downloads / "made.zip").exists(), "then the archive and the download stay")

def packed(*entries, format=tarfile.GNU_FORMAT):
    """made.tar.gz in .build/downloads, of (name, text, or None for a link to x)."""
    with tarfile.open(downloads / "made.tar.gz", "w:gz", format=format) as t:
        for name, text in entries:
            i = tarfile.TarInfo(name)
            if text is None: i.type, i.linkname = tarfile.SYMTYPE, "x"; t.addfile(i)
            else: i.size = len(text); t.addfile(i, io.BytesIO(text))
    return hashlib.sha256((downloads / "made.tar.gz").read_bytes()).hexdigest()

SOURCE = ("made-1/from_tar.c", b"int from_tar(void) { return 3; }\n")
untar = unpack.replace("made.zip", "made.tar.gz").replace("from_zip", "from_tar")
looks = '\n    print("a link: %\\n", file_exists(".build/made-1/link"));'
# As libgit2's has it, and as a record in UTF-8, which Windows' tar can't list, so the build fails there and says so. None of the libraries has one.
for format in (tarfile.GNU_FORMAT, tarfile.PAX_FORMAT):
    script(out_of(untar % packed(SOURCE, ("made-1/\u8fd9", b"x"), ("made-1/link", None), format=format) + looks))
    if WINDOWS and format == tarfile.PAX_FORMAT: refuses("a name that Windows' tar can't list", ["libs", "made", "force", "offline"], "tar -tf failed")
    else: passes("sources with a name that isn't ASCII, and a link, which is left out", ["libs", "made", "force", "offline"], "built from source", "a link: false")
good = (lib / ARCHIVE).read_bytes()
for bad in ("../out.txt", "made-1/../../out.txt", "/out.txt", "made-1\\350\\out.txt", "made-1/a\\b", "C:/out.txt"):
    script(out_of(untar % packed(SOURCE, (bad, b"x"))))
    refuses(f"sources with {bad}", ["libs", "made", "force", "offline"], "unsafe path in archive")
    check((lib / ARCHIVE).read_bytes() == good and not list(TOP.rglob("out.txt")), f"{bad} isn't unpacked, and the archive stays")

# A build that gives its compiler absolute paths: the archive has the path in the repository, so it's the same each time. MSVC has no flag for it.
if not WINDOWS:
    (made / "tools" / "file.c").write_text("const char *made_file(void) { return __FILE__; }\n")
    archives = []
    for _ in range(2):
        script(out_of('    archive_objects(compile_c(.[tprint("%/tools/file.c", get_working_directory())], ".build/obj", .[path_map_flag()]), OUT);'))
        passes("a build with absolute paths", ["libs", "made", "force", "offline"])
        archives.append((lib / ARCHIVE).read_bytes())
    check(archives[0] == archives[1] and str(made.resolve() / "tools" / "file.c").encode() in archives[0] and b"/.build/r-" not in archives[0], "its archive names the repository's folder, and is the same twice")
good = (lib / ARCHIVE).read_bytes()

# Killed while the new files moved in: what was there comes back.
lib.rename(made / "lib" / f"{PLATFORM}.before-build")
lib.mkdir()
passes("a build that was killed before its archive was in place", ["libs", "made"], "what was there before it is back")
check((lib / ARCHIVE).read_bytes() == good and [p.name for p in (made / "lib").iterdir()] == [PLATFORM], "and it is")

for what, words, says in (("force and prebuilt-only", ["force", "prebuilt-only"], "says not to"), ("a word for the script, without force", ["jobs=2"], "goes with `force`"), ("another platform", ["force", "target=linux-arm64"], "no library, and no word")):
    refuses(what, ["libs", "made", *words], says)
refuses("a shared library without a script for it", ["shared", "made"], "it has no tools/make_shared.jai")

if sys.platform == "linux":
    (made / "tools" / "make_shared.jai").write_text('#load "../../../tools/build_common.jai";\nmain :: () {\n    set_working_directory(tprint("%..", #filepath));\n    make_shared_library(tprint("lib/%/libmade.a", host_platform()), tprint("lib/%/libmade.so", host_platform()));\n}\n')
    passes("a shared library", ["shared", "made", "local"], "PASS shared library of made")
    check((lib / "libmade.so").read_bytes()[:4] == b"\x7fELF" and (lib / ARCHIVE).read_bytes() == good, "it's beside the archive")
    so = (lib / "libmade.so").read_bytes()
    (lib / ".prebuilt.sha256").write_text(f"{'0' * 64}\n{hashlib.sha256(good).hexdigest()}  libmade.a\n{hashlib.sha256(so).hexdigest()}  libmade.so\n")
    refuses("a shared library that was downloaded", ["shared", "made", "local"], "was downloaded with its archive, so it stays")
    check((lib / "libmade.so").read_bytes() == so, "and it does")

print(f"DONE check source: {checks} checks, {failures} failed")
sys.exit(1 if failures else 0)
