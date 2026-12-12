#!/usr/bin/env python3
"""Writes what the tests compare with, by C++ programs on Dear ImGui itself. Maintainers only, on Linux:

    jaic tools/build_libs.jai -interp -- force     # makes .build/source
    python3 -I tools/oracle/make_golden.py          # writes tests/golden/draw_data.golden and layouts.txt
    python3 -I tools/oracle/make_golden.py check    # writes nothing. Says whether they'd be the same, and runs oracle.cpp with sanitizers

It needs g++, and clang++ for the sanitizers. The sources and flags are build_libs.jai's. layouts.txt has the size of each struct in c/module.jai and where its members
start, as the C++ compiler has them in imgui.h: the module itself is made from dear_bindings' C header, so this compares the two.
"""
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
SOURCE = ROOT / ".build/source"
WORK = ROOT / ".build/oracle"
FLAGS = ["-std=c++11", "-fno-exceptions", "-fno-rtti", "-fno-threadsafe-statics", "-ffp-contract=off", "-w", f"-I{SOURCE}"]
IMGUI = ["imgui.cpp", "imgui_demo.cpp", "imgui_draw.cpp", "imgui_tables.cpp", "imgui_widgets.cpp", "imgui_shim.cpp"]

# Structs that C++ has as templates, and members that C++ has as bit-fields, which have no offset.
SKIPPED_STRUCTS = re.compile(r"^(ImVector_|ImSmallStack__)")
SKIPPED_MEMBERS = re.compile(r"^__")


def run(*args):
    print("$", " ".join(str(a) for a in args[:3]), "...")
    subprocess.run([str(a) for a in args], check=True)


def build(name, *extra, optimize="-O3", cxx="g++"):
    folder = WORK / name
    folder.mkdir(parents=True, exist_ok=True)
    objects = []
    for source in [SOURCE / s for s in IMGUI] + [HERE / "oracle.cpp"]:
        o = folder / (source.stem + ".o")
        # The standard library of the oracle itself wants exceptions and RTTI, which changes nothing in Dear ImGui.
        flags = [f for f in FLAGS if source.stem != "oracle" or not f.startswith("-fno-ex") and f != "-fno-rtti"]
        run(cxx, *flags, optimize, *extra, "-c", source, "-o", o)
        objects.append(o)
    run(cxx, *extra, *objects, "-o", folder / "oracle", "-lpthread")
    return folder / "oracle"


def layouts():
    text = (ROOT / "c/module.jai").read_text()
    found = re.findall(r"check_layout\(type_info\(Layout_Of\((\w+)\)\), (\d+), (\d+), string\.\[(.*?)\], int\.\[(.*?)\]\)", text)
    assert len(found) > 40, len(found)
    lines = ['#include "imgui.h"', "#include <stdio.h>", "#include <stddef.h>", "int main() {"]
    structs = 0
    for name, _, _, members, _ in found:
        if SKIPPED_STRUCTS.match(name):
            continue
        cpp = name.removesuffix("_t")
        if not cpp.startswith("Im"):
            cpp = "ImGui" + cpp
        lines.append(f'printf("{name} %zu %zu", sizeof({cpp}), alignof({cpp}));')
        for member in re.findall(r'"(\w+)"', members):
            if not SKIPPED_MEMBERS.match(member):
                lines.append(f'printf(" {member}=%zu", offsetof({cpp}, {member}));')
        lines.append('printf("\\n");')
        structs += 1
    lines.append("}")
    (WORK / "layouts.cpp").write_text("\n".join(lines))
    run("g++", *FLAGS, WORK / "layouts.cpp", "-o", WORK / "layouts")
    out = subprocess.run([str(WORK / "layouts")], check=True, capture_output=True, text=True).stdout
    print(f"{structs} structs, {out.count('=')} members")
    return out


def main():
    check = sys.argv[1:] == ["check"]
    assert check or not sys.argv[1:], __doc__
    WORK.mkdir(parents=True, exist_ok=True)
    golden = ROOT / "tests/golden"
    golden.mkdir(exist_ok=True)
    new = {"layouts.txt": layouts().encode()}
    run(build("plain"), WORK / "draw_data.golden")
    new["draw_data.golden"] = (WORK / "draw_data.golden").read_bytes()
    for name, data in new.items():
        if check:
            assert (golden / name).read_bytes() == data, f"{name} would change"
            print(name, "is as it would be written")
        else:
            (golden / name).write_bytes(data)
            print("wrote", golden / name, len(data), "bytes")
    if check:
        # -fno-sanitize=... for what upstream does on purpose: see MAINTAINING.md.
        run(build("asan", "-g", "-fsanitize=address,undefined", "-fno-sanitize-recover=all", optimize="-O1", cxx="clang++"), WORK / "draw_data_asan.bin")
        run(build("tsan", "-g", "-fsanitize=thread", optimize="-O1", cxx="clang++"), "threads")
        print("no findings from AddressSanitizer, UndefinedBehaviorSanitizer and ThreadSanitizer")


main()
