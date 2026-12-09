#!/usr/bin/env python3
"""Lets a Jacket linux-arm64 release (checked on 0.45.0) run on glibc older than 2.39.

The release's executables use pidfd_spawnp and pidfd_getpid as weak symbols, and cope when they are absent. The
linux-x64 release marks the GLIBC_2.39 version need WEAK to match, so it runs on Ubuntu 22.04. The linux-arm64 release
does not, so the loader refuses to start it there. This sets that same flag. Arguments are executables, patched in
place; a file already patched, or without the need, is left alone.
"""
import struct
import sys

VERSION = b"GLIBC_2.39"
SHT_GNU_VERNEED = 0x6ffffffe
VER_FLG_WEAK = 2


def patch(path):
    with open(path, "r+b") as f:
        data = bytearray(f.read())
        if data[:6] != b"\x7fELF\x02\x01":
            sys.exit(f"{path}: not a little-endian ELF64 file")
        shoff = struct.unpack_from("<Q", data, 40)[0]
        shentsize, shnum = struct.unpack_from("<HH", data, 58)
        for i in range(shnum):
            at = shoff + i * shentsize
            sh_type = struct.unpack_from("<I", data, at + 4)[0]
            if sh_type != SHT_GNU_VERNEED:
                continue
            offset, _size, link = struct.unpack_from("<QQI", data, at + 24)
            strings = struct.unpack_from("<Q", data, shoff + link * shentsize + 24)[0]
            need = offset
            while True:
                _version, count, _file, aux, next_need = struct.unpack_from("<HHIII", data, need)
                entry = need + aux
                for _ in range(count):
                    _hash, flags, _other, name, next_aux = struct.unpack_from("<IHHII", data, entry)
                    end = data.index(0, strings + name)
                    if bytes(data[strings + name:end]) == VERSION and not flags & VER_FLG_WEAK:
                        struct.pack_into("<H", data, entry + 4, flags | VER_FLG_WEAK)
                        f.seek(0)
                        f.write(data)
                        print(f"{path}: {VERSION.decode()} marked weak")
                        return
                    entry += next_aux
                if not next_need:
                    break
                need += next_need
        print(f"{path}: nothing to do")


for executable in sys.argv[1:]:
    patch(executable)
