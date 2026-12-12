#!/usr/bin/env python3
"""Tests decide.py: python3 -I .github/macs-daily/decide_test.py. It needs git, and no network."""
import importlib.util, json, os, subprocess, sys, tempfile
from pathlib import Path
here = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("decide", here / "decide.py"); d = importlib.util.module_from_spec(spec); spec.loader.exec_module(d)
failed = checks = 0

def check(got, want, what):
    global failed, checks
    checks += 1
    print("ok   " if got == want else "FAIL ", what, "" if got == want else f": got {got}, want {want}")
    failed += got != want

PATHS = ["build.jai", "tests/demo/**", "tools/**", "*/*/jai-libs.toml", "!tools/notes/**", "!**.md", "tools/READ.md"]
GREEN, RED = ["success", "success"], ["success", "failure"]
def run(sha, macs): return {"sha": sha * 8, "url": f"https://example.com/{sha}", "macs": macs}

def case(what, runs, changed, start, red=False):
    """changed: {sha: files since then}"""
    asked = []
    def since(sha): asked.append(sha[0]); return changed.get(sha[0])
    s, r, why = d.decide(iter(runs), since, PATHS)
    check((s, r), (start, red), what)
    return why, asked

case("no run before", [], {}, True)
case("no push since", [run("a", GREEN)], {"a": []}, False)
case("a push outside the paths", [run("a", GREEN)], {"a": ["README.md", "libs/dsp/fft.jai", "tools/notes/x.jai", "tools/OTHER.md"]}, False)
case("a push inside", [run("a", GREEN)], {"a": ["tools/x.jai"]}, True)
case("a push inside, by a Markdown file that counts", [run("a", GREEN)], {"a": ["tools/READ.md"]}, True)
case("several pushes, the first of them inside", [run("a", GREEN)], {"a": ["build.jai", "README.md", "docs/x.md"]}, True)
case("several pushes, the last of them inside", [run("a", GREEN)], {"a": ["README.md", "docs/x.md", "bindings/zstd/jai-libs.toml"]}, True)
case("several pushes, all outside", [run("a", GREEN)], {"a": ["README.md", "docs/x.md", "bindings/zstd/module.jai"]}, False)
_, asked = case("yesterday's was cancelled, with a push before it", [run("b", ["cancelled", "cancelled"]), run("a", GREEN)], {"a": ["build.jai"], "b": []}, True)
check(asked, ["a"], "it goes by the last one that was tested, not by the cancelled one")
case("one Mac was cancelled, and the other green", [run("b", ["success", "cancelled"]), run("a", GREEN)], {"a": ["build.jai"], "b": []}, True)
case("yesterday's is still going", [run("b", ["success", None]), run("a", GREEN)], {"a": ["build.jai"], "b": []}, True)
case("cancelled, but nothing had changed since the one before", [run("b", ["cancelled", "cancelled"]), run("a", GREEN)], {"a": [], "b": []}, False)
_, asked = case("days on which no Mac started lie between", [run("c", []), run("b", []), run("a", GREEN)], {"a": ["tools/x.jai"], "b": [], "c": []}, True)
check(asked, ["a"], "they don't count as tested")
case("only runs without Macs", [run("b", []), run("c", [])], {"b": [], "c": []}, True)
why, _ = case("red, and no push since", [run("a", RED)], {"a": []}, False, red=True)
check("still red" in why and "example.com/a" in why, True, "it says so, and where")
case("red, and a push outside the paths", [run("a", RED)], {"a": ["README.md"]}, False, red=True)
case("red, and days without a Mac since", [run("c", []), run("b", []), run("a", RED)], {"a": []}, False, red=True)
case("red, and a push inside", [run("a", RED)], {"a": ["build.jai"]}, True)
case("red by running out of time", [run("a", ["timed_out", "success"])], {"a": []}, False, red=True)
case("red before, and green since", [run("b", GREEN), run("a", RED)], {"a": ["build.jai"], "b": []}, False)
case("the tested commit isn't there any more", [run("a", GREEN)], {}, True)

# GitHub's patterns.
for p, f, want in (("a/*", "a/b", True), ("a/*", "a/b/c", False), ("a/**", "a/b/c", True), ("**/x", "x", True), ("**/x", "a/b/x", True), ("**.md", "a/b.md", True), ("**.md", "a/b.mdx", False), ("a.b", "axb", False), ("a/*/t*.jai", "a/b/tx.jai", True)):
    check(d.counts([p], f), want, f"{p} and {f}")
check(d.counts(["a/**", "!a/b", "a/b"], "a/b"), True, "the last pattern that matches decides")
check(d.counts(["!a/b", "a/**"], "a/b"), True, "so a ! before the others takes nothing away")

# The real workflows, in a repository of their own.
root = here.parent.parent
for w in ("consumer.yml", "integration.yml"):
    paths = d.paths_of((root / ".github/workflows" / w).read_text(encoding="utf-8"))
    check(d.counts(paths, "build.jai") and d.counts(paths, f".github/workflows/{w}") and not d.counts(paths, "README.md"), True, f"{w}'s paths are read")
try: d.paths_of("on:\n  push:\n    branches: [trunk]\n  pull_request:\n    paths: [\"x\"]\n"); check("read", "refused", "paths of another event")
except ValueError: check(True, True, "paths of another event aren't taken for a push's")

with tempfile.TemporaryDirectory() as folder:
    git = lambda *a: subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", "-C", folder, *a], check=True, capture_output=True, text=True).stdout.strip()
    def commit(name, text): (Path(folder) / name).write_text(text); git("add", "-A"); git("commit", "-qm", name); return git("rev-parse", "HEAD")
    git("init", "-q"); first = commit("one", "1"); commit("two words", "2"); commit("ä", "3"); commit("one", "changed"); commit("one", "1")
    before = os.getcwd(); os.chdir(folder)
    check(sorted(d.changed_since(first)), ["two words", "ä"], "names as they are, and what was changed back isn't there")
    check(d.changed_since("0" * 40), None, "a commit that isn't there")
    os.chdir(before)

print(f"{checks} checks, {failed} failed"); sys.exit(1 if failed else 0)
