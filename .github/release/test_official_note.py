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
    """Each row: the mark and the notes about the official compiler, with other words in the notes before them."""
    head = ["| Library | Status | Notes | Official | Notes | What it is |", "|---|:---:|---|:---:|---|---|"]
    return "\n".join(["| Library | License |", "|---|---|", "| [a](a/) | MIT |", "", *head, *(f"| [{name}](a/) | 🟢 | Other notes. | {mark} | {text} | A library |" for name, mark, text in rows), "", "| [a](a/) | x | x | ✅ | y | z |"])


with open(f"{ROOT}/README.md", encoding="utf-8") as f:
    readme = f.read()
libraries = sorted(os.path.basename(os.path.dirname(m)) for m in glob.glob(f"{ROOT}/*/*/jai-libs.toml"))
check(len(libraries) > 30, f"only {len(libraries)} libraries found")
for library in libraries:
    why = refused(readme, library)
    check(why == "" or any(words in why for words in STALE), f"{library}: {why}")   # one whose package isn't out yet is refused rightly

W, O = "With the official Jai compiler: ", " Other platforms are untested there."
check(note(page(("a", "✅", "Right. **Not** [this](b.md#c).")), "a") == W + "works on Linux x64, tested with this code or a little older. Right. Not this." + O, "a row that works")
check(note(page(("a", "⚠️", "-")), "a") == W + "works in part on Linux x64, tested with this code or a little older." + O, "one that works in part")
check(note(page(("a", "❔", "Untested.")), "a") == W + "untested.", "an untested one")
for words in STALE:
    check(words in refused(page(("a", "✅", f"Right. The {words}.")), "a"), f"it doesn't refuse \"{words}\"")
check(refused(page(), "a") != "", "a library without a row, but with one in another table")
check(refused(page(("a", "✅", "x"), ("a", "✅", "y")), "a") != "", "two rows")
check(refused(page(("a", "🟢", "x")), "a") != "", "a mark that isn't one")
check(refused(page(("a-b", "✅", "x")), "a") != "", "a library whose name is the beginning of another's")
check("no table" in refused("| Library | Status | Notes | What it is |\n|---|---|---|---|\n| [a](a/) | 🟢 | - | A library |", "a"), "a README with other columns")
print(f"{len(libraries)} libraries, {problems} problems")
sys.exit(1 if problems else 0)
