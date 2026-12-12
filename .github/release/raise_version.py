# Raises one library's version in the files that say it. raise_version.sh runs this, and commits and pushes; this only writes files.
#     raise_version.py <repository> <library> <new version> <reuse|build|none> [<file with the names of the tags on GitHub, one to a line>]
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
#   - a library whose packages aren't made by the workflow;
#   - with the tags: a version that's out, a library whose present version isn't, and any while another library's isn't. A release <library>-<version> has a tag of that name.
# Prints "facts" if those lines changed, as docs/OFFICIAL_STATUS.md has to be written again then.
import glob, os, re, sys

NAME = re.compile(r"[a-z0-9]+(-[a-z0-9]+)*\Z")
VERSION = re.compile(r"[a-z0-9]+(\.[a-z0-9]+)*(-[1-9][0-9]*)?\Z")
COMMIT = re.compile(r"[0-9a-f]{7,40}\Z")
PLATFORMS = ("linux-x64.tar.gz", "linux-arm64.tar.gz", "macos-arm64.tar.gz", "macos-x64.tar.gz", "windows-x64.zip")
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
    script = f"{folder}/tools/build_libs.jai"
    builds, is_commit = None, False
    if folder.startswith("bindings/") and os.path.isfile(f"{root}/{script}"):
        builds, is_commit = upstream_version(library, read(script))
        if builds is None:
            raise Refused(f"{script} has no version that can be compared: TAG, {own_name(library)}, VERSION or COMMIT")
    check_higher(library, old, new, is_commit)
    if (not folder.startswith("bindings/") or library in OWN_VERSION) and not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", made_of(new)):
        raise Refused(f"our own versions have three numbers, and {new} hasn't")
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
    if builds is not None:
        check_builds(script, builds, is_commit, old, new)
    if itself != before and folder.startswith("bindings/") and library not in OWN_VERSION:
        if how == "reuse":
            raise Refused(f"{new} is another version of what's bound than {old}, so it can't have the old archive")
        path = f"{folder}/README.md"
        if builds is None and (not says_version(read(path), itself) or says_version(read(path), before)):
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
    return re.search(r"(?<![0-9A-Za-z.])" + re.escape(version) + r"(?![0-9A-Za-z])(?!\.[0-9])", text) is not None


def own_name(library):
    return library.upper().replace("-", "_") + "_VERSION"


def upstream_version(library, script):
    """What a build script builds, and whether that's a commit. Some have other projects' versions too, and llama's VERSION isn't the one it's released under, but its TAG is."""
    constants = dict(re.findall(r'^([A-Z][A-Z0-9_]*) *:: *"([^"]*)";', script, re.M))
    for name in ("TAG", own_name(library), "VERSION"):
        if name in constants:
            return made_of(constants[name]), False
    return constants.get("COMMIT"), "COMMIT" in constants


def check_higher(library, old, new, is_commit=False):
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
    if is_commit:   # which has no order
        if not COMMIT.match(b):
            raise Refused(f"{library}'s version is a commit, and {new} isn't one")
        return
    x, y = (re.fullmatch(r"([a-z]?)((?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*))*)", v) for v in (a, b))
    if not x or not y or x[1] != y[1]:
        raise Refused(f"{new} isn't a version like {old}")
    x, y = ([int(n) for n in m[2].split(".")] for m in (x, y))
    longest = max(len(x), len(y))
    if [*y, *[0] * (longest - len(y))] <= [*x, *[0] * (longest - len(x))]:
        raise Refused(f"{new} isn't higher than {old}")


def check_raised(root, library, old, new, how, tags):
    """That what's to be published is still right, when the version was raised before: later commits may have changed what the version rests on. Writes nothing."""
    folder = folder_of(root, library)

    def read(path):
        with open(f"{root}/{path}", encoding="utf-8") as f:
            return f.read()

    if version_in(read(f"{folder}/jai-libs.toml")) != new:
        raise Refused(f"{folder}/jai-libs.toml doesn't say {new} any more")
    path = f"{folder}/tools/fetch.jai"
    if os.path.isfile(f"{root}/{path}") and re.findall(r'^VERSION :: "(.*?)"', read(path), re.M) != [new]:
        raise Refused(f"{path} doesn't say {new}")
    path = f"{folder}/tools/build_libs.jai"
    if folder.startswith("bindings/") and os.path.isfile(f"{root}/{path}"):
        check_builds(path, *upstream_version(library, read(path)), old, new)
    path = f"{folder}/module.jai"
    for name, says in CONSTANT.findall(read(path)) if os.path.isfile(f"{root}/{path}") else []:
        if says not in (new, made_of(new)):
            raise Refused(f"{path} has {name} {says}, which isn't {made_of(new)}")
    check_released(root, library, new, how, tags, old)


def check_builds(script, builds, is_commit, old, new):
    itself = made_of(new)
    if builds is None or not (COMMIT.match(itself) and builds.startswith(itself) if is_commit else builds == itself):
        raise Refused(f"{script} builds {builds}, and {new} is {itself}: " + ("that's another version" if itself == made_of(old) else "bring the binding to that version first"))


def check_released(root, library, new, how, tags, old=None):
    """That every library's version is out, with its checksums committed, and the new one isn't. Only the one to raise may have its checksums taken out, with a new archive: a
    branch that changes what's compiled does that, so that CI builds it. `old` is the library's published version if its manifest has the new one already."""
    if f"{library}-{new}" in tags:
        raise Refused(f"{library} {new} is out already")
    for path in sorted(glob.glob("*/*/jai-libs.toml", root_dir=root)):
        folder = os.path.dirname(path)
        name = os.path.basename(folder)
        with open(f"{root}/{path}", encoding="utf-8") as f:
            manifest = f.read()
        version = old if old and name == library else version_in(manifest)
        if f"{name}-{version}" not in tags:
            if name != library and not any(t.startswith(f"{name}-") and VERSION.match(t[len(name) + 1 :]) for t in tags) and not os.path.isfile(f"{root}/{folder}/tools/prebuilts.sha256"):
                continue   # a new library, which nobody has published
            raise Refused(f"{name} {version} isn't published. Finish or undo that one first")
        sums = f"{root}/{folder}/tools/prebuilts.sha256"
        files = []
        if os.path.isfile(sums):
            with open(sums, encoding="utf-8") as f:
                files = [line.split("  ", 1)[1] for line in f.read().splitlines() if re.match(r"[0-9a-f]{64}  ", line)]
        compiled = re.search(r"^archive *=", manifest, re.M) or os.path.isfile(f"{root}/{folder}/tools/fetch.jai")
        wanted = PLATFORMS if compiled else ("any.tar.gz", "any.zip")
        missing = [w for w in wanted if f"{name}-{w}" not in files and f"{name}-GPL-{w}" not in files]
        if not missing and f"{name}-{version}.json" in files:
            continue
        what = f"{folder}/tools/prebuilts.sha256 lacks " + ", ".join(missing or [f"{name}-{version}.json"])
        if name != library:
            raise Refused(f"{what}. Either {name}'s checksums aren't committed yet, or this branch changes its archive: then raise {name} and no other one")
        if not compiled:
            raise Refused(f"{what}, and {name} {version} is out: put them back")
        if how != "build":
            raise Refused(f"{what}: {name}'s checksums were taken out, so its archive has to be new: use build")


def rows_about(library, path):
    with open(path, encoding="utf-8") as f:
        return [r for r in (x.split("\t") for x in f.read().split("\n") if x and not x.startswith("#")) if r[0] == library]


def after_building(library, path):
    found = rows_about(library, path)
    if len(found) != 1 or len(found[0]) != 4 or found[0][1] not in ("known", "unknown"):
        raise Refused(f"facts.txt has a line about {library}'s archive, and raised_facts.txt doesn't say what it becomes with a new one")
    return found[0][1:]


def main():
    if sys.argv[1:2] == ["raised"] and len(sys.argv) == 8:   # raised <repository> <library> <old version> <new version> <how> <file of tags>
        try:
            with open(sys.argv[7], encoding="utf-8") as f:
                check_raised(*sys.argv[2:7], set(f.read().split()))
        except Refused as e:
            sys.exit(f"raise_version: {e}")
        return
    if len(sys.argv) not in (5, 6):
        sys.exit("usage: raise_version.py <repository> <library> <new version> <reuse|build|none> [<file of tags>]")
    root, library, new, how = sys.argv[1:5]
    try:
        folder, old, out, facts = changes(root, library, new, how)
        if len(sys.argv) == 6:
            with open(sys.argv[5], encoding="utf-8") as f:
                check_released(root, library, new, how, set(f.read().split()))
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
