# Raises one library's version in the files that say it. raise_version.sh runs this, and commits and pushes; this only writes files.
#     raise_version.py <repository> <library> <new version> <reuse|build|none>
# reuse: the package takes the archives of the version before. build: they're built anew. none: the library has no archive.
# What it changes:
#   - version in jai-libs.toml, and VERSION in tools/fetch.jai if there is one;
#   - a constant such as MIDI_VERSION in a library of our own, if the version itself changes and not only the number after the hyphen. A binding's says upstream's version, which
#     is in more places, so it's refused if it doesn't fit;
#   - where the README names the release (release `zstd-1.6.0-1`) and links to it (/download/sherpa-onnx-2.0.3-6/);
#   - the lines of tools/official_status/facts.txt that hang on the version. With `reuse` the archive is the old one, so they stay true for the new version. With `build` they say
#     what raised_facts.txt has for the library.
# Prints "facts" if those lines changed, as docs/OFFICIAL_STATUS.md has to be written again then.
import os, re, sys

PLAIN = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*\Z")
CONSTANT = re.compile(r'^([A-Z][A-Z0-9_]*_VERSION(?:_TEXT)?) :: "([^"]*)";', re.M)


ROWS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "raised_facts.txt")


class Refused(Exception):
    pass


def folder_of(root, library):
    found = [f"{kind}/{library}" for kind in ("bindings", "libs", "ports") if os.path.isfile(f"{root}/{kind}/{library}/jai-libs.toml")]
    if len(found) != 1:
        raise Refused(f"no library named {library}")
    return found[0]


def version_in(manifest):
    found = re.findall(r'^version *= *"([^"]*)"$', manifest, re.M)
    if len(found) != 1:
        raise Refused(f"its jai-libs.toml has {len(found)} versions")
    return found[0]


def changes(root, library, new, how, rows=ROWS):
    """{path: new text} for everything that has to change, and whether the facts did. Writes nothing."""
    if not PLAIN.match(library) or not PLAIN.match(new):
        raise Refused(f"not a library and a version: {library} {new}")
    folder = folder_of(root, library)
    out = {}

    def read(path):
        with open(f"{root}/{path}", encoding="utf-8", newline="") as f:
            return f.read()

    def once(path, old_text, new_text):
        text = read(path)
        if text.count(old_text) != 1:
            raise Refused(f"{path} has {old_text} {text.count(old_text)} times")
        out[path] = text.replace(old_text, new_text)

    manifest = read(f"{folder}/jai-libs.toml")
    old = version_in(manifest)
    if old == new:
        raise Refused(f"{library} is at {new} already")
    has_archive = re.search(r"^archive *=", manifest, re.M) is not None
    if has_archive != (how in ("reuse", "build")) or how not in ("reuse", "build", "none"):
        raise Refused(f"{library} has {'an archive: reuse or build' if has_archive else 'no archive: none'}, not {how}")
    if how == "reuse" and rows_about(library, rows):
        raise Refused(f"{library}'s next package needs a new archive, as raised_facts.txt has a row for it and its README promises what the old one hasn't: use build")
    line = re.search(r'^version *= *"[^"]*"$', manifest, re.M)
    out[f"{folder}/jai-libs.toml"] = manifest[: line.start()] + f'version = "{new}"' + manifest[line.end() :]
    if os.path.isfile(f"{root}/{folder}/tools/fetch.jai"):
        once(f"{folder}/tools/fetch.jai", f'VERSION :: "{old}"', f'VERSION :: "{new}"')

    # 0.2-1 is 0.2 made again.
    itself = re.sub(r"-[0-9]+\Z", "", new)
    path = f"{folder}/module.jai"
    if os.path.isfile(f"{root}/{path}"):
        text = read(path)
        for name, says in CONSTANT.findall(text):
            if says in (new, itself):
                continue
            if folder.startswith("bindings/"):
                raise Refused(f"{path} has {name} {says}, which isn't {itself}: bring the binding to that version first")
            text = text.replace(f'{name} :: "{says}";', f'{name} :: "{itself}";')
            out[path] = text

    path = f"{folder}/README.md"
    if os.path.isfile(f"{root}/{path}"):
        text = read(path)
        changed = text.replace(f"release `{library}-{old}`", f"release `{library}-{new}`")
        for link in ("/releases/download/", "/releases/tag/"):
            changed = re.sub(re.escape(f"{link}{library}-{old}") + r"(?![A-Za-z0-9._-]*[A-Za-z0-9])", f"{link}{library}-{new}", changed)
        if changed != text:
            out[path] = changed

    path, facts = "tools/official_status/facts.txt", False
    if os.path.isfile(f"{root}/{path}"):
        kept = []
        for row in read(path).split("\n"):
            fields = row.split("\t")
            if len(fields) == 7 and fields[:2] == ["fact", library] and fields[3] == "jai-libs.toml" and f'version = "{old}"' in fields[4]:
                facts = True
                fields[4] = fields[4].replace(f'version = "{old}"', f'version = "{new}"')
                if how == "build":
                    kind, words, who = after_building(library, rows)
                    if kind == "gone":
                        print(f"{library}: the status page's line about the archive goes, as long as {words}")
                        continue
                    fields[2], fields[5], fields[6] = kind, words, who
                row = "\t".join(fields)
            kept.append(row)
        if facts:
            out[path] = "\n".join(kept)
    return folder, old, out, facts


def rows_about(library, path):
    with open(path, encoding="utf-8") as f:
        return [r for r in (x.split("\t") for x in f.read().split("\n") if x and not x.startswith("#")) if r[0] == library]


def after_building(library, path):
    found = rows_about(library, path)
    if len(found) != 1 or len(found[0]) != 4 or found[0][1] not in ("known", "unknown", "gone"):
        raise Refused(f"facts.txt has a line about {library}'s archive, and raised_facts.txt doesn't say what it becomes with a new one")
    return found[0][1:]


def main():
    if len(sys.argv) != 5:
        sys.exit("usage: raise_version.py <repository> <library> <new version> <reuse|build|none>")
    root, library, new, how = sys.argv[1:]
    try:
        folder, old, out, facts = changes(root, library, new, how)
    except Refused as e:
        sys.exit(f"raise_version: {e}")
    for path, text in out.items():
        with open(f"{root}/{path}", "w", encoding="utf-8", newline="") as f:
            f.write(text)
        print(f"changed {path}")
    print(f"old {old}")
    if facts:
        print("facts")


if __name__ == "__main__":
    main()
