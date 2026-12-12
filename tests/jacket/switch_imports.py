"""Changes the test files from `#import "Extensions/Testing"`, which only Jacket has, to `#import "jai_libs_testing"`, so that they compile with any compiler and
`jacket test` still runs them:

    python3 -I tests/jacket/switch_imports.py [<repository>]

1. In every file of a tests folder it changes that line, and in the tools that write such files. Nothing else changes, as both modules have the same procedures.
2. In every jacket.toml with tests it puts tests/jacket first on the import path. Under `jacket test` the name is then the module in this folder, which hands on
   Jacket's own, as `jacket test` needs tests that take its own `Test`. build_new.jai doesn't read jacket.toml, and finds build_new/testing/jai_libs_testing.

Until it's run, build_new/testing/Extensions/Testing hands on the same module under the old name, so both spellings work in one program.

libs/dsp/benches keeps it, as benchmarks are Jacket's alone. libs/testkit/*.jai, which is published, keeps the old name until `jacket test` goes: a program that uses the package has no tests/jacket. Then jai_libs_testing
moves to libs/ and testkit needs it, and this folder and the paths to it go.
"""
import os, re, subprocess, sys
from pathlib import Path

repo = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent.parent).resolve()
tracked = subprocess.run(["git", "-C", str(repo), "ls-files", "-z", "bindings", "libs", "ports"], stdout=subprocess.PIPE, check=True).stdout.decode().split("\0")
OLD, NEW = b'#import "Extensions/Testing"', b'#import "jai_libs_testing"'
files = manifests = 0
for name in tracked:
    path = repo / name
    if not name or name.startswith("libs/shell/") or not path.is_file(): continue   # shell is paused
    if name.endswith(".jai") and ("tests" in Path(name).parts or "tools" in Path(name).parts):
        text = path.read_bytes()
        if OLD in text: path.write_bytes(text.replace(OLD, NEW)); files += 1
    elif path.name == "jacket.toml":
        text = path.read_bytes().decode()
        shim = Path(os.path.relpath(repo / "tests" / "jacket", path.parent)).as_posix()
        if "[test]" not in text or shim in text: continue
        changed, count = re.subn(r"(?m)^import-path = \[", f'import-path = ["{shim}", ', text)
        if count != 1: sys.exit(f"{name} has no import-path line to change")
        path.write_bytes(changed.encode()); manifests += 1
print(f"changed {files} files and {manifests} jacket.toml files")
left = [n for n in tracked if n.endswith(".jai") and (repo / n).is_file() and OLD in (repo / n).read_bytes() and not n.startswith("libs/shell/")]
print("still with the old name:", left)
