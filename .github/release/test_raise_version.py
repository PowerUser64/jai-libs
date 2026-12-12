# Raises every library's version in a copy of the files that raise_version.py reads, and looks at what came of it. Publishes, commits and pushes nothing.
#     python3 -I .github/release/test_raise_version.py [<new folder for a copy in which every library has been raised>]
# With a folder, other checks can look at that copy, such as tests/versions/check.jai.
import glob, os, re, shutil, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
import raise_version as R

problems, tried = [], 0


def check(ok, what):
    if not ok:
        problems.append(what)
        print("FAIL", what)


def read(root, path):
    with open(f"{root}/{path}", encoding="utf-8", newline="") as f:
        return f.read()


def copy_to(root):
    for pattern in ("*/*/jai-libs.toml", "*/*/module.jai", "*/*/README.md", "*/*/tools/fetch.jai", "tools/official_status/facts.txt"):
        for path in glob.glob(f"{ROOT}/{pattern}"):
            to = f"{root}/{os.path.relpath(path, ROOT)}"
            os.makedirs(os.path.dirname(to), exist_ok=True)
            shutil.copyfile(path, to)


def look_at(root, library, folder, old, new, how, changed, facts, before):
    """What has to hold after one library was raised."""
    name = f"{library} {old} -> {new} ({how})"
    manifest = read(root, f"{folder}/jai-libs.toml")
    check(R.version_in(manifest) == new, f"{name}: the manifest")
    check(manifest.replace(f'"{new}"', f'"{old}"', 1) == before[f"{folder}/jai-libs.toml"] or manifest.count(f'"{new}"') > 1, f"{name}: the manifest changed elsewhere")
    if os.path.isfile(f"{root}/{folder}/tools/fetch.jai"):
        check(re.findall(r'^VERSION :: "(.*?)"', read(root, f"{folder}/tools/fetch.jai"), re.M) == [new], f"{name}: fetch.jai")
    readme = read(root, f"{folder}/README.md")
    check(f"release `{library}-{old}`" not in readme, f"{name}: the README still names the old release")
    check(not re.search(rf"/releases/(download|tag)/{re.escape(library)}-{re.escape(old)}[/)\s>\"]", readme), f"{name}: the README still links to the old release")
    for constant, says in R.CONSTANT.findall(read(root, f"{folder}/module.jai")) if os.path.isfile(f"{root}/{folder}/module.jai") else []:
        check(new == says or re.fullmatch(re.escape(says) + "-[0-9]+", new), f"{name}: {constant} is {says}")
    allowed = {f"{folder}/{f}" for f in ("jai-libs.toml", "tools/fetch.jai", "README.md", "module.jai")} | {"tools/official_status/facts.txt"}
    check(set(changed) <= allowed, f"{name}: it changed {sorted(set(changed) - allowed)}")
    # tools/official_status/status.jai fails for a line whose text isn't in the file it names.
    had = [r for r in before["tools/official_status/facts.txt"].split("\n") if r.startswith(f"fact\t{library}\t") and "\tjai-libs.toml\t" in r]
    check(facts == bool(had), f"{name}: facts is {facts}")
    for row in read(root, "tools/official_status/facts.txt").split("\n"):
        fields = row.split("\t")
        if fields[0] == "fact" and fields[1] == library and fields[3] == "jai-libs.toml":
            check(len(fields) == 7 and all(fields), f"{name}: {row}")
            check(fields[4] in manifest, f"{name}: facts.txt looks for {fields[4]}")
            if how == "reuse":
                check(fields[5:] == had[0].split("\t")[5:], f"{name}: the words changed, and the archive didn't")
    others = lambda text: [r for r in text.split("\n") if not (r.startswith(f"fact\t{library}\t") and "\tjai-libs.toml\t" in r)]
    check(others(read(root, "tools/official_status/facts.txt")) == others(before["tools/official_status/facts.txt"]), f"{name}: another line of facts.txt changed")


def everything(root):
    return {os.path.relpath(p, root): read(root, os.path.relpath(p, root)) for p in glob.glob(f"{root}/**/*", recursive=True) if os.path.isfile(p)}


def raise_in(root, library, new, how, rows=R.ROWS):
    global tried
    tried += 1
    before = everything(root)
    try:
        folder, old, out, facts = R.changes(root, library, new, how, rows)
    except R.Refused as e:
        check(False, f"{library} can't be raised to {new} ({how}): {e}")
        return
    for path, text in out.items():
        with open(f"{root}/{path}", "w", encoding="utf-8", newline="") as f:
            f.write(text)
    look_at(root, library, folder, old, new, how, out, facts, before)


def refuses(root, why, *args):
    global tried
    tried += 1
    try:
        R.changes(root, *args)
    except R.Refused:
        return
    check(False, f"it doesn't refuse {why}: {args}")


def again(version):
    """1.2 -> 1.2-1, 1.2-1 -> 1.2-2"""
    m = re.fullmatch(r"(.*)-([0-9]+)", version)
    return f"{m[1]}-{int(m[2]) + 1}" if m else f"{version}-1"


def main():
    keep = sys.argv[1] if len(sys.argv) > 1 else None
    if keep and os.path.exists(keep):
        sys.exit(f"{keep} is there already")
    with tempfile.TemporaryDirectory() as root:
        copy_to(root)
        rows = {r.split("\t")[0] for r in read(HERE, "raised_facts.txt").split("\n") if r and not r.startswith("#")}
        libraries = sorted(glob.glob("*/*/jai-libs.toml", root_dir=root))
        if len(libraries) < 30:
            sys.exit(f"only {len(libraries)} libraries found")
        start = everything(root)

        def reset():
            for path, text in start.items():
                with open(f"{root}/{path}", "w", encoding="utf-8", newline="") as f:
                    f.write(text)

        none = f"{root}/no_rows.txt"
        with open(none, "w") as f:
            pass
        last = []
        for path in libraries:
            folder, manifest = os.path.dirname(path), start[path]
            library, old = os.path.basename(folder), R.version_in(manifest)
            has_archive = bool(re.search(r"^archive *=", manifest, re.M))
            on_version = any(r.startswith(f"fact\t{library}\t") and "\tjai-libs.toml\t" in r for r in start["tools/official_status/facts.txt"].split("\n"))
            for how in ("reuse", "build") if has_archive else ("none",):
                if how == "reuse" and library in rows:
                    refuses(root, "the old archive where a new one is needed", library, again(old), how)
                    raise_in(root, library, again(old), how, none)  # when its row is gone: the line stays as it is, for the new version
                    reset()
                    continue
                if how == "build" and on_version and library not in rows:
                    refuses(root, "a fact without words for a new archive", library, again(old), how)
                    continue
                raise_in(root, library, again(old), how)
                reset()
            last.append((library, again(old), "build" if has_archive and (not on_version or library in rows) else "reuse" if has_archive else "none"))
            if not folder.startswith("bindings/"):
                raise_in(root, library, "9.9.9", "none" if not has_archive else "reuse")
                reset()
            refuses(root, "the version it has", library, old, "reuse" if has_archive else "none")
            refuses(root, "the wrong way", library, again(old), "none" if has_archive else "build")
        refuses(root, "a library that isn't there", "nothing", "1.0", "none")
        for bad in ("1.0\n", "1.0 x", "", "-1", "1.0;x", "../x"):
            refuses(root, "a version that isn't one", "midi", bad, "none")
        refuses(root, "a library's name with a path in it", "../libs/midi", "1.0", "none")
        refuses(root, "a binding to another version than its constant's", "clap", "1.3.0", "none")

        for library, new, how in last:  # one after another, in the same copy
            raise_in(root, library, new, how)
        if keep:
            shutil.copytree(root, keep)
    print(f"{len(libraries)} libraries, {tried} cases, {len(problems)} problems")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
