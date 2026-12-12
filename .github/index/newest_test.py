# Tries newest.py in a small repository of its own: python3 -I .github/index/newest_test.py
import os, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ENV = dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_SYSTEM="/dev/null", **{f"GIT_{who}_{what}": "t@t" for who in ("AUTHOR", "COMMITTER") for what in ("NAME", "EMAIL")})
CASES = [  # a file that a later commit on trunk changes, and whether this one is too old then
    (None, False),
    ("README.md", False),
    ("bindings/zstd/module.jai", False),
    ("bindings/zstd/jai-libs.toml", True),
    ("libs/midi/tools/prebuilts.sha256", True),
    ("libs/audio-plugin/examples/synth/jai-libs.toml", False),  # an example's: the index doesn't have those
    (".github/index/excluded.txt", True),
    (".github/workflows/index.yml", True),
    (".github/workflows/other.yml", False),
    ("tests/packages/check.jai", True),
]
wrong = 0
with tempfile.TemporaryDirectory() as root:
    git = lambda *args: subprocess.run(["git", "-C", root, *args], check=True, capture_output=True, text=True, env=ENV).stdout.strip()
    run = lambda commit: subprocess.run([sys.executable, "-I", f"{HERE}/newest.py", commit], cwd=root, env=ENV, capture_output=True, text=True)

    def commit(path, text):
        os.makedirs(os.path.dirname(f"{root}/{path}"), exist_ok=True)
        with open(f"{root}/{path}", "a") as f:
            f.write(text)
        git("add", "-A")
        git("commit", "-q", "-m", path)
        return git("rev-parse", "HEAD")

    git("init", "-q")
    os.makedirs(f"{root}/.github/workflows")
    shutil.copy(f"{HERE}/../workflows/index.yml", f"{root}/.github/workflows/index.yml")
    for path, _ in CASES:
        if path and not path.endswith("index.yml"):
            first = commit(path, "before\n")
    for path, old in CASES:
        later = commit(path, "# after\n") if path else first
        git("checkout", "-q", "--detach", first)
        r = run(later)
        if r.returncode != (3 if old else 0) or (old and path not in r.stdout):
            wrong += 1
            print(f"WRONG {path}: {r.returncode}\n{r.stdout}{r.stderr}")
    # A file that's gone, as when a library is dropped. And what can't be read is no yes.
    git("rm", "-q", "bindings/zstd/jai-libs.toml")
    git("commit", "-q", "-m", "gone")
    gone = git("rev-parse", "HEAD")
    git("checkout", "-q", "--detach", first)
    for what, commit_id, want in (("a manifest is gone", gone, 3), ("a commit that isn't there", "0" * 40, 1)):
        code = run(commit_id).returncode
        if code != want:
            wrong += 1
            print(f"WRONG {what}: {code}")
    with open(f"{root}/.github/workflows/index.yml", "w") as f:
        f.write("on:\n  push:\n    branches: [trunk]\n")
    git("commit", "-q", "-a", "-m", "no paths")
    if run("HEAD").returncode != 1:
        wrong += 1
        print("WRONG it found no paths and said yes")
print(f"{len(CASES) + 3} cases, {wrong} wrong")
sys.exit(wrong > 0)
