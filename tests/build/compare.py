"""Runs build_new.jai on real libraries, and compares the tests it runs with those that `jacket test` runs.

    python3 -I tests/build/compare.py [generators] <library>...

For each library: `libs` (which downloads), `examples`, `imports` and `test`, each in a run of its own that must exit with 0 and end its results file with a DONE line.
A binding with a generator also does `generate <library> check`. With the word `generators` that's all, after `libs`.
On a Mac whose Xcodes all have a libclang that's too old, xcodes.sh sets NO_GENERATOR_HERE. Each `generate` must fail then, and for that reason alone. So when it works one day, this fails.
`rejections` follows for a library with programs that must not compile, in parts, each part's reasons checked by check_rejections.
Then `jacket test`, as the old build runs it. What the manifest's `tests_need` lists is built for it first here, as the tests don't build it themselves. Every @test procedure and every such program must be in both, with the same result, but for those the new
build says it can't run yet (LATER). Examples in doc comments are compared by file and line. The new build also runs those
in comments that document nothing, such as the one at the top of a file that module.jai loads. They're counted, and must pass. It needs Jacket on PATH. The new build is given a PATH where `jaic` and `jacket` are programs that leave a note, or on Windows one without the folders that hold them.
"""
import json, os, re, shutil, subprocess, sys, tempfile, time
from collections import Counter
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent.parent
compiler, jacket = shutil.which("jaic"), shutil.which("jacket")
if not compiler or not jacket: sys.exit("jaic and jacket must be on PATH")
wrong = []
sys.stdout.reconfigure(errors="replace")

shims = Path(tempfile.mkdtemp())
started = shims / "started"
for name in ("jaic", "jacket"):
    if os.name != "nt":
        (shims / name).write_text(f'#!/bin/sh\necho {name} >> "{started}"\nexit 99\n')
        (shims / name).chmod(0o755)

TOO_OLD = "no generator can run with this Xcode: its libclang has no "

def without_compilers():
    folders = [f for f in os.environ["PATH"].split(os.pathsep) if not (os.name == "nt" and any((Path(f) / f"{n}.exe").exists() for n in ("jaic", "jacket")))]
    return dict(os.environ, PATH=os.pathsep.join([str(shims), *folders]))

def generators_work(library):
    """`generate <library> check`, or that it can't work here."""
    if not os.environ.get("NO_GENERATOR_HERE"): new_build("generate", library, "check"); return
    results = REPO / ".build" / "results" / f"generate-{library}.txt"
    results.unlink(missing_ok=True)
    p = subprocess.run([compiler, str(REPO / "build_new.jai"), "-", "generate", library, "check"], env=without_compilers(), stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    lines = results.read_text().splitlines() if results.exists() else []
    failed = [line for line in lines if line.startswith("FAIL")]
    ok = p.returncode != 0 and len(failed) == 1 and failed[0].startswith(f"FAIL generated files of {library}: {TOO_OLD}") and lines[-1].startswith("DONE ")
    print(f"{'ok  ' if ok else 'FAIL'}  generate {library}: it can't work here, and says so", flush=True)
    if not ok: wrong.append(f"generate {library}"); print(p.stdout.decode(errors="replace"), flush=True)

def new_build(command, library, *words):
    results = REPO / ".build" / "results" / f"{command}-{library}.txt"
    start = time.time()
    code, printed, peak = run_measured([compiler, str(REPO / "build_new.jai"), "-", command, library, *words], without_compilers())
    took = time.time() - start
    lines = results.read_text().splitlines() if results.exists() else [""]
    ok = code == 0 and lines[-1].startswith("DONE ")
    print(f"{'ok  ' if ok else 'FAIL'}  {command} {library}: {lines[-1]} ({took:.1f} s; {ended_so(code, peak)})", flush=True)
    if not ok:
        wrong.append(f"{command} {library}")
        print(printed.decode(errors="replace"), flush=True)
    return lines, took, printed.decode(errors="replace")

def run_measured(args, env=None):
    """Runs the compiler. What it printed, its exit code, and the most memory that it had: one that runs out of it can end without a word. On Windows that's what it had asked for, which is what can be refused there."""
    p = subprocess.Popen(args, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    out = p.stdout.read()
    p.stdout.close()
    if os.name == "nt":
        import ctypes
        from ctypes import wintypes
        p.wait()
        class Memory(ctypes.Structure): _fields_ = [("size", wintypes.DWORD), ("faults", wintypes.DWORD)] + [(n, ctypes.c_size_t) for n in "peak_working working peak_paged paged peak_nonpaged nonpaged pagefile peak_pagefile".split()]
        memory = Memory(); memory.size = ctypes.sizeof(memory)
        ask = ctypes.WinDLL("kernel32").K32GetProcessMemoryInfo
        ask.argtypes, ask.restype = [wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD], wintypes.BOOL
        peak = memory.peak_pagefile if ask(int(p._handle), ctypes.byref(memory), memory.size) else 0
    else:
        _, status, used = os.wait4(p.pid, 0)
        p.returncode = os.waitstatus_to_exitcode(status)
        peak = used.ru_maxrss * (1 if sys.platform == "darwin" else 1024)
    return p.returncode, out, peak

def ended_so(code, peak): return f"exit code {code}{f' ({code & 0xffffffff:#x})' if code < 0 or code > 255 else ''}, at most {peak / 2**30:.1f} GB"

def key(library, name):
    """The old runner says orm::name and json::name, and the new one sqlite/orm.name and sqlite/orm/json.name."""
    root, _, rest = name.rpartition("::")
    return ("" if root in ("", library) else root, rest)

def built_for_jacket(library, folder):
    """What the tests need, built for `jacket test` with the compiler on PATH, and listed where JAI_LIBS_BUILT says, as the new build does (build_new/built_first.jai): no test starts a compiler,
    and one that finds the variable unset fails. A build script writes its files beside itself; a program is written here. The environment for `jacket test`."""
    manifest = (folder / "jai-libs.toml").read_text()
    listed = re.search(r"(?m)^tests_need\s*=\s*\[(.*)\]", manifest)
    names = re.findall(r'"([^"]+)"', listed[1]) if listed else []
    if not names: return None
    made = shims / f"built-{library}"
    made.mkdir()
    (made / "built.started").write_text("")
    lines = []
    for name in names:
        program = made / (name.replace("/", "-") + (".exe" if os.name == "nt" else ""))
        exe = [] if Path(name).name == "build" else ["-exe", str(program)]
        p = subprocess.run([compiler, f"{name}.jai", "-import_dir", str(REPO / "libs"), "-import_dir", str(REPO / "bindings"), *exe], cwd=folder, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if p.returncode != 0:
            wrong.append(f"building {library}'s {name} for jacket test")
            print(f"FAIL  building {library}'s {name} for jacket test:\n{p.stdout.decode(errors='replace')[-5000:]}", flush=True)
            continue
        lines.append(f"{name}\t{program if exe else ''}")
    (made / "built").write_text("".join(f"{line}\n" for line in lines))
    return dict(os.environ, JAI_LIBS_BUILT=str(made / "built"))

def read_old(project, library, module, old, kinds, told, env=None):
    """`jacket test` in a folder. `module` is "" for the library's own, and otherwise the name of a module that's a project of its own."""
    p = subprocess.run([jacket, "test", "--format", "json"], cwd=project, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    for line in p.stdout.decode(errors="replace").splitlines():
        if not line.startswith("{"): continue
        e = json.loads(line)
        if e.get("type") != "test" or e["event"] in ("started", "slow"): continue
        kinds[e["kind"]] += 1
        if e["event"] not in ("passed", "skipped", "ignored"): told[e["name"]] = f"{e.get('failures')}\n---- standard output ----\n{e.get('stdout')}\n---- standard error ----\n{e.get('stderr')}"
        if e["kind"] in ("test", "golden", "compile_fail"):
            root, name = key(library, e["name"])
            old[root or module, name] = e["event"]
        if e["kind"] == "doc": old["doc", f"{Path(e['file']).resolve().relative_to(REPO).as_posix()}:{e['line']}"] = "skipped" if e["event"] == "ignored" else e["event"]
    return p.stderr.decode(errors="replace")

def programs_that_must_not_compile(folder):
    """How many `rejections` has to try."""
    count = 0
    for path in folder.rglob("*.jai"):
        if "tests" not in path.relative_to(folder).parts or ".build" in path.parts: continue
        first = path.read_text(errors="replace").split("\n", 1)[0]
        if first.startswith("// test:") and ("compile_fail(" in first or "warns(" in first): count += 1
    return count

def rejections(library, folder):
    count = programs_that_must_not_compile(folder)
    verdicts = {}
    parts = -(-count // 27)
    for part in range(1, parts + 1):
        words = [f"{part}/{parts}"] if parts > 1 else []
        name = f"rejections-{library}" + (f"-{part}-of-{parts}" if parts > 1 else "")
        code, printed, peak = run_measured([compiler, str(REPO / "build_new.jai"), "-", "rejections", library, *words])
        log = shims / f"{name}.log"
        log.write_bytes(printed)
        named = re.search(rb"(?m)^CHECK WITH (.*) <that file> ", printed)
        reader = Path(named[1].decode()) if named else Path("not named")
        read = subprocess.run([str(reader), str(log), str(REPO / ".build" / "results" / f"{name}.txt")], stdout=subprocess.PIPE, stderr=subprocess.STDOUT) if reader.exists() else None
        out = read.stdout.decode(errors="replace") if read else printed.decode(errors="replace")
        ok = read is not None and read.returncode == 0
        print(f"{'ok  ' if ok else 'FAIL'}  rejections {library} {' '.join(words)}: {out.splitlines()[-1] if out else ''} ({ended_so(code, peak)})", flush=True)
        if not ok: wrong.append(name); print(out[-5000:], flush=True)
        for line in out.splitlines() + (REPO / ".build" / "results" / f"{name}.txt").read_text().splitlines():
            m = re.match(r"(PASS|FAIL|SKIP) (\S+)\.jai(:|$)", line)
            if m: verdicts[program_key(library, folder, m[2])] = {"PASS": "passed", "FAIL": "failed", "SKIP": "skipped"}[m[1]]
    return verdicts

def program_key(library, folder, path):
    """bindings/sqlite/orm/tests/a/b is orm's a/b."""
    root, _, rest = path.removeprefix(str(folder.relative_to(REPO).as_posix())).partition("/tests/")
    return root.strip("/").rpartition("/")[2], rest

def compare(library):
    for command in ("libs", "examples", "imports"): new_build(command, library)   # `examples` fetches what their folders need, and `imports` doesn't
    lines, new_took, printed = new_build("test", library)
    new = {}
    for line in lines:
        m = re.match(r"(PASS|FAIL|SKIP|LATER) test ([\w/-]+)\.(\w+)", line)
        if m: new[m[2].partition("/")[2].rpartition("/")[2], m[3]] = {"PASS": "passed", "FAIL": "failed", "SKIP": "skipped", "LATER": "later"}[m[1]]
    says_ignore = set()
    folder = next(REPO / group / library for group in ("bindings", "libs", "ports") if (REPO / group / library).is_dir())
    for line in lines:
        m = re.match(r"(PASS|FAIL|SKIP) program (\S+)\.jai(:|$)", line)
        if m: new[program_key(library, folder, m[2])] = {"PASS": "passed", "FAIL": "failed", "SKIP": "skipped"}[m[1]]
        m = re.match(r"(PASS|FAIL|SKIP) doc example (\S+:\d+)(:|$)(.*)", line)
        if m: new["doc", m[2]] = {"PASS": "passed", "FAIL": "failed", "SKIP": "skipped"}[m[1]]
        if m and m[1] == "SKIP" and m[4] == " it says ignore": says_ignore.add(("doc", m[2]))
    new.update(rejections(library, folder))
    # On linux-x64 what comes out has to be what's in git. Elsewhere, it has to compile.
    if (folder / "tools" / "generate.jai").exists(): generators_work(library)
    start = time.time()
    # A module that's a project of its own, such as audio-plugin's standalone, isn't in its library's `jacket test`. The new build runs it with its library.
    modules = [m.parent for m in sorted(folder.glob("**/jacket.toml")) if m.parent != folder and (m.parent / "tests").is_dir() and not {"examples", "tests", ".build"} & set(m.parent.relative_to(folder).parts)]
    old, kinds, told = {}, Counter(), {}
    env = built_for_jacket(library, folder)
    said = "".join(read_old(project, library, "" if project == folder else project.name, old, kinds, told, env) for project in [folder, *modules])
    old_took = time.time() - start
    more = [k for k, v in new.items() if k[0] == "doc" and k not in old and (v == "passed" or k in says_ignore)]   # one that says ignore is never run, by neither
    for k in more: del new[k]
    differ = {k: (old.get(k), new.get(k)) for k in old.keys() | new.keys() if old.get(k) != new.get(k) and new.get(k) != "later"}
    later = sorted(k[1] for k, v in new.items() if v == "later")
    same = sum(1 for k in old if old[k] == new.get(k))
    ok = old and not differ
    print(f"{'ok  ' if ok else 'FAIL'}  {library}: {same} of {len(old)} tests the same, {kinds['doc']} of them doc examples; {len(more)} more doc examples that only the new build runs; not here yet {later}; old {old_took:.1f} s, new {new_took:.1f} s", flush=True)
    if not ok:
        wrong.append(f"{library} compared")
        print(f"old, new: {differ}\n{said[-3000:]}", flush=True)
        # What each failed test printed, so that one that fails once in a while can be understood afterwards. A run of the new build that failed has been printed already.
        for name, text in told.items(): print(f"======== the old build's {name}\n{text[-8000:]}", flush=True)
        if any(v == "failed" for v in new.values()) and f"test {library}" not in wrong: print(f"======== the new build\n{printed[-20000:]}", flush=True)

libraries = sys.argv[1:]
if libraries[:1] == ["generators"]:
    libraries = [l for l in libraries[1:] if list(REPO.glob(f"*/{l}/tools/generate.jai"))]
    for library in libraries: new_build("libs", library); generators_work(library)
else:
    for library in libraries: compare(library)
if started.exists(): wrong.append("a compiler was started: " + started.read_text())
shutil.rmtree(shims)
print(f"DONE compare: {len(libraries)} libraries, {len(wrong)} wrong {wrong}")
sys.exit(1 if wrong or not libraries else 0)
