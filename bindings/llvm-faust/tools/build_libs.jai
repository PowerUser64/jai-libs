// Provides the host's merged LLVM archive at lib/<platform>/. Maintainers and CI only; consumers use
// tools/fetch.jai or a copy of the archive.
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
// Nothing is compiled: this downloads upstream's pinned prebuilt LLVM (grame-cncm/faust release llvm-23.1.3-1) and
// merges its archives into one. Needs, by platform:
//   Linux    tar + xz (upstream ships .tar.xz, which Jai cannot read), ar, nm, objcopy, and cc for libstdc++.a
//   macOS    tar + xz, libtool (Xcode Command Line Tools)
//   Windows  lib.exe, from a Visual Studio developer prompt
//
// Linux only: upstream built against libstdc++ with GCC 14 and links nothing in, so libstdc++.a goes in the archive.
// Its symbols are then given the prefix PREFIX throughout, so this archive cannot clash with another binding's C++
// runtime (see README, "C++ runtime"). The renames are written to lib/<platform>/cxx_runtime.map for bindings that
// compile C++ against this LLVM.
//
// Options, after `--`:
//   force                 rebuild
//   work=<dir>            where to keep downloads and unpacked trees (default .build)
//   libstdcxx=<file>      the libstdc++.a to embed (default: what `cc -print-file-name` reports). It sets the glibc
//                         floor, so publish from the oldest toolchain: ubuntu-22.04's GCC 11 gives glibc 2.35 at most.
//   platform=<plat>       merge another Linux platform's archive from this Linux host; needs libstdcxx= and an
//                         objcopy that understands the target (llvm-objcopy is tried when objcopy does not).
#load "../../../tools/build_common.jai";
#import "Hash_Table";
#import "Sort";

VERSION :: "23.1.3-1";
BASE :: "https://github.com/grame-cncm/faust/releases/download/llvm-23.1.3-1";
PREFIX :: "lfcxx_";

Upstream :: struct {
    platform: string;
    asset: string;
    sha256: string;
}

UPSTREAM :: Upstream.[
    .{ "linux-x64", "faust-llvm-23.1.3-1-linux-x86_64.tar.xz", "cb815c64ec335e65e2268f3d26406cd38541a701441271fce8f032d05f092c00" },
    .{ "linux-arm64", "faust-llvm-23.1.3-1-linux-aarch64.tar.xz", "6b2b7edcb5be77a602e232546f8da0596cd447a4449c06c21edfb34fd77f47ac" },
    .{ "macos-arm64", "faust-llvm-23.1.3-1-macos-arm64.tar.xz", "8f8e281dc0c91258c3b1c604b5d7f0de2eac2f24a307feabdb4331224300ed5d" },
    .{ "macos-x64", "faust-llvm-23.1.3-1-macos-x86_64.tar.xz", "b73cc0ffb1538611b228e045f29b660d8b2763feb9832226595932625fe062e1" },
    .{ "windows-x64", "faust-llvm-23.1.3-1-windows-x64.zip", "4a86e1bf46b7742e4300d70f0f1c7bdee84455ddfbdd5e4c82288e144cf6ef11" },
];

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);

    platform := option("platform=", host_platform());
    work := option("work=", ".build");
    is_linux := begins_with(platform, "linux");
    is_windows := begins_with(platform, "windows");
    if platform != host_platform() && !(is_linux && begins_with(host_platform(), "linux"))
        die("platform= only works between Linux platforms");

    name := ifx is_windows then "llvm-faust.lib" else "libllvm-faust.a";
    output := tprint("lib/%/%", platform, name);
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    up: Upstream;
    for UPSTREAM if it.platform == platform up = it;
    if !up.asset die("unknown platform %", platform);

    // Upstream's folder layout is llvm/{lib,include,bin,BUILDINFO.txt}.
    make_directory_if_it_does_not_exist(work, recursive = true);
    cache := tprint("%/%", work, up.asset);
    unpack := tprint("%/%", work, platform);
    if !file_exists(cache) download(tprint("%/%", BASE, up.asset), cache);
    verify_sha256(cache, up.sha256);
    if !file_exists(tprint("%/llvm/BUILDINFO.txt", unpack)) unpack_upstream(cache, unpack);
    lib_dir := tprint("%/llvm/lib", unpack);

    archives := upstream_archives(lib_dir, is_windows);
    print("merging % upstream archives\n", archives.count);
    make_directory_if_it_does_not_exist(tprint("lib/%", platform), recursive = true);
    if file_exists(output) file_delete(output);

    if is_linux {
        libstdcxx := option("libstdcxx=", "");
        if !libstdcxx libstdcxx = default_libstdcxx();
        print("embedding %\n", libstdcxx);
        merged := tprint("%/merged-%.a", work, platform);
        // With the rest of GCC's runtime, so that a program links without the C compiler's own libraries, as with the official Jai compiler.
        runtime := string.[libstdcxx, option("libgcc_eh=", ""), option("libgcc=", "")];
        if !runtime[1] runtime[1] = compiler_file("libgcc_eh.a");
        if !runtime[2] runtime[2] = compiler_file("libgcc.a");
        print("embedding % and %\n", runtime[1], runtime[2]);
        merge_with_ar(merged, archives, runtime);
        map := tprint("lib/%/cxx_runtime.map", platform);
        write_rename_map(map, runtime, merged);
        rename_symbols(map, merged, output);
        file_delete(merged);
        warn_about_glibc_floor(output);
        check_runtime_is_private(output, runtime);
        check_runtime_helpers(output, platform);
    } else if is_windows {
        // The objects carry /DEFAULTLIB:msvcprt and MSVCRT and were built /MD, which is what jaic links with.
        args: [..] string;
        array_add(*args, "lib", "/nologo", tprint("/OUT:%", output));
        array_add(*args, ..archives);
        run(..args);
    } else {
        args: [..] string;
        array_add(*args, "libtool", "-static", "-no_warning_for_no_symbols", "-o", output);
        array_add(*args, ..archives);
        run(..args);
    }
    print("wrote %\n", output);
}

option :: (prefix: string, fallback: string) -> string {
    for get_command_line_arguments() if begins_with(it, prefix) return slice(it, prefix.count, it.count - prefix.count);
    return fallback;
}

verify_sha256 :: (path: string, want: string) {
    bytes, ok := read_entire_file(path);
    if !ok die("cannot read %", path);
    defer free(bytes);
    have := sha256_hex(cast([] u8) bytes);
    if have != want {
        if !is_offline() file_delete(path);
        die("sha256 mismatch for %: expected %, got %", path, want, have);
    }
}

unpack_upstream :: (archive: string, dest: string) {
    make_directory_if_it_does_not_exist(dest, recursive = true);
    #if OS == .WINDOWS {
        // Windows' own tar reads zip; the msys tar that a bash step may put first on PATH does not.
        run("C:\\Windows\\System32\\tar.exe", "-xf", archive, "-C", dest);
    } else {
        run("tar", "-xJf", archive, "-C", dest);
    }
}

// Every static LLVM library. libLTO and libRemarks are shared libraries on Unix. On Windows LTO.lib, Remarks.lib and
// LLVM-C.lib are import libraries for DLLs, and must stay out.
upstream_archives :: (lib_dir: string, is_windows: bool) -> [] string {
    names: [..] string;
    visitor :: (info: *File_Visit_Info, names: *[..] string) {
        name := info.short_name;
        keep: bool;
        if ends_with(name, ".a") keep = begins_with(name, "libLLVM");
        else if ends_with(name, ".lib") keep = begins_with(name, "LLVM") && name != "LLVM-C.lib";
        if keep && !info.is_directory array_add(names, copy_string(info.full_name));
    }
    visit_files(lib_dir, recursive = false, *names, visitor);
    if !names.count die("no LLVM archives in %", lib_dir);
    quick_sort(names, compare_strings);
    return names;
}

default_libstdcxx :: () -> string { return compiler_file("libstdc++.a"); }

compiler_file :: (name: string) -> string {
    result, out := run_command("cc", tprint("-print-file-name=%", name), capture_and_return_output = true);
    path := trim(out);
    if result.exit_code != 0 || !file_exists(path) die("cc cannot find % (found '%'). Install g++, or pass libstdcxx=, libgcc_eh= and libgcc=", name, path);
    return path;
}

// GNU ar's MRI script: `addlib` keeps every member, including same-named ones. libstdc++.a goes in under a name without
// a `+`: on ubuntu-22.04 (binutils 2.38) `ar -M` exited 9 until this and the way ar is started changed together. The `+`
// is a suspicion, not a finding, since the failing runs did not capture ar's error. `run` now shows it if this recurs.
merge_with_ar :: (output: string, archives: [] string, runtime: [] string) {
    if file_exists(output) file_delete(output);
    script: String_Builder;
    print_to_builder(*script, "create %\n", output);
    for archives print_to_builder(*script, "addlib %\n", it);
    for runtime {
        copy := tprint("%.runtime%.a", output, it_index);
        if !copy_file(it, copy) die("cannot copy %", it);
        print_to_builder(*script, "addlib %\n", copy);
    }
    append(*script, "save\nend\n");
    path := tprint("%.mri", output);
    if !write_entire_file(path, builder_to_string(*script)) die("cannot write %", path);
    defer file_delete(path);
    run("sh", "-c", tprint("ar -M < '%'", path));
    for runtime file_delete(tprint("%.runtime%.a", output, it_index));
}

// Fails if a name of GCC's runtime is left without PREFIX, needed or defined. The unwinder has to be one copy for everything in the archive: LLVM's JIT tells it
// about compiled code through __register_frame, and an exception thrown with one copy can't be handled by another.
check_runtime_is_private :: (archive: string, runtime: [] string) {
    names: Table(string, bool);
    defer deinit(*names);
    for runtime for defined_globals(it) table_set(*names, it, true);
    if !table_find_pointer(*names, "_Unwind_RaiseException") || !table_find_pointer(*names, "__register_frame") die("no unwinder in %", runtime);
    renamed_unwinder := false;
    result, out := run_command("nm", "--format=posix", archive, capture_and_return_output = true);
    if result.exit_code != 0 result, out = run_command("llvm-nm", "--format=posix", archive, capture_and_return_output = true);
    if result.exit_code != 0 die("nm failed on %", archive);
    for line: split(out, "\n") {
        fields := split(line, " ");
        if fields.count < 2 || fields[1].count != 1 continue;
        kind := fields[1][0];
        if kind >= #char "a" && kind <= #char "z" && kind != #char "w" && kind != #char "v" && kind != #char "u" continue;   // local
        if table_find_pointer(*names, fields[0]) die("% has % without the prefix %", archive, fields[0], PREFIX);
        if fields[0] == "_dl_find_object" die("% needs _dl_find_object, from glibc 2.35: embed GCC 11's libgcc_eh.a, as on ubuntu-22.04", archive);
        if fields[0] == PREFIX_UNWIND && kind == #char "T" renamed_unwinder = true;
    }
    if !renamed_unwinder die("% doesn't define %", archive, PREFIX_UNWIND);
    print("GCC's runtime is in the archive, and private to it\n");
}
PREFIX_UNWIND :: #run join(PREFIX, "_Unwind_RaiseException");

// Fails if the archive hasn't every procedure of libgcc that c/runtime_helpers.jai gives to code compiled by the JIT. A program that uses the JIT wouldn't link.
check_runtime_helpers :: (archive: string, platform: string) {
    text, ok := read_entire_file("c/runtime_helpers.jai");
    if !ok die("cannot read c/runtime_helpers.jai");
    defined: Table(string, bool);
    defer deinit(*defined);
    for defined_globals(archive) table_set(*defined, it, true);
    checked := 0;
    other_cpu := false;
    nested := false;
    for line: split(text, "\n") {
        // The last block has the declarations: first those for both processors, then x64's, then arm64's.
        if begins_with(line, "    #if CPU == .X64 {") { nested = true; other_cpu = !ends_with(platform, "x64"); }
        if nested && begins_with(line, "    } else {") other_cpu = ends_with(platform, "x64");
        name := trim(line);
        if !begins_with(name, PREFIX) || other_cpu continue;
        found, symbol := split_from_left(name, " ");
        if !found continue;
        if !table_find_pointer(*defined, symbol) die("% hasn't %, which c/runtime_helpers.jai names", archive, symbol);
        checked += 1;
    }
    if checked < 50 die("only % procedures found in c/runtime_helpers.jai", checked);
    print("% procedures of libgcc are there for the JIT\n", checked);
}

// Which symbols get PREFIX:
//   1. everything libstdc++.a, libgcc_eh.a and libgcc.a define, including the personality's `DW.ref.` indirection cell. That cell is a COMDAT
//      shared by every C++ object in a program, so leaving it would bind our frames to someone else's personality.
//      Constructors and destructors also get their C5/D5 COMDAT group names: no symbol has such a name, so nm cannot
//      list them, but a neighbour's group of the same name would otherwise replace ours and leave our renamed C1/C2
//      symbols undefined.
//   2. LLVM's few global C symbols that lack an LLVM-ish name, such as `Cleanup` and `EmbedDebug` (cl::opt globals).
//      Debuggers look up __jit_debug_* by name, so those stay.
write_rename_map :: (map_path: string, runtime: [] string, merged: string) {
    table: Table(string, bool);
    defer deinit(*table);
    lines: String_Builder;
    add :: (name: string, table: *Table(string, bool), lines: *String_Builder) {
        if table_find_pointer(table, name) return;
        table_add(table, name, true);
        print_to_builder(lines, "% %0%\n", name, PREFIX, name);
    }
    add("DW.ref.__gxx_personality_v0", *table, *lines);
    add("DW.ref.__gcc_personality_v0", *table, *lines);
    for library: runtime for defined_globals(library) {
        add(it, *table, *lines);
        for i: 0..it.count - 3 {
            c, digit, next := it[i], it[i + 1], it[i + 2];
            structor := (c == #char "C" && digit >= #char "1" && digit <= #char "3" && (next == #char "E" || next == #char "I"))
                     || (c == #char "D" && digit >= #char "0" && digit <= #char "2" && next == #char "E");
            if !structor continue;
            group := copy_string(it);
            group[i + 1] = #char "5";
            add(group, *table, *lines);
        }
    }
    for defined_globals(merged) {
        if begins_with(it, "_Z") || begins_with(it, PREFIX) continue;
        if begins_with(it, "LLVM") || begins_with(it, "llvm") || begins_with(it, "_llvm") continue;
        if begins_with(it, "__jit_debug_") continue;
        add(it, *table, *lines);
    }
    write_entire_file(map_path, builder_to_string(*lines));
    print("% lists % renames\n", map_path, table.count);
}

defined_globals :: (archive: string) -> [] string {
    result, out := run_command("nm", "--defined-only", "--format=posix", archive, capture_and_return_output = true);
    if result.exit_code != 0 || !out.count {
        result, out = run_command("llvm-nm", "--defined-only", "--format=posix", archive, capture_and_return_output = true);
        if result.exit_code != 0 die("nm failed on %", archive);
    }
    names: [..] string;
    for line: split(out, "\n") {
        fields := split(line, " ");
        if fields.count < 2 continue;
        kind := fields[1];
        if kind.count != 1 continue;
        // Upper case is global; w, v and u are the weak and unique forms. A, like `*ABS*`, is never a real export.
        c := kind[0];
        if (c >= #char "B" && c <= #char "Z") || c == #char "w" || c == #char "v" || c == #char "u"
            array_add(*names, fields[0]);
    }
    return names;
}

rename_symbols :: (map: string, input: string, output: string) {
    arg := tprint("--redefine-syms=%", map);
    if run("objcopy", arg, input, output, may_fail = true) == 0 return;
    print("objcopy could not do this; trying llvm-objcopy\n");
    run("llvm-objcopy", arg, input, output);
}

warn_about_glibc_floor :: (archive: string) {
    result, out := run_command("nm", "--undefined-only", "--format=posix", archive, capture_and_return_output = true);
    if result.exit_code != 0 result, out = run_command("llvm-nm", "--undefined-only", "--format=posix", archive, capture_and_return_output = true);
    for line: split(out, "\n") if begins_with(line, "__isoc23_") || begins_with(line, "arc4random") {
        print("warning: % needs a recent glibc (%). Publish from an older toolchain.\n", archive, line);
        break;
    }
}
