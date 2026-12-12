# Runs raise_version.sh, the whole script, on a copy of the files it reads, with a bare repository on this machine in GitHub's place. Git may use no other protocol than files here, so
# nothing can get to GitHub. Publishes nothing.
#     python3 -I .github/release/test_raise_version_sh.py
import glob, os, re, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
sys.dont_write_bytecode = True
import raise_version as R

WORKFLOW = ".github/workflows/publish-prebuilts.yml"
problems, tried, branches = [], 0, 0


def put(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text)


def get(path):
    with open(path, encoding="utf-8", newline="") as f:
        return f.read()


def git(folder, *args):
    return subprocess.run(["git", *args], cwd=folder, env=ENV, check=True, capture_output=True, text=True).stdout.strip()


class Clone:
    """A new branch at the first commit, in the hub and in a clone of it."""

    def __init__(self, branch=None):
        global branches
        branches += 1
        self.branch = branch or f"ci/t{branches}"
        if self.branch != "trunk":
            git(HUB, "branch", self.branch, "trunk")
        self.path = f"{WORK}/c{branches}"
        git(WORK, "clone", "-q", "-b", self.branch, HUB, self.path)

    def hub(self):
        return git(HUB, "rev-parse", f"refs/heads/{self.branch}")

    def head(self):
        return git(self.path, "rev-parse", "HEAD")

    def commit(self, changes, push=True):
        for path, text in changes.items():
            if text is None:
                os.remove(f"{self.path}/{path}")
            else:
                put(f"{self.path}/{path}", text)
        git(self.path, "add", "-A")
        git(self.path, "commit", "-q", "-m", "a change")
        if push:
            git(self.path, "push", "-q", HUB, f"HEAD:refs/heads/{self.branch}")

    def run(self, what, command, want, *says, path=None, lacks=(), commits=None):
        """want: True if it has to raise the version. A refusal has to leave everything as it was."""
        global tried
        tried += 1
        hub, head = self.hub(), self.head()
        env = dict(ENV, PATH=f"{path}:{ENV['PATH']}") if path else ENV
        r = subprocess.run(["bash", ".github/release/raise_version.sh", *command.split()], cwd=self.path, env=env, capture_output=True, text=True, timeout=120)
        text = r.stdout + r.stderr
        bad = []
        if (r.returncode == 0) != want:
            bad.append(f"exit {r.returncode}")
        bad += [f"it doesn't say {s!r}" for s in says if s not in text] + [f"it says {s!r}" for s in lacks if s in text]
        added = (1 if want else 0) if commits is None else commits
        if int(git(HUB, "rev-list", "--count", f"{hub}..{self.hub()}")) != added:
            bad.append("commits on the hub")
        if want and self.head() != self.hub() or not want and self.head() != head:
            bad.append("the clone's commit")
        if len(git(self.path, "worktree", "list").splitlines()) != 1 or os.listdir(ENV["TMPDIR"]):
            bad.append("it left its temporary worktree")
        if not want and "mode=release" in text:
            bad.append("it prints how to publish, and refuses")
        if bad:
            problems.append(what)
            print(f"FAIL {what}: {command}: {'; '.join(bad)}\n  " + "\n  ".join(text.splitlines()[-8:]))


def make_hub():
    """The files of this checkout, with every library published, and the workflow with the inputs that a release needs."""
    files = f"{WORK}/files"
    for pattern in ("*/*/jai-libs.toml", "*/*/module.jai", "*/*/README.md", "*/*/tools/fetch.jai", "*/*/tools/build_libs.jai", "tools/official_status/facts.txt", ".github/release/*", WORKFLOW):
        for path in glob.glob(pattern, root_dir=ROOT):
            if os.path.isfile(f"{ROOT}/{path}"):
                os.makedirs(os.path.dirname(f"{files}/{path}"), exist_ok=True)
                shutil.copyfile(f"{ROOT}/{path}", f"{files}/{path}")
    git(WORK, "init", "-q", "-b", "trunk", files)
    workflow = get(f"{files}/{WORKFLOW}")
    for name in ("mode", "platforms", "reuse"):
        if not re.search(rf"^ {{6}}{name}:", workflow, re.M):
            workflow = workflow.replace("    inputs:\n", f"    inputs:\n      {name}: {{type: string}}\n", 1)
    put(f"{files}/{WORKFLOW}", workflow)
    tags = []
    for path in glob.glob("*/*/jai-libs.toml", root_dir=files):
        folder, manifest = os.path.dirname(path), get(f"{files}/{path}")
        name, version = os.path.basename(folder), R.version_in(manifest)
        tags.append(f"{name}-{version}")
        compiled = re.search(r"^archive *=", manifest, re.M) or os.path.isfile(f"{files}/{folder}/tools/fetch.jai")
        own = "GPL-" if name == "staffpad-timestretch" else ""
        names = [f"{name}-{version}.json"] + [f"{name}-{own}{p}" for p in (R.PLATFORMS if compiled else ("any.tar.gz", "any.zip"))]
        put(f"{files}/{folder}/tools/prebuilts.sha256", "".join(f"{'0' * 64}  {n}\n" for n in names))
    git(files, "add", "-A")
    git(files, "commit", "-q", "-m", "every library is published")
    for tag in tags:
        git(files, "tag", tag)
    git(WORK, "clone", "-q", "--bare", files, HUB)


def next_of(library):
    folder = R.folder_of(ROOT, library)
    old = R.version_in(get(f"{ROOT}/{folder}/jai-libs.toml"))
    base = R.made_of(old)
    return old, f"{base}-{int(old[len(base) + 1:] or 0) + 1}", f"{folder}/tools/prebuilts.sha256"


def cases():
    zstd_old, zstd, zstd_sums = next_of("zstd")
    midi_old, midi, midi_sums = next_of("midi")
    tag_old, taglib, tag_sums = next_of("taglib")
    _, soloud, soloud_sums = next_of("soloud")
    _, box2d, _ = next_of("box2d")
    _, plugin, _ = next_of("audio-plugin")
    _, clap, _ = next_of("clap")

    c = Clone()
    c.run("a reuse", f"zstd {zstd} reuse", True, f"--ref {c.branch} -f lib=zstd -f version={zstd} -f reuse={zstd_old} -f mode=build -f platforms=no-macos", f"-f reuse={zstd_old} -f mode=release")
    c.run("the same again prints the commands again", f"zstd {zstd} reuse", True, f"-f reuse={zstd_old} -f mode=release", "isn't published yet", commits=0)
    c.run("the same with another way", f"zstd {zstd} build", False, 'with "reuse"')
    c.run("another library while that isn't out", f"midi {midi} none", False, "isn't published")
    c.run("the next version while that isn't out", f"zstd {zstd.rsplit('-', 1)[0]}-{int(zstd.rsplit('-', 1)[1]) + 1} reuse", False, "isn't published")
    git(HUB, "tag", f"zstd-{zstd}", c.branch)
    c.run("the same once it's out", f"zstd {zstd} reuse", False, "is out already")
    c.run("another library before its checksums are committed", f"midi {midi} none", False, "aren't committed yet")
    c.commit({zstd_sums: get(f"{c.path}/{zstd_sums}").replace(f"zstd-{zstd_old}.json", f"zstd-{zstd}.json")})
    c.run("another library once it's out and done", f"midi {midi} none", True, "This PUBLISHES it", f"-f version={midi} -f mode=release", lacks=("reuse=",))
    git(HUB, "tag", "-d", f"zstd-{zstd}")

    Clone().run("a new archive", f"box2d {box2d} build", True, "mode=build", "mode=release", *["Once it's out"] * (len(R.rows_about("box2d", R.ROWS)) > 0), lacks=("reuse=",))
    Clone().run("a binding without an archive", f"clap {clap} none", True, "mode=release")
    Clone().run("a GPL library", f"staffpad-timestretch {next_of('staffpad-timestretch')[1]} none", True, "mode=release")
    Clone().run("a commit as the version", f"soloud {soloud} build", True, "mode=release")

    git(HUB, "tag", f"clap-{clap}", "trunk")
    Clone().run("a version that was released from another branch", f"clap {clap} none", False, "is out already")
    git(HUB, "tag", "-d", f"clap-{clap}")

    c = Clone()
    for how in ("none", "build", "reuse"):
        c.run("a library that the workflow doesn't build", f"audio-plugin {plugin} {how}", False, "by hand")
    c.run("a new upstream version with the old archive", "zstd 1.99.0 reuse", False, "bring the binding to that version first")
    c.run("a new upstream version, not bound yet", "zstd 1.99.0 build", False, "bring the binding to that version first")
    c.run("a lower version", "sodium 1.0.21 reuse", False, "isn't higher")
    c.run("a lower version of ours", "midi 0.0.9 none", False, "isn't higher")
    c.run("a version that git has no tag for", "sodium 1.0.22..2 reuse", False, "not a library and a version")
    c.run("no library", "nothing 1.0 none", False, "no library named")
    c.run("a path", f"../libs/midi {midi} none", False, "not a library and a version")
    c.run("too few words", "midi", False, "usage")

    # Checksums taken out, for a branch that changes the archive.
    sums = lambda path, *out: "".join(x for x in get(f"{c.path}/{path}").splitlines(True) if not any(o in x for o in out))
    for what, text in (("all", lambda: ""), ("the archives'", lambda: sums(tag_sums, "linux", "macos", "windows")), ("linux-x64's", lambda: sums(tag_sums, "linux-x64")), ("macOS's", lambda: sums(tag_sums, "macos")), ("the file", lambda: None)):
        c = Clone()
        c.commit({tag_sums: text()})
        c.run(f"taken out: {what}, reuse", f"taglib {taglib} reuse", False, "use build")
        c.run(f"taken out: {what}, another library", f"zstd {zstd} reuse", False, "taglib's checksums")
        c.run(f"taken out: {what}, build", f"taglib {taglib} build", True, "mode=release")
        c.run(f"taken out: {what}, the next one before that's out", f"taglib {taglib.rsplit('-', 1)[0]}-{int(taglib.rsplit('-', 1)[1]) + 1} build", False, "isn't published")
    c = Clone()
    c.commit({tag_sums: "", soloud_sums: ""})
    c.run("two libraries' checksums taken out", f"taglib {taglib} build", False, "soloud's checksums")
    c = Clone()
    c.commit({midi_sums: ""})
    c.run("a library without an archive and its checksums", f"midi {midi} none", False, "put them back")

    # What the clone and the branch are like.
    c = Clone("trunk")
    c.run("on trunk", f"midi {midi} none", False, "this is trunk")
    git(c.path, "switch", "-q", "-c", "mine")
    c.run("a branch that GitHub doesn't have", f"midi {midi} none", False, "can't pull")
    c = Clone()
    put(f"{c.path}/{midi_sums}", "x")
    c.run("changes that aren't committed", f"midi {midi} none", False, "aren't committed")
    c = Clone()
    c.commit({"mine.txt": "x"}, push=False)
    c.run("a commit that isn't on GitHub", f"midi {midi} none", False, "aren't on GitHub")
    c = Clone("ci/x;id")
    c.run("a branch's name that would be a command", f"midi {midi} none", False, "characters")
    for name in ("reuse", "mode", "platforms"):
        c = Clone()
        c.commit({WORKFLOW: re.sub(rf"^ {{6}}{name}:", f"      other_{name}:", get(f"{c.path}/{WORKFLOW}"), flags=re.M)})
        c.run(f"a workflow without {name}", f"zstd {zstd} reuse", False, f'no input "{name}"')

    # Stopped halfway.
    c = Clone()
    hook = f"{HUB}/hooks/pre-receive"
    put(hook, "#!/bin/sh\nexit 1\n")
    os.chmod(hook, 0o755)
    c.run("GitHub refuses the push", f"zstd {zstd} reuse", False, "Run the same command again")
    os.remove(hook)
    c.run("and then takes it", f"zstd {zstd} reuse", True, f"-f reuse={zstd_old} -f mode=release")
    c = Clone()
    c.run("raised, but this clone doesn't have it", f"zstd {zstd} reuse", True)
    git(c.path, "reset", "-q", "--hard", "HEAD^")
    c.run("so it's pulled, and the commands come again", f"zstd {zstd} reuse", True, f"-f reuse={zstd_old} -f mode=release", commits=0)
    c = Clone()
    c.commit({"libs/midi/jai-libs.toml": get(f"{c.path}/libs/midi/jai-libs.toml").replace(f'"{midi_old}"', '"9.0.0"')})
    c.run("raised by hand, and only in part", "midi 9.0.0 none", False, "Look at that commit")

    # Raised, and then the branch changes what that rests on.
    script, fetch = "bindings/zstd/tools/build_libs.jai", "bindings/zstd/tools/fetch.jai"
    base = R.made_of(zstd)
    other_midi = get(f"{ROOT}/libs/midi/jai-libs.toml").replace(f'version = "{midi_old}"', f'version = "{midi}"')
    for what, how, path, change, says in (
        ("the build script builds another version", "build", script, lambda t: t.replace(f'VERSION :: "{base}"', 'VERSION :: "1.99.0"'), "builds 1.99.0"),
        ("the same, with the old archive", "reuse", script, lambda t: t.replace(f'VERSION :: "{base}"', 'VERSION :: "1.99.0"'), "builds 1.99.0"),
        ("fetch.jai has the old version again", "reuse", fetch, lambda t: t.replace(f'"{zstd}"', f'"{zstd_old}"'), "fetch.jai doesn't say"),
        ("the checksums are taken out", "reuse", zstd_sums, lambda t: "", "use build"),
        ("one platform's are", "reuse", zstd_sums, lambda t: "".join(x for x in t.splitlines(True) if "macos-x64" not in x), "use build"),
        ("another library is raised by hand", "reuse", "libs/midi/jai-libs.toml", lambda t: other_midi, f"midi {midi} isn't published"),
    ):
        c = Clone()
        c.run(f"before {what}", f"zstd {zstd} {how}", True, "mode=release")
        before = get(f"{c.path}/{path}")
        if change(before) == before:
            problems.append(what)
            print(f"FAIL {what}: the test changes nothing in {path}")
            continue
        c.commit({path: change(before)})
        c.run(f"raised, and then {what}", f"zstd {zstd} {how}", False, says, "Don't publish it")
    c = Clone()
    c.run("before the checksums are taken out, with build", f"zstd {zstd} build", True)
    c.commit({zstd_sums: "", "bindings/zstd/README.md": get(f"{c.path}/bindings/zstd/README.md") + "more\n"})
    c.run("raised with build, and then the checksums are taken out", f"zstd {zstd} build", True, "mode=release", commits=0)
    c = Clone()
    c.commit({"libs/midi/jai-libs.toml": other_midi})
    c.run("raised by hand, as the script would have", f"midi {midi} none", True, "mode=release", commits=0)
    c = Clone()
    c.commit({path: get(f"{c.path}/{path}").replace(f'"{zstd_old}"', f'"{zstd}"') for path in ("bindings/zstd/jai-libs.toml", fetch)} | {zstd_sums: ""})
    c.run("raised by hand in the commit that takes the checksums out", f"zstd {zstd} reuse", False, "use build")

    # Somebody pushes after the script has looked.
    c = Clone()
    other = f"{WORK}/other"
    git(WORK, "clone", "-q", "-b", c.branch, HUB, other)
    git(other, "commit", "-q", "--allow-empty", "-m", "somebody else's")
    put(f"{WORK}/bin/python3", f'#!/bin/sh\ngit -C "{other}" push -q "{HUB}" HEAD:refs/heads/{c.branch} || exit 1\nexec "{sys.executable}" "$@"\n')
    os.chmod(f"{WORK}/bin/python3", 0o755)
    c.run("somebody pushes in between", f"zstd {zstd} reuse", False, "Run the same command again", path=f"{WORK}/bin", commits=1)
    if git(HUB, "log", "-1", "--format=%s", c.branch) != "somebody else's":
        problems.append("their commit is gone")
        print("FAIL somebody else's commit isn't the branch's last")
    c.run("and the same command again", f"zstd {zstd} reuse", True, "mode=release")


with tempfile.TemporaryDirectory() as WORK:
    HUB = f"{WORK}/hub.git"
    os.mkdir(f"{WORK}/tmp")
    os.mkdir(f"{WORK}/home")
    ENV = {k: v for k, v in os.environ.items() if not k.startswith("GIT_") and k not in ("GH_TOKEN", "GITHUB_TOKEN")}
    ENV.update(HOME=f"{WORK}/home", XDG_CONFIG_HOME=f"{WORK}/home", TMPDIR=f"{WORK}/tmp", GIT_CONFIG_NOSYSTEM="1", GIT_TERMINAL_PROMPT="0", GIT_ALLOW_PROTOCOL="file", LC_ALL="C",
        GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.invalid", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.invalid",
        GIT_CONFIG_COUNT="1", GIT_CONFIG_KEY_0=f"url.{HUB}.insteadOf", GIT_CONFIG_VALUE_0="https://github.com/PowerUser64/jai-libs.git")
    make_hub()
    cases()
print(f"{tried} runs, {len(problems)} problems")
sys.exit(1 if problems or tried < 50 else 0)
