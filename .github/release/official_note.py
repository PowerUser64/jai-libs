# Prints what a release's notes say about the official Jai compiler, from the library's row in the root README's tables of libraries: official_note.py <README.md> <library>
# Refuses if the row is missing, or says that the package is too old or isn't out: what's being published would make that untrue, so the row has to change first.
import re, sys

HEADER = ["Library", "Status", "Notes", "Official", "Notes", "What it is"]   # the second Notes are about the official compiler
MARKS = {"✅": "works on Linux x64", "⚠️": "works in part on Linux x64", "❌": "doesn't work yet", "❔": "untested"}
STALE = ("package is too old", "unpublished", "unmerged", "published one")


def cells(line):
    return [c.strip() for c in re.split(r"(?<!\\)\|", line.strip())[1:-1]]


def note(readme, library):
    rows, tables, inside = [], 0, False
    for line in readme.split("\n"):
        if not line.startswith("|"):
            inside = False
        elif cells(line) == HEADER:
            inside, tables = True, tables + 1
        elif inside and line.startswith(f"| [{library}]("):
            rows.append(cells(line))
    if not tables:
        raise ValueError("the README has no table with the columns " + ", ".join(HEADER))
    if len(rows) != 1 or len(rows[0]) != len(HEADER) or rows[0][3] not in MARKS:
        raise ValueError(f"the README's tables have no one row for {library} with a mark for the official compiler")
    mark, text = rows[0][3:5]
    for words in STALE:
        if words in text:
            raise ValueError(f"the README says of {library} on the official compiler: \"{text}\" Say what's true of the new package first")
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text).replace("**", "")
    text = "" if text in ("-", "Untested.") else " " + text
    if mark in "❌❔":
        return f"With the official Jai compiler: {MARKS[mark]}.{text}"
    return f"With the official Jai compiler: {MARKS[mark]}, tested with this code or a little older.{text} Other platforms are untested there."


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: official_note.py <README.md> <library>")
    try:
        with open(sys.argv[1], encoding="utf-8") as f:
            print(note(f.read(), sys.argv[2]))
    except ValueError as e:
        sys.exit(f"official_note: {e}")
