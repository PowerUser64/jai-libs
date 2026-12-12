"""Runs build_new.jai on real libraries, and compares the tests it runs with those that `jacket test` runs.

    python3 -I tests/build/compare.py <library>...

For each library: `libs` (which downloads), `imports`, `examples` and `test`, each in a run of its own that must exit with 0 and end its results file with a DONE line.
Then `jacket test`, as the old build runs it. Every @test procedure must be in both, with the same result, but for those the new
build says it can't run yet (LATER). It needs Jacket on PATH. The new build is given a PATH where `jaic` and `jacket` are programs that leave a note, or on Windows one without the folders that hold them.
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

def new_build(command, library):
    folders = [f for f in os.environ["PATH"].split(os.pathsep) if not (os.name == "nt" and any((Path(f) / f"{n}.exe").exists() for n in ("jaic", "jacket")))]
    env = dict(os.environ, PATH=os.pathsep.join([str(shims), *folders]))
    results = REPO / ".build" / "results" / f"{command}-{library}.txt"
    start = time.time()
    p = subprocess.run([compiler, str(REPO / "build_new.jai"), "-", command, library], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    took = time.time() - start
    lines = results.read_text().splitlines() if results.exists() else [""]
    ok = p.returncode == 0 and lines[-1].startswith("DONE ")
    print(f"{'ok  ' if ok else 'FAIL'}  {command} {library}: {lines[-1]} ({took:.1f} s)", flush=True)
    if not ok:
        wrong.append(f"{command} {library}")
        print(p.stdout.decode(errors="replace"), flush=True)
    return lines, took

def key(library, name):
    """The old runner says orm::name, and the new one sqlite/orm.name."""
    root, _, rest = name.rpartition("::")
    return ("" if root in ("", library) else root, rest)

def compare(library):
    for command in ("libs", "imports", "examples"): new_build(command, library)
    lines, new_took = new_build("test", library)
    new = {}
    for line in lines:
        m = re.match(r"(PASS|FAIL|SKIP|LATER) test ([\w/-]+)\.(\w+)", line)
        if m: new[m[2].partition("/")[2], m[3]] = {"PASS": "passed", "FAIL": "failed", "SKIP": "skipped", "LATER": "later"}[m[1]]
    folder = next(REPO / group / library for group in ("bindings", "libs", "ports") if (REPO / group / library).is_dir())
    start = time.time()
    p = subprocess.run([jacket, "test", "--format", "json"], cwd=folder, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    old_took = time.time() - start
    old, kinds = {}, Counter()
    for line in p.stdout.decode(errors="replace").splitlines():
        if not line.startswith("{"): continue
        e = json.loads(line)
        if e.get("type") != "test" or e["event"] in ("started", "slow"): continue
        kinds[e["kind"]] += 1
        if e["kind"] == "test": old[key(library, e["name"])] = e["event"]
    differ = {k: (old.get(k), new.get(k)) for k in old.keys() | new.keys() if old.get(k) != new.get(k) and new.get(k) != "later"}
    later = sorted(k[1] for k, v in new.items() if v == "later")
    same = sum(1 for k in old if old[k] == new.get(k))
    ok = old and not differ
    print(f"{'ok  ' if ok else 'FAIL'}  {library}: {same} of {len(old)} tests the same; only the old build ran {dict((k, n) for k, n in kinds.items() if k != 'test')}; not here yet {later}; old {old_took:.1f} s, new {new_took:.1f} s", flush=True)
    if not ok:
        wrong.append(f"{library} compared")
        print(f"old, new: {differ}\n{p.stderr.decode(errors='replace')[-3000:]}", flush=True)

for library in sys.argv[1:]: compare(library)
if started.exists(): wrong.append("a compiler was started: " + started.read_text())
shutil.rmtree(shims)
print(f"DONE compare: {len(sys.argv) - 1} libraries, {len(wrong)} wrong {wrong}")
sys.exit(1 if wrong or len(sys.argv) < 2 else 0)
