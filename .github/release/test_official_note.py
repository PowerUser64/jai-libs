# Tries official_note.py on every library's row in the root README, and on rows made for it: python3 -I .github/release/test_official_note.py
import glob, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
sys.dont_write_bytecode = True
from official_note import STALE, note

problems = 0


def check(ok, what):
    global problems
    if not ok:
        problems += 1
        print("FAIL", what)


def refused(readme, library):
    try:
        return str(note(readme, library)) and ""
    except ValueError as e:
        return str(e)


def page(*rows):
    return "\n".join(["# x", "| [a](a/) | 🟢 | ✅ | - | A library |", "## Official compiler", "| Library | Result | Notes |", "|---|:---:|---|", *rows, "## Licenses", "| a | MIT | no |"])


with open(f"{ROOT}/README.md", encoding="utf-8") as f:
    readme = f.read()
libraries = sorted(os.path.basename(os.path.dirname(m)) for m in glob.glob(f"{ROOT}/*/*/jai-libs.toml"))
check(len(libraries) > 30, f"only {len(libraries)} libraries found")
for library in libraries:
    why = refused(readme, library)
    check(why == "" or any(words in why for words in STALE), f"{library}: {why}")   # one whose package isn't out yet is refused rightly

check(note(page("| [a](a/) | ✅ | Right. **Not** [this](b.md#c). |"), "a") == "With the official Jai compiler: works on Linux x64. Right. Not this. Other platforms are untested there.", "a row that works")
check(note(page("| [a](a/) | ⚠️ | - |"), "a") == "With the official Jai compiler: works in part on Linux x64. Other platforms are untested there.", "one that works in part")
check(note(page("| [a](a/) | ❔ | Untested. |"), "a") == "With the official Jai compiler: untested.", "an untested one")
for words in STALE:
    check(words in refused(page(f"| [a](a/) | ✅ | Right. The {words}. |"), "a"), f"it doesn't refuse \"{words}\"")
check(refused(page(), "a") != "", "a library without a row, but with one in another table")
check(refused(page("| [a](a/) | ✅ | x |", "| [a](a/) | ✅ | y |"), "a") != "", "two rows")
check(refused(page("| [a](a/) | 🟢 | x |"), "a") != "", "a mark that isn't one")
check(refused(page("| [a-b](a/) | ✅ | x |"), "a") != "", "a library whose name is the beginning of another's")
print(f"{len(libraries)} libraries, {problems} problems")
sys.exit(1 if problems else 0)
