"""Checks that the two files of helpers for bindings/*/tools/build_libs.jai and make_shared.jai offer those scripts the same, while there are two:

    python3 -I tests/source/helpers.py

tools/build_common.jai is the old build's, and tools/build_common_new.jai is build_new.jai's. It only reads. It fails if
  - a name is in one and not in the other, or has other parameters or results there, but for those below, which no such script may use;
  - the text that they share isn't the same;
  - such a script names a Jai compiler, or a module that only Jacket has.
First it tries itself on files that are wrong. It goes when the old build does.
"""
import re, sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent.parent
OLD, NEW = "tools/build_common.jai", "tools/build_common_new.jai"
# For the old build's tools/fetch.jai and its own downloads.
ONLY_OLD = {"PREBUILT_BASE", "fetch_prebuilt", "replace_file", "DOWNLOAD_RETRY_WAITS_S", "is_passing_status", "download_silence_ms", "Io", "Download_Try", "try_download"}
# environment_variable comes from a module in the old one.
ONLY_NEW = {"Fetching", "environment_variable", "DOWNLOADED", "ORIGINAL", "check_path_in_archive"}
SHARED_FROM = "// ---- Shared with tools/build_common.jai"

def without_comments(text): return re.sub(r'"(?:\\.|[^"\\\n])*"|//[^\n]*', lambda m: "" if m[0].startswith("//") else m[0], text)

def declared(text):
    """{name: what's between it and its body}, for what's declared at the left edge."""
    return {m[1]: re.sub(r"\s+", " ", m[2]).strip() for m in re.finditer(r"(?m)^(\w+)\s*::\s*(\([^{]*|[^\n]*)", without_comments(text))}

def problems(old_text, new_text, scripts):
    found = []
    old, new = declared(old_text), declared(new_text)
    if len(old) < 15: return [f"{OLD}: only {len(old)} declarations found"]
    for n in sorted(old.keys() - new.keys() - ONLY_OLD): found.append(f"{n} is in {OLD} and not in {NEW}")
    for n in sorted(new.keys() - old.keys() - ONLY_NEW): found.append(f"{n} is in {NEW} and not in {OLD}")
    for n in sorted(old.keys() & new.keys()):
        a, b = old[n], new[n]
        # The old one's last parameters are for fetch_prebuilt. A script that gave them wouldn't compile in the new build.
        if n == "fetch_and_unpack": a = re.sub(r', member := "".*', ")", a); b = b.strip()
        if a != b: found.append(f"{n} is {a} in {OLD}, and {b} in {NEW}")
    start = new_text.find(SHARED_FROM)
    shared = new_text[new_text.find("\n", start) + 1:].strip() if start >= 0 else ""
    parts = shared.split("// ---- Compiling", 1)
    if len(parts) != 2: found.append(f"{NEW}: no shared part")
    else:
        for part in (parts[0].strip(), ("// ---- Compiling" + parts[1]).split("// ---- Paths in what's compiled")[0].strip()):
            if part not in old_text: found.append(f"the shared part of {NEW} that starts with {part.splitlines()[0]!r} isn't in {OLD}")
    for name, text in scripts.items():
        code = without_comments(text)
        for n in ONLY_OLD | (ONLY_NEW - {"environment_variable"}):
            if re.search(rf"\b{n}\b", code): found.append(f"{name} uses {n}, which only one of the two has")
        for m in re.finditer(r'"(?:jaic|jacket|jai)"|#import "Extensions/[^"]*"', code): found.append(f"{name} has {m[0]}")
    return found

def try_itself(old, new, scripts):
    missed = []
    some = next(iter(scripts))
    for what, a, b, c in (
        ("a name that only one has", old + "\nadded :: () {}\n", new, scripts), ("a name that only the new one has", old, new.replace(SHARED_FROM, "added :: 1;\n" + SHARED_FROM), scripts),
        ("another parameter", old, new.replace("download :: (url: string, dest", "download :: (url: string, to"), scripts),
        ("another default", old.replace("may_fail := false", "may_fail := true"), new, scripts), ("another -O", old, new.replace('"-O3"', '"-O2"'), scripts),
        ("a compiler", old, new, {**scripts, some: scripts[some] + '\nx :: () { run("jaic", "y"); }'}), ("a Jacket module", old, new, {**scripts, some: scripts[some] + '\n#import "Extensions/Environment";'}),
        ("a name for fetching", old, new, {**scripts, some: scripts[some] + '\nx :: () { replace_file("a", "b"); }'})):
        if (a, b, c) == (old, new, scripts) or not problems(a, b, c): missed.append(what)
    return missed

old, new = ((REPO / f).read_text(encoding="utf-8") for f in (OLD, NEW))
paths = [p for g in ("*/tools/build_libs.jai", "*/tools/make_shared.jai") for p in (REPO / "bindings").glob(g)] + [REPO / "bindings/ggml/tools/native.jai", REPO / "bindings/sherpa-onnx/tools/coff_archive.jai"]
scripts = {p.relative_to(REPO).as_posix(): p.read_text(encoding="utf-8") for p in sorted(paths)}
found = problems(old, new, scripts)
missed = [] if found else try_itself(old, new, scripts)
for p in found: print("FAIL", p)
for m in missed: print("FAIL it doesn't find:", m)
print(f"DONE helpers: {len(scripts)} scripts, {len(found)} found, {len(missed)} missed")
sys.exit(1 if found or missed or len(scripts) < 30 else 0)
