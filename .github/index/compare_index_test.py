# Tries compare_index.py on small indexes: python3 -I .github/index/compare_index_test.py
import copy, json, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))


def library(*versions, sha="1"):
    files = lambda v: {p: {"file": f"{p}.tar.gz", "url": f"https://here/{v}/{p}", "sha256": v + sha + p, "size": 1} for p in ("linux-x64", "windows-x64")}
    return {"latest": versions[-1], "versions": {v: {"platforms": files(v), "needs": [], "windows_needs": [], "license": "MIT", "kept_apart": False} for v in versions}}


OLD = {"midi": library("0.1.0"), "llama": library("b100", "b99"), "dsp": library("0.1.0", "0.2.0"), "soxr": library("1", "2"), "gpl": library("1")}
OLD["soxr"]["versions"]["1"]["source"] = {"file": "soxr-1-source.tar.gz", "url": "https://here/1/source", "sha256": "s", "size": 1}
OLD["gpl"]["versions"]["1"]["kept_apart"] = True


def changed(change):
    new = copy.deepcopy(OLD)
    change(new)
    return new


def drop(name, version, latest):
    def change(new):
        del new[name]["versions"][version]
        new[name]["latest"] = latest
    return change


def other_file(new):
    new["dsp"]["versions"]["0.1.0"]["platforms"]["windows-x64"]["sha256"] = "other"


def no_file(new):
    del new["dsp"]["versions"]["0.1.0"]["platforms"]["windows-x64"]


SAME = "The same"
CASES = [  # what, the new index, what's meant to be gone, and what it must say, or None if it must pass
    ("the same again", OLD, "", SAME),
    ("another license for a version", changed(lambda n: n["midi"]["versions"]["0.1.0"].update(license="MIT; BSD")), "", None),
    ("other needs for a version", changed(lambda n: n["midi"]["versions"]["0.1.0"].update(needs=["dsp"])), "", None),
    ("a source archive that wasn't there", changed(lambda n: n["dsp"]["versions"]["0.2.0"].update(source={"sha256": "t"})), "", None),
    ("a source archive is gone", changed(lambda n: n["soxr"]["versions"]["1"].pop("source")), "", "soxr 1 has another source archive, or none"),
    ("another source archive", changed(lambda n: n["soxr"]["versions"]["1"]["source"].update(sha256="t")), "", "soxr 1 has another source archive, or none"),
    ("a library that was kept apart no longer is", changed(lambda n: n["gpl"]["versions"]["1"].update(kept_apart=False)), "", "gpl 1 was kept apart"),
    ("one that wasn't is", changed(lambda n: n["dsp"]["versions"]["0.1.0"].update(kept_apart=True)), "", "dsp 0.1.0 was not kept apart"),
    ("the same file from elsewhere", changed(lambda n: n["dsp"]["versions"]["0.1.0"]["platforms"]["linux-x64"].update(url="https://elsewhere")), "", "dsp 0.1.0 has another file for linux-x64"),
    ("a new library", changed(lambda n: n.update(uniform=library("0.1.0"))), "", None),
    ("a new version", changed(lambda n: n.update(midi=library("0.1.0", "0.1.0-1"))), "", None),
    ("a new version that looks lower", changed(lambda n: n.update(llama=library("b100", "b99", "a1"))), "", None),
    ("a library is gone", changed(lambda n: n.pop("midi")), "", "midi is gone"),
    ("on purpose", changed(lambda n: n.pop("midi")), "midi", None),
    ("another one is meant", changed(lambda n: n.pop("midi")), "dsp", "midi is gone"),
    ("two, and one is meant", changed(lambda n: (n.pop("midi"), n.pop("dsp"))), "midi", "dsp is gone"),
    ("two on purpose", changed(lambda n: (n.pop("midi"), n.pop("dsp"))), "dsp,midi", None),
    ("the latest version is gone", changed(drop("dsp", "0.2.0", "0.1.0")), "", "dsp 0.2.0 is gone"),
    ("on purpose", changed(drop("dsp", "0.2.0", "0.1.0")), "dsp@0.2.0", None),
    ("an older one is gone", changed(drop("dsp", "0.1.0", "0.2.0")), "", "dsp 0.1.0 is gone"),
    ("the library is meant, and only a version is gone", changed(drop("dsp", "0.1.0", "0.2.0")), "dsp", "dsp was meant to be gone"),
    ("it goes back", changed(lambda n: n["dsp"].update(latest="0.1.0")), "", "dsp goes back from 0.2.0 to 0.1.0"),
    ("it goes back, and another version is meant", changed(lambda n: n["dsp"].update(latest="0.1.0")), "dsp@0.1.0", "dsp goes back from 0.2.0 to 0.1.0"),
    ("meant to be gone and isn't", OLD, "midi", "midi was meant to be gone"),
    ("meant to be gone and never there", OLD, "nosuch", "nosuch was meant to be gone"),
    ("another file for a version", changed(other_file), "", "dsp 0.1.0 has another file for windows-x64"),
    ("a platform is gone", changed(no_file), "", "dsp 0.1.0 has another file for windows-x64, or none"),
    ("everything is gone", {}, "", "midi is gone"),
]


def run(new, old, meant):
    with tempfile.TemporaryDirectory() as d:
        for name, libraries in (("new", new), ("old", old)):
            with open(f"{d}/{name}", "w") as f:
                json.dump({"libraries": libraries}, f)
        r = subprocess.run([sys.executable, "-I", f"{HERE}/compare_index.py", f"{d}/new", f"{d}/old", meant], capture_output=True, text=True)
        return r.returncode, r.stdout + r.stderr


wrong = 0
for what, new, meant, says in CASES + [("the one that's out lists nothing", None, "", "lists nothing")]:
    code, text = run(*((new, OLD) if new is not None else (OLD, {})), meant)
    ok = code == 0 if says is None else code == (3 if says is SAME else 1) and says in text and "Traceback" not in text
    wrong += not ok
    if not ok:
        print(f"WRONG {what} ({meant}): exit {code}\n{text}")
print(f"{len(CASES) + 1} cases, {wrong} wrong")
sys.exit(wrong > 0)
