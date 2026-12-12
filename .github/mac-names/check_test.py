#!/usr/bin/env python3
"""Tests check.py: python3 -I .github/mac-names/check_test.py"""
import importlib.util, shutil, subprocess, sys, tempfile
from pathlib import Path
here = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("check", here / "check.py"); c = importlib.util.module_from_spec(spec); spec.loader.exec_module(c)
failed = checks = 0

def check(got, want, what):
    global failed, checks
    checks += 1
    print("ok   " if got == want else "FAIL ", what, "" if got == want else f": got {got}, want {want}")
    failed += got != want

good = {name: f"jobs:\n{line}\n    steps:\n" for name, line in c.ALLOWED}
def case(what, changes, *want):
    """want: how each problem begins"""
    got = c.problems({**good, **changes})
    check([g[:len(w)] for g, w in zip(got, want)] + [g for g in got[len(want):]] + [""] * (len(want) - len(got)), list(want), what)

case("the allowed lines, once each", {})
for name, line in c.ALLOWED:
    other = "zstd.yml"
    case(f"{name}: a second such line", {name: good[name] + line + "\n"}, f"{name}:4 names")
    case(f"{name}: another line that names a Mac", {name: good[name] + "    runs-on: macos-15-large\n"}, f"{name}:4 names")
    case(f"{name}: the line is changed", {name: good[name].replace("macos-15", "macos-15-xlarge", 1)}, f"{name}:2 names", f"{name} doesn't have")
    case(f"{name}: the line is indented otherwise", {name: good[name].replace(line, "  " + line)}, f"{name}:2 names", f"{name} doesn't have")
    case(f"{name}: the line has more after it", {name: good[name].replace(line, line + " # x")}, f"{name}:2 names", f"{name} doesn't have")
    case(f"{name}: the line is gone", {name: "jobs:\n"}, f"{name} doesn't have")
    case(f"{name}: the same line in another file", {other: good[name]}, f"{other}:2 names")
    case(f"{name}: moved to another file", {name: "jobs:\n", other: good[name]}, f"{other}:2 names", f"{name} doesn't have")
case("a workflow of its own with a Mac", {"new.yml": "jobs:\n  a:\n    runs-on: macos-15-intel\n"}, "new.yml:3 names")
case("a comment only", {"new.yml": "# macos-15\n    # on macos-15\n"})
case("a comment after something", {"new.yml": "  os: x # macos-15\n"}, "new.yml:1 names")
case("the ones that list their own", {name: "  os: macos-15\n" for name in c.LIST_THEIR_OWN})

# The whole, on this repository's workflows, and on a copy with one more line.
with tempfile.TemporaryDirectory() as t:
    copy = Path(t) / ".github"; shutil.copytree(here.parent / "workflows", copy / "workflows"); (copy / "mac-names").mkdir(); shutil.copy(here / "check.py", copy / "mac-names")
    def whole(): return subprocess.run([sys.executable, "-I", "-B", str(copy / "mac-names/check.py")], capture_output=True, text=True)
    p = whole(); check((p.returncode, p.stdout), (0, "No other workflow names a macOS runner\n"), "the whole: the workflows as they are")
    with open(copy / "workflows/zstd.yml", "a", encoding="utf-8") as f: f.write("    runs-on: macos-15\n")
    p = whole(); check((p.returncode, p.stdout.startswith("::error::zstd.yml:"), len(p.stdout.splitlines())), (1, True, 1), "the whole: one more line")

print(f"{checks} checks, {failed} failed"); sys.exit(1 if failed else 0)
