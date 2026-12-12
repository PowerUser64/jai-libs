# Tries official.py on made-up rounds and packages: python3 -I .github/index/official_test.py
import hashlib, io, os, sys, tarfile, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
folder = tempfile.TemporaryDirectory()
os.environ["OFFICIAL_STATUS"] = folder.name
sys.path.insert(0, HERE)
import official

wrong = count = 0


def check(what, got, want):
    global wrong, count
    count += 1
    if got != want:
        wrong += 1
        print(f"WRONG {what}: {got}, not {want}")


def package(name, code=b"main :: () {}\n", archives=(b"object",)):
    files = {"module.jai": code, "examples/hello.jai": b"not imported", "README.md": b"text"}
    for i, data in enumerate(archives):
        files[f"lib/linux-x64/lib{i}.a"] = data
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode="w:gz") as t:
        for path, data in files.items():
            info = tarfile.TarInfo(f"{name}/{path}")
            info.size = len(data)
            t.addfile(info, io.BytesIO(data))
    return out.getvalue()


def sha(data):
    return hashlib.sha256(data).hexdigest()


def status(rounds=(), archives=(), facts=()):
    def put(name, rows):
        with open(f"{folder.name}/{name}", "w") as f:
            f.write("# a comment\n" + "".join("\t".join(row) + "\n" for row in rows))
    put("rounds.txt", [("round", lib, str(n), "2026-12-12", "linux-x64", "abc", "5", "0", "0", code, result, "the published one", "ran") for lib, n, code, result in rounds] + [("since", "a", "b", "code", "why")])
    put("archives.txt", [("archive", str(n), lib, archive) for n, lib, archive in archives])
    put("facts.txt", [("fact", lib, kind, path, text, what, "who") for lib, kind, path, text, what in facts] + [("who", "a", "b", "c")])


def ask(packages, needs={}):
    """For {(library, version): package}, in publishing order, what official.py says of each."""
    libraries, codes = {}, {}
    for (name, version), data in packages.items():
        library = libraries.setdefault(name, {"versions": {}})
        library["latest"] = version
        library["versions"][version] = {"needs": needs.get(name, [])}
        codes.setdefault(name, {})[version] = official.inspect(name, version, data)
    official.add(libraries, codes)
    return {(name, version): entry["official"] for name, library in libraries.items() for version, entry in library["versions"].items()}


code = official.digest({"module.jai": b"main :: () {}\n"})
check("a comment, an empty line and the line ends don't count", official.digest({"module.jai": b"// why\r\n\r\nmain :: () {}\r\n"}), code)
check("code does", official.digest({"module.jai": b"main :: () { }\n"}) == code, False)
check("a file's name does", official.digest({"other.jai": b"main :: () {}\n"}) == code, False)
check("what isn't imported", [official.imported(p) for p in ("module.jai", "c/module.jai", "examples/a.jai", "tests/a.jai", "x/lib/a.jai", ".build/a.jai", "a.txt")], [True, True, False, False, False, False, False])

A, OTHER = sha(b"object"), sha(b"other")
works = {"standing": "works", "platform": "linux-x64", "round": 13}
partly = {"standing": "partly", "platform": "linux-x64", "round": 13}
unknown = {"standing": "unknown"}
one = {("zstd", "1"): package("zstd")}
CASES = [  # what, rounds, archives, facts, what it must say of zstd 1
    ("the code and the archive of a round", [("zstd", 13, code, "works")], [(13, "zstd", A)], [], works),
    ("the code of a round, and another archive", [("zstd", 13, code, "works")], [(13, "zstd", OTHER)], [], unknown),
    ("the archive of another round", [("zstd", 13, code, "works")], [(12, "zstd", A)], [], unknown),
    ("the archive of another library", [("zstd", 13, code, "works")], [(13, "soxr", A)], [], unknown),
    ("no archive is known", [("zstd", 13, code, "works")], [], [], unknown),
    ("other code, with the archive of a round", [("zstd", 13, "0" * 16, "works")], [(13, "zstd", A)], [], unknown),
    ("no round", [], [(13, "zstd", A)], [], unknown),
    ("a round that it partly passed", [("zstd", 13, code, "partly")], [(13, "zstd", A)], [], partly),
    ("a round where it didn't work", [("zstd", 13, code, "not")], [(13, "zstd", A)], [], {**works, "standing": "not"}),
    ("the last round counts", [("zstd", 11, code, "works"), ("zstd", 13, code, "partly")], [(11, "zstd", A), (13, "zstd", A)], [], partly),
    ("a round of other code after it doesn't", [("zstd", 13, code, "works"), ("zstd", 14, "0" * 16, "not")], [(13, "zstd", A), (14, "zstd", A)], [], works),
    ("works, before the checks saw a NaN", [("zstd", 10, code, "works")], [(10, "zstd", A)], [], unknown),
    ("partly, before that", [("zstd", 10, code, "partly")], [(10, "zstd", A)], [], {**partly, "round": 10}),
    ("a known problem of this version", [("zstd", 13, code, "works")], [(13, "zstd", A)], [("zstd", "known", "jai-libs.toml", 'version = "1"', "no linking")], {**partly, "problems": ["no linking"]}),
    ("of another version", [("zstd", 13, code, "works")], [(13, "zstd", A)], [("zstd", "known", "jai-libs.toml", 'version = "1-1"', "no linking")], works),
    ("of another library", [("zstd", 13, code, "works")], [(13, "zstd", A)], [("soxr", "known", "jai-libs.toml", 'version = "1"', "no linking")], works),
    ("one that's only suspected", [("zstd", 13, code, "works")], [(13, "zstd", A)], [("zstd", "unknown", "jai-libs.toml", 'version = "1"', "new")], works),
    ("a known problem in its code, and no round", [], [], [("zstd", "known", "module.jai", "main ::", "bad form")], {"standing": "unknown", "problems": ["bad form"]}),
]
for what, rounds, archives, facts, want in CASES:
    status(rounds, archives, facts)
    check(what, ask(one)[("zstd", "1")], want)

status([("midi", 13, code, "works")])
check("nothing compiled, so the code is enough", ask({("midi", "1"): package("midi", archives=())})[("midi", "1")], works)

status([("two", 13, code, "works")], [(13, "two", A)])
check("one of two archives isn't the round's", ask({("two", "1"): package("two", archives=(b"object", b"other"))})[("two", "1")], unknown)

status([("a", 13, code, "works"), ("b", 13, code, "works"), ("c", 13, code, "works")], [(13, "b", A)])
chain = {("a", "1"): package("a", archives=()), ("b", "1"): package("b"), ("c", "1"): package("c", archives=())}
needs = {"c": ["a"], "a": ["b"]}
check("what it needs works too", ask(chain, needs)[("c", "1")], works)
chain[("b", "2")] = package("b", archives=(b"other",))
got = ask(chain, needs)
check("what it needs has a newer version that nobody tried", [got[("a", "1")], got[("c", "1")], got[("b", "1")]], [unknown, unknown, works])

print(f"{count} cases, {wrong} wrong")
sys.exit(wrong > 0)
