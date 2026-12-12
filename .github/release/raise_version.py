# Raises one library's version in the files that say it. raise_version.sh runs this, and commits and pushes; this only writes files.
#     raise_version.py <repository> <library> <new version> <reuse|build|none>
# reuse: the package takes the archives of the version before. build: they're built anew. none: the library has no archive.
# What it changes:
#   - version in jai-libs.toml, and VERSION in tools/fetch.jai if there is one;
#   - a constant such as MIDI_VERSION in a library of our own, if the version itself changes and not only the number after the hyphen;
#   - where the README names the release (release `zstd-1.6.0-1`) and links to it (/download/sherpa-onnx-2.0.3-6/), also if it names an older one;
#   - the lines of tools/official_status/facts.txt that hang on the version. With `reuse` the archive is the old one, so they stay true for the new version. With `build` they say
#     what raised_facts.txt has for the library.
# What it refuses, as a published version can't be corrected:
#   - a version that isn't higher than the one before;
#   - another version of a binding than its build script builds, and any new one with an old archive. A binding's version is upstream's, with a number after it;
#   - a library whose packages aren't made by the workflow.
# Prints "facts" if those lines changed, as docs/OFFICIAL_STATUS.md has to be written again then.
import os, re, sys

NAME = re.compile(r"[a-z0-9]+(-[a-z0-9]+)*\Z")
VERSION = re.compile(r"[a-z0-9]+(\.[a-z0-9]+)*(-[0-9]+)?\Z")
# Bindings whose version is their own, and not upstream's.
OWN_VERSION = ["audio-unit"]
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
    if not NAME.match(library) or not VERSION.match(new):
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
    check_higher(library, old, new)
    has_archive = re.search(r"^archive *=", manifest, re.M) is not None
    if not has_archive and os.path.isfile(f"{root}/{folder}/tools/fetch.jai"):
        raise Refused(f"{library}'s packages have compiled files that publish-prebuilts doesn't make: section 8 of docs/MAKING_BINDINGS.md says how to publish it by hand")
    if has_archive != (how in ("reuse", "build")) or how not in ("reuse", "build", "none"):
        raise Refused(f"{library} has {'an archive: reuse or build' if has_archive else 'no archive: none'}, not {how}")
    if how == "reuse" and rows_about(library, rows):
        raise Refused(f"{library}'s next package needs a new archive, as raised_facts.txt has a row for it and its README promises what the old one hasn't: use build")
    line = re.search(r'^version *= *"[^"]*"$', manifest, re.M)
    out[f"{folder}/jai-libs.toml"] = manifest[: line.start()] + f'version = "{new}"' + manifest[line.end() :]
    if os.path.isfile(f"{root}/{folder}/tools/fetch.jai"):
        once(f"{folder}/tools/fetch.jai", f'VERSION :: "{old}"', f'VERSION :: "{new}"')

    itself, before = made_of(new), made_of(old)
    if itself != before and folder.startswith("bindings/") and library not in OWN_VERSION:
        if how == "reuse":
            raise Refused(f"{new} is another version of what's bound than {old}, so it can't have the old archive")
        path = f"{folder}/tools/build_libs.jai"
        if not os.path.isfile(f"{root}/{path}"):
            path = f"{folder}/README.md"
        if not says_version(read(path), itself) or says_version(read(path), before):
            raise Refused(f"{path} doesn't say {itself}, or still says {before}: bring the binding to that version first")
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
        changed = RELEASE(library).sub(lambda m: f"{m[1]}{library}-{new}", text)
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
                    fields[2], fields[5], fields[6] = after_building(library, rows)
                row = "\t".join(fields)
            kept.append(row)
        if facts:
            out[path] = "\n".join(kept)
    return folder, old, out, facts


def RELEASE(library):
    """Where a README names a release of the library, whichever it is: the group is what's before the name."""
    return re.compile(r"(release `|/releases/(?:download|tag)/)" + re.escape(library) + r"-[a-z0-9]+(?:\.[a-z0-9]+)*(?:-[0-9]+)?(?=[`/)\s\"])")


def made_of(version):
    """0.2-1 is 0.2, made again."""
    return re.sub(r"-[0-9]+\Z", "", version)


def says_version(text, version):
    return re.search(r"(?<![0-9A-Za-z.])" + re.escape(version) + ("" if re.fullmatch(r"[0-9a-f]{7,40}", version) else r"(?![0-9A-Za-z])(?!\.[0-9])"), text) is not None


def check_higher(library, old, new):
    def number(version):
        m = re.search(r"-([0-9]+)\Z", version)
        return int(m[1]) if m else 0

    a, b = made_of(old), made_of(new)
    if a == b:
        if number(new) != number(old) + 1:
            raise Refused(f"after {library} {old} comes {a}-{number(old) + 1}, or another version, and not {new}")
        return
    if number(new) != 0:
        raise Refused(f"{new} would be {b} made again, and {b} isn't out")
    split = lambda v: re.fullmatch(r"([a-z]*)([0-9]+(?:\.[0-9]+)*)", v)
    x, y = split(a), split(b)
    if re.fullmatch(r"[0-9a-f]{7,40}", a) and not x or re.fullmatch(r"(?=.*[a-f])[0-9a-f]{7,40}", a):   # a commit, which has no order
        if not re.fullmatch(r"[0-9a-f]{7,40}", b):
            raise Refused(f"{library}'s version is a commit, and {new} isn't one")
        return
    if not x or not y or x[1] != y[1]:
        raise Refused(f"{new} isn't a version like {old}")
    if [int(n) for n in y[2].split(".")] <= [int(n) for n in x[2].split(".")]:
        raise Refused(f"{new} isn't higher than {old}")


def rows_about(library, path):
    with open(path, encoding="utf-8") as f:
        return [r for r in (x.split("\t") for x in f.read().split("\n") if x and not x.startswith("#")) if r[0] == library]


def after_building(library, path):
    found = rows_about(library, path)
    if len(found) != 1 or len(found[0]) != 4 or found[0][1] not in ("known", "unknown"):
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
