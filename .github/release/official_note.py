# Prints what a release's notes say about the official Jai compiler, from the library's row in the root README's table about it: official_note.py <README.md> <library>
# Refuses if the row is missing, or says that the package is too old or isn't out: what's being published would make that untrue, so the row has to change first.
import re, sys

MARKS = {"✅": "works on Linux x64", "⚠️": "works in part on Linux x64", "❌": "doesn't work yet", "❔": "untested"}
STALE = ("package is too old", "unpublished package", "published one")


def note(readme, library):
    lines = readme.split("\n")
    if lines.count("## Official compiler") != 1:
        raise ValueError("there's no one heading \"Official compiler\" in the README")
    rows = []
    for line in lines[lines.index("## Official compiler") + 1 :]:
        if line.startswith("## "):
            break
        if line.startswith(f"| [{library}]("):
            rows.append([c.strip() for c in re.split(r"(?<!\\)\|", line.strip())[1:-1]])
    if len(rows) != 1 or len(rows[0]) != 3 or rows[0][1] not in MARKS:
        raise ValueError(f"the README's table about the official compiler has no one row for {library} with a mark")
    mark, text = rows[0][1:]
    for words in STALE:
        if words in text:
            raise ValueError(f"the README's table about the official compiler says of {library}: \"{text}\" Say what's true of the new package first")
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text).replace("**", "")
    text = "" if text in ("-", "Untested.") else " " + text
    return f"With the official Jai compiler: {MARKS[mark]}.{text}" + ("" if mark in "❌❔" else " Other platforms are untested there.")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: official_note.py <README.md> <library>")
    try:
        with open(sys.argv[1], encoding="utf-8") as f:
            print(note(f.read(), sys.argv[2]))
    except ValueError as e:
        sys.exit(f"official_note: {e}")
