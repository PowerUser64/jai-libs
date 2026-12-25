"""Checks that no code in bindings/, libs/ or ports/ starts a Jai compiler, so that a library's tests, examples and tools need none but the one that's running the build:

    python3 -I tests/build/no_compiler.py

It reads every .jai file there without its comments, and finds a compiler's name as a program's: "jaic" or "jacket" as a string anywhere (also with .exe), "jai" (or jai.exe, jai-linux,
jai-macos) as the first argument of a call or the first element of an array, and get_path_of_running_executable() as the program of run_command, create_process or run, which at compile
time is the compiler. The build makes what tests need first (`tests_need` in jai-libs.toml: build_new/built_first.jai). First it tries itself on bad code.

It's against slips, not against someone who wants to get past it. It doesn't see a name that's put together, read from a file or the environment, or in a script that a program writes and
starts. What may still start one is in ALLOWED, each with how many times, so that another start in the same file is found too.
"""
import re, sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent.parent
FOLDERS = ("bindings", "libs", "ports")

# Each goes with the old build or is being replaced: see .scratch/build-integrate/INVENTORY.md of 2026-12-24, classes A2 and C.
ALLOWED = {
    "bindings/sherpa-onnx/tools/fetch.jai": 1,                # the old build's fetch script, run by build.jai: goes with it
    "libs/audio-plugin/tests/lv2_c_host/run.jai": 4,          # a driver that a workflow step starts with -interp: A2
    "libs/audio-plugin/tests/faust_aot_check/run.jai": 1,     # the same: A2
    "libs/audio-plugin/tools/faust_aot.jai": 2,               # a maintainer's tool: A2
}

NAMED = re.compile(r'"(?:jaic|jacket)(?:\.exe)?"')
FIRST = re.compile(r'[(\[]\s*"jai(?:\.exe|-linux|-macos)?"\s*[,)\]]')
ITSELF = re.compile(r'\b(?:run_command|create_process|run)\s*\(\s*(?:\.\.\s*)?get_path_of_running_executable\s*\(')

def without_comments(text):
    """The code and its strings, with // and nested /* */ comments made blanks. A line's number stays. Here-strings (#string END ... END) are kept as they are."""
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            i = j
        elif text.startswith("/*", i):
            depth, j = 1, i + 2
            while j < n and depth:
                if text.startswith("/*", j): depth, j = depth + 1, j + 2
                elif text.startswith("*/", j): depth, j = depth - 1, j + 2
                else: j += 1
            out.append("".join(ch if ch == "\n" else " " for ch in text[i:j]))
            i = j
        elif c == '"':
            j = i + 1
            while j < n and text[j] != '"' and text[j] != "\n":
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        elif text.startswith("#string", i):
            m = re.match(r"#string(?:,\w+)*\s+(\w+)[^\n]*\n", text[i:])
            if not m: out.append(c); i += 1; continue
            end = re.compile(r"(?m)^\s*" + re.escape(m[1]) + r"\b")
            e = end.search(text, i + m.end())
            j = n if not e else e.end()
            out.append(text[i:j])
            i = j
        else:
            out.append(c)
            i += 1
    return "".join(out)

def starts(text):
    """(line, what) for each place that starts a compiler."""
    code = without_comments(text)
    found = []
    for pattern in (NAMED, FIRST, ITSELF):
        for m in pattern.finditer(code): found.append((code.count("\n", 0, m.start()) + 1, m[0].strip("(,)[] ")))
    return sorted(found)

def self_test():
    bad = {
        'run_command("jaic", "x.jai");': 1,
        'r := run_command("jacket.exe", "test");': 1,
        'run("jai", "build.jai");': 1,
        'args := string.["jai-linux", "x.jai"];': 1,
        'run_command(get_path_of_running_executable(), "x.jai");': 1,
        'run_command(..get_path_of_running_executable());': 1,
        'create_process( "jaic" , "-version");': 1,
        'x := "a // b"; run_command("jaic");': 1,
        'T :: #string END\nrun_command("jaic");\nEND': 1,
        # What isn't a start
        '// run_command("jaic", "x.jai");': 0,
        '/* run_command("jaic") /* nested */ still a comment */': 0,
        'exec(insert, "jai", "a programming language");': 0,
        'message := "run it with jaic build_new.jai - test audio-plugin";': 0,
        'path := get_path_of_running_executable();': 0,
        '.{"a string changes", "tree-sitter", "jai"}': 0,
    }
    wrong = [f"{len(starts(code))} instead of {count}: {code}" for code, count in bad.items() if len(starts(code)) != count]
    for w in wrong: print(f"FAIL  self-test: {w}")
    return not wrong

def main():
    if not self_test(): sys.exit(1)
    failed, files = 0, 0
    counted = {}
    for folder in FOLDERS:
        for path in sorted((REPO / folder).rglob("*.jai")):
            relative = path.relative_to(REPO).as_posix()
            if ".build" in path.parts or "target" in path.parts: continue
            files += 1
            found = starts(path.read_text(errors="replace"))
            if not found: continue
            if relative in ALLOWED: counted[relative] = len(found); continue
            for line, what in found:
                print(f"FAIL  {relative}:{line}: starts a compiler ({what}). A test takes what it needs from the build instead: `tests_need` in jai-libs.toml")
                failed += 1
    for relative, count in ALLOWED.items():
        if counted.get(relative, 0) != count:
            print(f"FAIL  {relative}: ALLOWED says {count} starts, and there are {counted.get(relative, 0)}: change ALLOWED in tests/build/no_compiler.py, or better, take one out")
            failed += 1
    print(f"DONE no_compiler: {files} files, {failed} wrong")
    sys.exit(1 if failed or not files else 0)

main()
