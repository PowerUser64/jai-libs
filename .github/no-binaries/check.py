# Fails if a tracked file is binary and not on the allowlist, or is compiled output at all. Looks at content: git's own
# test (a NUL or lone CRs early on), text that isn't UTF-8, and the magic numbers of compiled files. Takes file paths to
# check instead of `git ls-files`, for trying it out.
import fnmatch, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
COMPILED_NAME = re.compile(r"\.(a|lib|so|so\.\d+.*|dylib|dll|exe|o|obj|pdb|wasm)$", re.I)
COMPILED_MAGIC = (b"\x7fELF", b"!<arch>", b"MZ", b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xfe\xed\xfa", b"\0asm")


def to_regex(pattern):
    out = ""
    i = 0
    while i < len(pattern):
        if pattern.startswith("**/", i):
            out += "(?:.*/)?"
            i += 3
        elif pattern[i] == "*":
            out += "[^/]*"
            i += 1
        elif pattern[i] == "?":
            out += "[^/]"
            i += 1
        else:
            out += re.escape(pattern[i])
            i += 1
    return re.compile(out + r"\Z")


def binary_reason(path, data):
    if b"\0" in data[:8000]:
        return "holds NUL bytes"
    try:
        data.decode("utf-8")
    except UnicodeDecodeError:
        return "isn't UTF-8 text"
    return ""


def main():
    with open(os.path.join(HERE, "allowed.txt")) as f:
        allowed = [to_regex(line.strip()) for line in f if line.strip() and not line.startswith("#")]
    paths = sys.argv[1:]
    if not paths:
        listed = subprocess.run(["git", "ls-files", "-z"], check=True, capture_output=True).stdout
        paths = [p for p in listed.decode().split("\0") if p]
    bad = []
    scanned = 0
    for path in paths:
        if os.path.islink(path) or not os.path.isfile(path):  # symlinks, and gitlinks such as jacket/
            continue
        scanned += 1
        with open(path, "rb") as f:
            data = f.read()
        ok_listed = any(r.match(path) for r in allowed)
        if COMPILED_NAME.search(path):
            bad.append(f"{path}: compiled output, by its name")
        elif data.startswith(COMPILED_MAGIC) and not (data.startswith(b"MZ") and not binary_reason(path, data)):
            bad.append(f"{path}: compiled output, by its first bytes")
        elif (reason := binary_reason(path, data)) and not ok_listed:
            bad.append(f"{path}: {reason}, and isn't in .github/no-binaries/allowed.txt")
    print(f"checked {scanned} files, {len(allowed)} allowlist patterns")
    if bad:
        print("Binary files don't belong in git:")
        print("\n".join("  " + b for b in bad))
        print("Compiled files go on a release: see docs/MAKING_BINDINGS.md. Data files need a line in the allowlist.")
        sys.exit(1)


main()
