"""Fails if a Linux archive asks for an executable stack: check.py <archive.a>...

An object says so with the executable flag on its .note.GNU-stack section. lld, which the official Jai compiler links with, refuses it, and
GNU ld gives the whole program an executable stack. On x86-64, GNU ld takes an object without the section, such as one from an assembly file
that doesn't write it, as asking too, so that fails here as well. On arm64 it doesn't, so there only the flag counts.
"""
import struct
import sys

SHF_EXECINSTR = 4
EM_X86_64 = 62


def members(data):
    if data[:8] != b"!<arch>\n":
        raise ValueError("not an archive")
    at, names = 8, b""
    while at + 60 <= len(data):
        name, size = data[at:at + 16].decode().rstrip(), int(data[at + 48:at + 58])
        body = data[at + 60:at + 60 + size]
        if name == "//":
            names = body
        elif name not in ("/", "/SYM64/"):
            if name.startswith("/"):
                start = int(name[1:])
                name = names[start:names.index(b"/\n", start)].decode()
            yield name.rstrip("/"), body
        at += 60 + size + (size & 1)


def problem(obj):
    """Why this object asks for an executable stack, or ""."""
    if obj[:6] != b"\x7fELF\x02\x01":
        return "not a 64-bit ELF object, so this check can't read it"
    machine = struct.unpack_from("<H", obj, 18)[0]
    table = struct.unpack_from("<Q", obj, 40)[0]
    entry, count, names_index = struct.unpack_from("<HHH", obj, 58)
    section = lambda i: struct.unpack_from("<IIQQQQIIQQ", obj, table + i * entry)
    if count == 0 and table:
        count = section(0)[5]
    if names_index == 0xFFFF:
        names_index = section(0)[6]
    names = section(names_index)[4]
    for i in range(count):
        header = section(i)
        start = names + header[0]
        if obj[start:start + 16] == b".note.GNU-stack\0":
            return "its .note.GNU-stack is executable" if header[2] & SHF_EXECINSTR else ""
    return "it has no .note.GNU-stack" if machine == EM_X86_64 else ""


def check(path):
    with open(path, "rb") as f:
        data = f.read()
    found, objects = [], 0
    for name, body in members(data):
        objects += 1
        why = problem(body)
        if why:
            found.append(f"{name}: {why}")
    if not objects:
        found.append("it holds no objects")
    return objects, found


def main(paths):
    if not paths:
        sys.exit("usage: check.py <archive.a>...")
    failed = False
    for path in paths:
        objects, found = check(path)
        print(f"{path}: {objects} objects, {len(found)} problems")
        for line in found[:10]:
            print(f"::error::{path}: {line}")
        failed = failed or bool(found)
    sys.exit(1 if failed else 0)


main(sys.argv[1:])
