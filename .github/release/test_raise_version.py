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
    for pattern in ("*/*/jai-libs.toml", "*/*/module.jai", "*/*/README.md", "*/*/tools/fetch.jai", "*/*/tools/build_libs.jai", "*/*/tools/prebuilts.sha256", "tools/official_status/facts.txt"):
        for path in glob.glob(f"{ROOT}/{pattern}"):
            to = f"{root}/{os.path.relpath(path, ROOT)}"
            os.makedirs(os.path.dirname(to), exist_ok=True)
            shutil.copyfile(path, to)


def look_at(root, library, folder, old, new, how, changed, facts, before, rows):
    """What has to hold after one library was raised."""
    name = f"{library} {old} -> {new} ({how})"
    manifest = read(root, f"{folder}/jai-libs.toml")
    check(R.version_in(manifest) == new, f"{name}: the manifest")
    check(manifest.replace(f'"{new}"', f'"{old}"', 1) == before[f"{folder}/jai-libs.toml"] or manifest.count(f'"{new}"') > 1, f"{name}: the manifest changed elsewhere")
    if os.path.isfile(f"{root}/{folder}/tools/fetch.jai"):
        check(re.findall(r'^VERSION :: "(.*?)"', read(root, f"{folder}/tools/fetch.jai"), re.M) == [new], f"{name}: fetch.jai")
    readme = read(root, f"{folder}/README.md")
    named = re.findall(rf"(?:release `|/releases/(?:download|tag)/){re.escape(library)}-([0-9b][^`/)\s\"]*|[0-9a-f]{{7}}[^`/)\s\"]*)", readme)
    check(all(v == new for v in named), f"{name}: the README names the releases {sorted(set(named))}")
    check(len(named) == len(re.findall(rf"(?:release `|/releases/(?:download|tag)/){re.escape(library)}-", before[f"{folder}/README.md"])), f"{name}: the README names fewer releases than before")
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
            if how == "build":
                check([fields[2], *fields[5:]] == R.rows_about(library, rows)[0][1:], f"{name}: the status line doesn't have raised_facts.txt's words")
            if how == "reuse":
                check([fields[2], *fields[5:]] == [had[0].split("\t")[2], *had[0].split("\t")[5:]] and fields[5:] == had[0].split("\t")[5:], f"{name}: the words changed, and the archive didn't")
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
    look_at(root, library, folder, old, new, how, out, facts, before, rows)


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


def lower(version):
    """Versions that can't come next: one after a gap, the one before, and impossible ones."""
    base = R.made_of(version)
    number = int(version[len(base) + 1 :] or 0)
    yield f"{base}-{number + 2}"
    yield f"{base}-0{number + 1}"
    yield f"{base}-{number + 1}-test"
    yield f"{base}..{number + 1}"
    yield "x"
    if number:
        yield base
    parts = base.split(".")
    if len(parts) > 1 and base[0].isdigit():
        yield ".".join(["0"] * len(parts))
        yield f"{base}.0"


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
            if library == "audio-plugin":
                for how in ("none", "reuse", "build"):
                    refuses(root, "a library that the workflow doesn't build", library, again(old), how)
                continue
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
            # A higher version first, so that it isn't the order that refuses it.
            if folder.startswith("bindings/") and library not in R.OWN_VERSION:
                far = "b999999" if library == "llama" else "abcdef1" if library == "soloud" else "999.9.9"
                for how in ("reuse", "build") if has_archive else ("none",):
                    refuses(root, "an old library under a new upstream version", library, far, how)
            for bad in lower(old):
                refuses(root, "a version that isn't the next one", library, bad, "build" if has_archive else "none")
        refuses(root, "a library that isn't there", "nothing", "1.0", "none")
        for bad in ("1.0\n", "1.0 x", "", "-1", "1.0;x", "../x", "x", "0.1.0..2", "0.1.0-1.", "0.1.0-1.lock", "0.1.0-1-test", "0.1.0-01", "0.01.0", "0.2", "0.0.9", "0.2.0-1", "1.0.0.0", "v1.0.0"):
            refuses(root, "a version that isn't one", "midi", bad, "none")
        refuses(root, "a library's name with a path in it", "../libs/midi", "1.0", "none")
        refuses(root, "a binding to another version than its constant's", "clap", "1.3.0", "none")
        # A binding that was brought to a new version, and only then.
        for library, old, new, constant in (("zstd", "1.6.0", "1.7.0", "VERSION"), ("opus", "1.6.1", "1.7", "OPUS_VERSION"), ("llama", "b12359", "b12400", "TAG"), ("soloud", "e82fd32", "abcdef1", "COMMIT")):
            path = f"bindings/{library}/tools/build_libs.jai"
            text, count = re.subn(rf'^({constant} *:: *"){old}', rf"\g<1>{new}", start[path], flags=re.M)
            check(count == 1, f"{library}'s {constant} isn't {old} any more: change this test")
            with open(f"{root}/{path}", "w", encoding="utf-8", newline="") as f:
                f.write(text)
            for module in (f"bindings/{library}/module.jai",):
                with open(f"{root}/{module}", "w", encoding="utf-8", newline="") as f:
                    f.write(start[module].replace(f'_VERSION :: "{old}"', f'_VERSION :: "{new}"'))
            refuses(root, "a new upstream version with the old archive", library, new, "reuse")
            refuses(root, "the old version made again by a script that builds a new one", library, again(R.version_in(start[f"bindings/{library}/jai-libs.toml"])), "build")
            raise_in(root, library, new, "build")
            reset()

        for library, new, how in last:  # one after another, in the same copy
            raise_in(root, library, new, how)
        if keep:
            shutil.copytree(root, keep)
    print(f"{len(libraries)} libraries, {tried} cases, {len(problems)} problems")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
