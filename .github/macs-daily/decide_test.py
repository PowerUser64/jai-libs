#!/usr/bin/env python3
"""Tests decide.py: python3 -I .github/macs-daily/decide_test.py. It needs git, and no network: a program of its own stands in for gh."""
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

# ---- The decision ----

PATHS = ["build.jai", "tests/demo/**", "tools/**", "*/*/jai-libs.toml", "!tools/notes/**", "!**.md", "tools/READ.md"]
GREEN, RED, NONE = ["green", "green"], ["green", "red"], [None, None]
def run(sha, macs, by_hand=False): return {"sha": sha * 8, "url": f"https://example.com/{sha}", "macs": macs, "by_hand": by_hand}

def case(what, runs, changed, start, red=False):
    """changed: {sha: files since then}"""
    asked = []
    def since(sha): asked.append(sha[0]); return changed.get(sha[0])
    s, r, why = d.decide(iter(runs), since, PATHS)
    check((s, r), (start, red), what)
    return why, asked

case("no run before", [], {}, True)
case("no push since", [run("a", GREEN)], {"a": []}, False)
case("a push outside the paths", [run("a", GREEN)], {"a": ["README.md", "other/fft.jai", "tools/notes/x.jai", "tools/OTHER.md"]}, False)
case("a push inside", [run("a", GREEN)], {"a": ["tools/x.jai"]}, True)
case("a push inside, by a Markdown file that counts", [run("a", GREEN)], {"a": ["tools/READ.md"]}, True)
case("several pushes, the first of them inside", [run("a", GREEN)], {"a": ["build.jai", "README.md", "docs/x.md"]}, True)
case("several pushes, the last of them inside", [run("a", GREEN)], {"a": ["README.md", "docs/x.md", "bindings/zstd/jai-libs.toml"]}, True)
case("several pushes, all outside", [run("a", GREEN)], {"a": ["README.md", "docs/x.md", "other/module.jai"]}, False)
_, asked = case("yesterday's was cancelled before it began, with a push before it", [run("b", NONE), run("a", GREEN)], {"a": ["build.jai"], "b": []}, True)
check(asked, ["a"], "it goes by the last one that was tested, not by the cancelled one")
case("one Mac was green, and the other never began", [run("b", ["green", None]), run("a", GREEN)], {"a": ["build.jai"], "b": []}, True)
case("cancelled before it began, but nothing had changed since the one before", [run("b", NONE), run("a", GREEN)], {"a": [], "b": []}, False)
case("only runs without Macs", [run("b", NONE), run("c", NONE)], {"b": [], "c": []}, True)
why, _ = case("red, and no push since", [run("a", RED)], {"a": []}, False, red=True)
check("still red" in why and "example.com/a" in why, True, "it says so, and where")
case("red, and only Markdown since", [run("a", RED)], {"a": ["README.md", "docs/x.md"]}, False, red=True)
case("red, and Markdown that counts since", [run("a", RED)], {"a": ["tools/READ.md"]}, True)
case("red, and a push outside the paths", [run("a", RED)], {"a": ["README.md", "other/module.jai"]}, True)
case("red, and days without a Mac since", [run("c", NONE), run("b", NONE), run("a", RED)], {"a": []}, False, red=True)
case("one Mac was red, and the other never began", [run("a", ["red", None])], {"a": []}, False, red=True)
case("red before, and green since", [run("b", GREEN), run("a", RED)], {"a": ["build.jai"], "b": []}, False)
case("red, and green by hand since", [run("b", GREEN, True), run("a", RED)], {"a": ["build.jai"], "b": []}, False)
case("red, and red by hand since, which doesn't count", [run("b", RED, True), run("a", RED)], {"a": ["other/module.jai"], "b": []}, True)
case("green, and red by hand since, which doesn't count", [run("b", RED, True), run("a", GREEN)], {"a": [], "b": []}, False)
case("by hand without Macs, which doesn't count", [run("b", NONE, True), run("a", GREEN)], {"a": ["build.jai"], "b": []}, True)
case("the tested commit isn't there any more", [run("a", GREEN)], {}, True)

# ---- A job, as GitHub describes it ----

def job(conclusion, *steps, name="x"): return {"name": name, "conclusion": conclusion, "steps": [{"name": "s", "conclusion": s} for s in steps]}
for j, want, what in ((job("success", "success"), "green", "success"), (job("failure", "success", "failure"), "red", "failure"), (job("timed_out", "success"), "red", "timed_out"),
                      (job("cancelled", "success", "cancelled", "skipped"), "red", "cancelled after it began, or out of time"), (job("cancelled"), None, "cancelled while it waited"),
                      (job("cancelled", "cancelled", "skipped"), None, "cancelled as it began"), (job("skipped"), None, "skipped"), (job(None, "success", None), None, "still going"), (None, None, "not there")):
    check(d.outcome(j), want, f"a job: {what}")

# ---- GitHub's patterns ----

for p, f, want in (("a/*", "a/b", True), ("a/*", "a/b/c", False), ("a/**", "a/b/c", True), ("**/x", "x", True), ("**/x", "a/b/x", True), ("**.md", "a/b.md", True), ("**.md", "a/b.mdx", False),
                   ("a.b", "axb", False), ("a/*/t*.jai", "a/b/tx.jai", True), ("a/**", "a/b\nc", True)):
    check(d.counts([p], f), want, f"{p} and {f!r}")
check(d.counts(["a/**", "!a/b", "a/b"], "a/b"), True, "the last pattern that matches decides")
check(d.counts(["!a/b", "a/**"], "a/b"), True, "so a ! before the others takes nothing away")

# ---- The real workflows ----

root = here.parent.parent
texts = {w: (root / ".github/workflows" / w).read_text(encoding="utf-8") for w in ("consumer.yml", "integration.yml", "_platforms.yml")}
own = {w: d.paths_of(texts[w]) for w in ("consumer.yml", "integration.yml")}
daily = {w: own[w] + d.COUNTS[w] for w in own}
for w in own:
    for f in ("build.jai", f".github/workflows/{w}", ".github/workflows/_platforms.yml"): check((d.counts(own[w], f), d.counts(daily[w], f)), (True, True), f"{w}: {f} counts, for a push and daily")
    check(d.counts(daily[w], "README.md"), False, f"{w}: README.md doesn't count")
    check(f"\n  {d.JOB[w]}:\n" in texts[w] and f"daily: {w}" in texts[w], True, f"{w} has the job {d.JOB[w]}, and names itself")
check(all(f'"plat":"{m}"' in texts["_platforms.yml"] for m in d.MACS), True, "_platforms.yml calls the Macs so")
for f in ("tests/submodule/check.jai", "tests/example_deps/check.jai"): check((d.counts(own["consumer.yml"], f), d.counts(daily["consumer.yml"], f)), (True, False), f"consumer.yml: {f} counts for a push only")
check(d.counts(daily["consumer.yml"], "bindings/zstd/module.jai"), False, "consumer.yml: a library's code doesn't count")
for f in ("bindings/zstd/module.jai", "libs/dsp/tests/fft.jai", "ports/x/module.jai", "bindings/zstd/tools/prebuilts.sha256"): check(d.counts(daily["integration.yml"], f), True, f"integration.yml: {f} counts")
for f, want in (("bindings/zstd/CHANGELOG.md", False), ("bindings/sqlite/README.md", True)): check(d.counts(daily["integration.yml"], f), want, f"integration.yml: {f}")
check([str(p) for p in root.glob("*/*/jai-libs.toml") if not d.counts(daily["integration.yml"], p.relative_to(root).parent.as_posix() + "/module.jai") and p.parts[-3] != "tests"], [], "integration.yml: so does every library's")
try: d.paths_of("on:\n  push:\n    branches: [trunk]\n  pull_request:\n    paths: [\"x\"]\n"); check("read", "refused", "paths of another event")
except ValueError: check(True, True, "paths of another event aren't taken for a push's")

# ---- As the workflow runs it, in a repository of its own, with a stand-in for gh ----

STAND_IN = """#!%s
import json, re, sys
runs = json.load(open(%r)); path = sys.argv[2]
if sys.argv[1] != "api": sys.exit("only api")
if m := re.fullmatch(r"repos/o/r/actions/runs/(\\d+)/jobs\\?filter=latest&per_page=100", path): print(json.dumps({"jobs": next(r["jobs"] for r in runs if r["id"] == int(m[1]))}))
elif m := re.fullmatch(r"repos/o/r/actions/workflows/consumer.yml/runs\\?branch=trunk&event=(\\w+)&per_page=100&page=(\\d+)", path):
    print(json.dumps({"workflow_runs": [r for r in runs if r["event"] == m[1]][(int(m[2]) - 1) * 100:int(m[2]) * 100]}))
else: sys.exit("not expected: " + path)
"""
with tempfile.TemporaryDirectory() as folder:
    top = Path(folder); repo = top / "repo"; (repo / ".github/workflows").mkdir(parents=True); (top / "bin").mkdir()
    def git(*a): return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", "-C", str(repo), *a], check=True, capture_output=True, text=True).stdout.strip()
    def commit(name, text): (repo / name).write_text(text); git("add", "-A"); git("commit", "-qm", "x"); return git("rev-parse", "HEAD")
    (repo / ".github/workflows/consumer.yml").write_text('on:\n  push:\n    paths: ["a*", "!**.md"]\n')
    git("init", "-q"); first = commit("one", "1"); commit("two words", "2"); commit("ä", "3"); commit("one", "changed"); commit("one", "1")
    before = os.getcwd(); os.chdir(repo)
    check(sorted(d.changed_since(first)), ["two words", "ä"], "names as they are, and what was changed back isn't there")
    check(d.changed_since("0" * 40), None, "a commit that isn't there")
    was = git("rev-parse", "HEAD"); git("mv", "two words", "moved"); git("commit", "-qm", "x")
    check(sorted(d.changed_since(was)), ["moved", "two words"], "a file that moved counts in both places")
    os.chdir(before)

    gh = top / "bin/gh"; gh.write_text(STAND_IN % (sys.executable, str(top / "runs.json"))); gh.chmod(0o755)
    def a_run(id, sha, macs, event="schedule", name="consumer"):
        """macs: the conclusions of both. The submodule jobs have Macs in their names too, and don't count."""
        jobs = [job("success", "success", name="plan / choose"), *(job("success", "success", name=f"submodule ({o}, {m}, bash)") for o, m in (("macos-15", d.MACS[0]), ("macos-15-intel", d.MACS[1])))]
        jobs += [job(c, *(["success"] if c else []), name=f"{name} ({o}, {m}, bash)") for c, o, m in zip(macs, ("macos-15", "macos-15-intel"), d.MACS)]
        return {"id": id, "head_sha": sha, "html_url": f"u{id}", "event": event, "jobs": jobs}
    def whole(what, runs, start, code=0, says=""):
        """999 is this run. It's green here, as when somebody runs it again, and must not count."""
        (top / "runs.json").write_text(json.dumps([a_run(999, "f" * 40, ["success", "success"])] + runs)); out, summary = top / "out", top / "summary"; out.write_text(""); summary.write_text("")
        env = dict(os.environ, PATH=f"{top / 'bin'}{os.pathsep}{os.environ['PATH']}", GITHUB_REPOSITORY="o/r", GITHUB_RUN_ID="999", GITHUB_OUTPUT=str(out), GITHUB_STEP_SUMMARY=str(summary))
        p = subprocess.run([sys.executable, "-I", "-B", str(here / "decide.py"), "consumer.yml"], cwd=repo, env=env, capture_output=True, text=True)
        said = summary.read_text()
        check((p.returncode, out.read_text(), says in said and bool(said), len(p.stdout.splitlines())), (code, f"macs={start}\n", True, 1), f"the whole: {what}" + (f" ({p.stderr[-200:]})" if p.stderr else ""))
    ok, bad = ["success", "success"], ["success", "failure"]
    old = git("rev-parse", "HEAD"); commit("a.md", "1")
    whole("no run before", [], "true")
    whole("green, and only Markdown since", [a_run(8, old, ok)], "false", says="u8")
    whole("red, and only Markdown since", [a_run(8, old, bad)], "false", 1, "u8")
    whole("one Mac isn't in the answer", [a_run(8, old, ["success"])], "true", says="No run")
    whole("only the submodule jobs ran on Macs", [a_run(8, old, [])], "true", says="No run")
    new = commit("a\nb", "1")
    whole("a change since, in a file with a line break", [a_run(8, old, ok)], "true", says="such as a b")
    whole("green by hand, newer than the daily one", [a_run(9, new, ok, "workflow_dispatch"), a_run(8, old, bad)], "false", says="u9")
    whole("green by hand, older than the daily one", [a_run(9, new, bad), a_run(8, old, ok, "workflow_dispatch")], "false", 1, "u9")
    whole("a push's run isn't asked for", [a_run(9, new, ok, "push"), a_run(8, old, ok)], "true", says="u8")
    whole("the tested one is on the second page", [a_run(i, new, []) for i in range(150, 10, -1)] + [a_run(8, new, ok)], "false", says="u8")
    (top / "runs.json").write_text("broken")
    p = subprocess.run([sys.executable, "-I", "-B", str(here / "decide.py"), "consumer.yml"], cwd=repo, env=dict(os.environ, PATH=f"{top / 'bin'}{os.pathsep}{os.environ['PATH']}", GITHUB_REPOSITORY="o/r", GITHUB_RUN_ID="999"), capture_output=True, text=True)
    check(p.returncode != 0 and not p.stdout, True, "the whole: gh fails, and so does this, without an answer")

print(f"{checks} checks, {failed} failed"); sys.exit(1 if failed else 0)
