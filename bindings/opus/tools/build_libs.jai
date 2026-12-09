// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// One archive holds three Xiph libraries, compiled here straight from their release tarballs with `compile_c`, so
// nothing but a C compiler is needed: no CMake, autotools or meson.
//   libopus 1.6.1     the codec, floating point, with SIMD chosen as upstream's CMake chooses it (see below)
//   opusfile 0.12     reading .opus files: Ogg demuxing, seeking, chained streams. Without HTTP.
//   libogg 1.3.6      used by opusfile only
// plus tools/opus_shim.c, which turns opus's variadic `*_ctl` calls into fixed-arity ones.
//   Linux    cc, ld, objcopy, nm, ar.
//   macOS    Xcode Command Line Tools.
//   Windows  A Visual Studio prompt (cl, lib).
//
// SIMD, as upstream's CMake does it for each CPU:
//   x86-64   SSE and SSE2 always (every x86-64 CPU has them). SSE4.1 and AVX2+FMA code is compiled too, in files of its
//            own, and picked at run time by opus's CPUID check (OPUS_HAVE_RTCD).
//   arm64    NEON intrinsics always: AArch64 guarantees NEON, so upstream presumes it there and needs no run-time check.
// None of opus's neural-network extras (deep PLC, DRED, OSCE) are built: they're off by default upstream too, and would
// add about 20 MB of weights per platform.
//
// On Linux and macOS, everything is merged into one relocatable object in which only the public C API stays global, so
// opus's internal `celt_*`, `silk_*` and `ec_*` names can't meet another copy of libopus in the same program. COFF has no
// such step, so on Windows the archive is plain objects over the /MD CRT. libogg's names are changed at compile time on
// every platform, as other libraries contain libogg too, and this archive doesn't offer it.
//
// To cross-build for Linux, put a `cc` and `ar` for the target first on PATH, name the target and its other tools:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64 ld=ld.lld objcopy=llvm-objcopy nm=llvm-nm
#load "../../../tools/build_common.jai";
#import "Hash_Table";

OPUS_VERSION :: "1.6.1";
OPUS_URL :: "https://downloads.xiph.org/releases/opus/opus-1.6.1.tar.gz";
OPUS_SHA256 :: "6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1";

OPUSFILE_VERSION :: "0.12";
OPUSFILE_URL :: "https://downloads.xiph.org/releases/opus/opusfile-0.12.tar.gz";
OPUSFILE_SHA256 :: "118d8601c12dd6a44f52423e68ca9083cc9f2bfe72da7a8c1acb22a80ae3550b";

OGG_VERSION :: "1.3.6";
OGG_URL :: "https://downloads.xiph.org/releases/ogg/libogg-1.3.6.tar.gz";
OGG_SHA256 :: "83e6704730683d004d20e21b8f7f55dcb3383cdf84c0daedf30bde175f774638";

// opus's source lists live in these .mk files, which its CMake reads too. Each is a list of `NAME = \` blocks.
OPUS_LISTS :: string.["opus_sources.mk", "celt_sources.mk", "silk_sources.mk"];

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);

    platform := host_platform();
    if option("target") platform = option("target");
    windows := begins_with(platform, "windows");
    macos := begins_with(platform, "macos");
    x64 := ends_with(platform, "x64");

    output := tprint("lib/%/%", platform, ifx windows then "opus.lib" else "libopus.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    work := ".build";
    opus := tprint("%/opus-%", work, OPUS_VERSION);
    opusfile := tprint("%/opusfile-%", work, OPUSFILE_VERSION);
    ogg := tprint("%/libogg-%", work, OGG_VERSION);
    fetch_and_unpack(OPUS_URL, OPUS_SHA256, tprint("%.tar.gz", opus), work);
    fetch_and_unpack(OPUSFILE_URL, OPUSFILE_SHA256, tprint("%.tar.gz", opusfile), work);
    fetch_and_unpack(OGG_URL, OGG_SHA256, tprint("%.tar.gz", ogg), work);

    // libogg's configure writes config_types.h. These types are the same on every platform here.
    config := tprint("%/config", work);
    make_directory_if_it_does_not_exist(tprint("%/ogg", config), recursive = true);
    write_entire_file(tprint("%/ogg/config_types.h", config), CONFIG_TYPES_H);
    // opusfile includes config.h unconditionally. Everything it would say is passed as flags instead.
    write_entire_file(tprint("%/config.h", config), "/* Empty: see bindings/opus/tools/build_libs.jai */\n");
    // opus's own config.h needs only its version, for opus_get_version_string(); the rest are flags below.
    opus_config := tprint("%/config-opus", work);
    make_directory_if_it_does_not_exist(opus_config, recursive = true);
    write_entire_file(tprint("%/config.h", opus_config), tprint("#define PACKAGE_VERSION \"%\"\n", OPUS_VERSION));

    // The pinned public headers, for tools/generate.jai.
    make_directory_if_it_does_not_exist("vendor/include/ogg", recursive = true);
    for string.["opus.h", "opus_defines.h", "opus_types.h", "opus_multistream.h", "opus_projection.h"]
        copy_file(tprint("%/include/%", opus, it), tprint("vendor/include/%", it));
    copy_file(tprint("%/include/opusfile.h", opusfile), "vendor/include/opusfile.h");
    copy_file(tprint("%/include/ogg/ogg.h", ogg), "vendor/include/ogg/ogg.h");
    copy_file(tprint("%/include/ogg/os_types.h", ogg), "vendor/include/ogg/os_types.h");
    copy_file(tprint("%/ogg/config_types.h", config), "vendor/include/ogg/config_types.h");
    make_directory_if_it_does_not_exist("vendor/licenses", recursive = true);
    copy_file(tprint("%/COPYING", opus), "vendor/licenses/opus-COPYING");
    copy_file(tprint("%/COPYING", opusfile), "vendor/licenses/opusfile-COPYING");
    copy_file(tprint("%/COPYING", ogg), "vendor/licenses/libogg-COPYING");

    d := ifx windows then "/D" else "-D";
    i := ifx windows then "/I" else "-I";
    define :: (flags: *[..] string, d: string, names: ..string) { for names array_add(flags, tprint("%1%2", d, it)); }

    // Everything libogg defines gets a private name, in opusfile's objects as well as its own.
    renames: [..] string;
    for ogg_functions(tprint("%/include/ogg/ogg.h", ogg)) array_add(*renames, tprint("%1%2=opus_private_%2", d, it));

    // What upstream's CMake defines for a default, float, static build, less what only applies to other compilers.
    opus_flags: [..] string;
    array_add(*opus_flags, tprint("%1%2", i, opus_config));
    define(*opus_flags, d, "HAVE_CONFIG_H", "OPUS_BUILD", "NDEBUG", "ENABLE_HARDENING", "DISABLE_DEBUG_FLOAT", "HAVE_LRINT", "HAVE_LRINTF");
    if windows define(*opus_flags, d, "USE_ALLOCA", "_CRT_SECURE_NO_WARNINGS");
    else define(*opus_flags, d, "VAR_ARRAYS");
    if x64 {
        define(*opus_flags, d, "OPUS_HAVE_RTCD", "OPUS_X86_MAY_HAVE_SSE", "OPUS_X86_MAY_HAVE_SSE2", "OPUS_X86_MAY_HAVE_SSE4_1",
               "OPUS_X86_MAY_HAVE_AVX2", "OPUS_X86_PRESUME_SSE", "OPUS_X86_PRESUME_SSE2");
        if !windows define(*opus_flags, d, "CPU_INFO_BY_ASM");
    } else {
        define(*opus_flags, d, "OPUS_ARM_MAY_HAVE_NEON", "OPUS_ARM_MAY_HAVE_NEON_INTR", "OPUS_ARM_PRESUME_NEON",
               "OPUS_ARM_PRESUME_NEON_INTR", "OPUS_ARM_PRESUME_AARCH64_NEON_INTR");
    }
    array_add(*opus_flags, tprint("%1%2", i, opus));
    for string.["include", "celt", "silk", "silk/float", "dnn"] array_add(*opus_flags, tprint("%1%2/%3", i, opus, it));
    if !x64 array_add(*opus_flags, tprint("%1%2/silk/fixed", i, opus));   // silk's NEON code needs main_FIX.h
    if !windows {
        // Upstream's defaults: OPUS_STACK_PROTECTOR and OPUS_FORTIFY_SOURCE are on.
        array_add(*opus_flags, "-fstack-protector-strong", "-D_FORTIFY_SOURCE=2", "-std=gnu99");
    }

    lists := read_source_lists(opus);
    group :: (lists: Table(string, [] string), opus: string, names: ..string) -> [] string {
        files: [..] string;
        for name: names {
            found, list := table_find(*lists, name);
            if !found die("opus's .mk files have no %", name);
            for list array_add(*files, tprint("%/%", opus, it));
        }
        return files;
    }

    objects: [..] string;
    obj := tprint("%/obj-%", work, platform);
    compile :: (objects: *[..] string, sources: [] string, dir: string, flags: [] string, extra: ..string) {
        all: [..] string;
        array_add(*all, ..flags);
        array_add(*all, ..extra);
        array_add(objects, ..compile_c(sources, dir, all));
    }
    compile(*objects, group(lists, opus, "OPUS_SOURCES", "OPUS_SOURCES_FLOAT", "CELT_SOURCES", "SILK_SOURCES", "SILK_SOURCES_FLOAT"),
            tprint("%/opus", obj), opus_flags);
    if x64 {
        compile(*objects, group(lists, opus, "CELT_SOURCES_X86_RTCD", "SILK_SOURCES_X86_RTCD"), tprint("%/rtcd", obj), opus_flags);
        if windows {
            // MSVC compiles SSE4.1 intrinsics without a flag, and AVX2 only under /arch:AVX2.
            compile(*objects, group(lists, opus, "CELT_SOURCES_SSE", "CELT_SOURCES_SSE2", "CELT_SOURCES_SSE4_1", "SILK_SOURCES_SSE4_1"),
                    tprint("%/sse", obj), opus_flags);
            compile(*objects, group(lists, opus, "CELT_SOURCES_AVX2", "SILK_SOURCES_AVX2", "SILK_SOURCES_FLOAT_AVX2"),
                    tprint("%/avx2", obj), opus_flags, "/arch:AVX2");
        } else {
            compile(*objects, group(lists, opus, "CELT_SOURCES_SSE"), tprint("%/sse", obj), opus_flags, "-msse");
            compile(*objects, group(lists, opus, "CELT_SOURCES_SSE2"), tprint("%/sse2", obj), opus_flags, "-msse2");
            compile(*objects, group(lists, opus, "CELT_SOURCES_SSE4_1", "SILK_SOURCES_SSE4_1"), tprint("%/sse4_1", obj), opus_flags, "-msse4.1");
            compile(*objects, group(lists, opus, "CELT_SOURCES_AVX2", "SILK_SOURCES_AVX2", "SILK_SOURCES_FLOAT_AVX2"),
                    tprint("%/avx2", obj), opus_flags, "-mavx2", "-mfma", "-mavx");
        }
    } else {
        compile(*objects, group(lists, opus, "CELT_SOURCES_ARM_NEON_INTR", "SILK_SOURCES_ARM_NEON_INTR"), tprint("%/neon", obj), opus_flags);
    }

    ogg_flags: [..] string;
    array_add(*ogg_flags, ..renames);
    array_add(*ogg_flags, tprint("%1%2/include", i, ogg), tprint("%1%2", i, config));
    if windows define(*ogg_flags, d, "_CRT_SECURE_NO_WARNINGS");
    compile(*objects, .[tprint("%/src/bitwise.c", ogg), tprint("%/src/framing.c", ogg)], tprint("%/ogg", obj), ogg_flags);

    // What opusfile's configure would decide: float output, lrintf, no HTTP, no assertions.
    opusfile_flags: [..] string;
    array_add(*opusfile_flags, ..ogg_flags);
    define(*opusfile_flags, d, "HAVE_CONFIG_H", "OP_HAVE_LRINTF");
    array_add(*opusfile_flags, tprint("%1%2/include", i, opus), tprint("%1%2/include", i, opusfile));
    if !windows define(*opusfile_flags, d, "_FILE_OFFSET_BITS=64", "_GNU_SOURCE");
    opusfile_sources: [..] string;
    for string.["info.c", "internal.c", "opusfile.c", "stream.c"] array_add(*opusfile_sources, tprint("%/src/%", opusfile, it));
    compile(*objects, opusfile_sources, tprint("%/opusfile", obj), opusfile_flags);

    shim_flags: [..] string;
    array_add(*shim_flags, tprint("%1%2/include", i, opus));
    compile(*objects, .["tools/opus_shim.c"], tprint("%/shim", obj), shim_flags);

    if windows {
        archive_objects(objects, output);
    } else {
        api := public_symbols(objects);
        keep := tprint("%/keep-%.txt", work, platform);
        builder: String_Builder;
        for api print_to_builder(*builder, "%\n", ifx macos then tprint("_%", it) else it);
        write_entire_file(keep, builder_to_string(*builder));
        print("% public symbols\n", api.count);
        merged := tprint("%/opus-%.o", work, platform);
        if macos merge_macos(objects, keep, merged);
        else merge_linux(objects, keep, merged, api, work, platform);
        archive_objects(.[merged], output);
    }

    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}

CONFIG_TYPES_H :: #string END
#ifndef __CONFIG_TYPES_H__
#define __CONFIG_TYPES_H__
/* Written by bindings/opus/tools/build_libs.jai in place of libogg's configure: the same on every platform here. */
#include <stdint.h>
typedef int16_t ogg_int16_t;
typedef uint16_t ogg_uint16_t;
typedef int32_t ogg_int32_t;
typedef uint32_t ogg_uint32_t;
typedef int64_t ogg_int64_t;
typedef uint64_t ogg_uint64_t;
#endif
END

// `name=value` from the command line, or "".
option :: (name: string) -> string {
    prefix := tprint("%=", name);
    for get_command_line_arguments() if begins_with(it, prefix) return slice(it, prefix.count, it.count - prefix.count);
    return "";
}

option_or :: (name: string, fallback: string) -> string {
    value := option(name);
    return ifx value then value else fallback;
}

// Every `NAME = a.c b.c` list in opus's .mk files. Fails on a file named twice, since objects are named after the file.
read_source_lists :: (opus: string) -> Table(string, [] string) {
    lists: Table(string, [] string);
    for file: OPUS_LISTS {
        text, ok := read_entire_file(tprint("%/%", opus, file));
        if !ok die("cannot read %/%", opus, file);
        text = replace(text, "\\\n", " ");
        for line: split(text, "\n") {
            found, name, rest := split_from_left(line, "=");
            if !found continue;
            files: [..] string;
            for split(rest, " ") {
                word := trim(it);
                if word array_add(*files, word);
            }
            table_set(*lists, trim(name), files);
        }
    }
    if lists.count < 20 die("only % source lists in opus's .mk files", lists.count);
    return lists;
}

// Every function ogg.h declares: `extern <type> ogg...(`.
ogg_functions :: (header: string) -> [] string {
    text, ok := read_entire_file(header);
    if !ok die("cannot read %", header);
    names: [..] string;
    for line: split(text, "\n") {
        if !begins_with(line, "extern ") continue;
        end := find_index_from_left(line, "(");
        if end < 0 continue;
        begin := end;
        while begin > 0 && line[begin - 1] != #char " " && line[begin - 1] != #char "*" begin -= 1;
        name := slice(line, begin, end - begin);
        if begins_with(name, "ogg") array_add(*names, name);
    }
    if names.count < 40 die("only found % functions in %", names.count, header);
    return names;
}

// The functions the public headers declare that the objects define: opus.h, opus_multistream.h, opus_projection.h,
// opusfile.h, and tools/opus_shim.h. Headers mention internal names nowhere, so scanning them for `name(` is enough.
public_symbols :: (objects: [] string) -> [] string {
    declared: [..] string;
    headers := string.["vendor/include/opus.h", "vendor/include/opus_defines.h", "vendor/include/opus_multistream.h", "vendor/include/opus_projection.h",
                       "vendor/include/opusfile.h", "tools/opus_shim.h"];
    for header: headers {
        text, ok := read_entire_file(header);
        if !ok die("cannot read %", header);
        n := 0;
        while n < text.count {
            if !is_identifier_start(text[n]) || (n > 0 && is_identifier_char(text[n - 1])) { n += 1; continue; }
            start := n;
            while n < text.count && is_identifier_char(text[n]) n += 1;
            word := slice(text, start, n - start);
            after := n;
            while after < text.count && (text[after] == #char " " || text[after] == #char "\n") after += 1;
            if after < text.count && text[after] == #char "(" && (begins_with(word, "opus_") || begins_with(word, "op_") || begins_with(word, "opustags_"))
                if !array_find(declared, word) array_add(*declared, word);
        }
    }
    defined := defined_globals(objects);
    api: [..] string;
    for declared if array_find(defined, it) array_add(*api, it);
    if api.count < 100 die("only % public functions found", api.count);
    return api;
}

is_identifier_start :: (c: u8) -> bool { return is_alpha(c) || c == #char "_"; }
is_identifier_char :: (c: u8) -> bool { return is_alnum(c) || c == #char "_"; }

// Global names the objects define, without macOS's leading underscore.
defined_globals :: (objects: [] string) -> [] string {
    names: [..] string;
    for objects {
        result, out, err := run_command(option_or("nm", "nm"), "-g", "--defined-only", it, capture_and_return_output = true);
        if result.type != .EXITED || result.exit_code != 0 die("nm % failed: %", it, err);
        for line: split(out, "\n") {
            fields := split(trim(line), " ");
            if fields.count < 3 continue;
            name := fields[fields.count - 1];
            #if OS == .MACOS if begins_with(name, "_") name = slice(name, 1, name.count - 1);
            array_add(*names, name);
        }
    }
    return names;
}

merge_linux :: (objects: [] string, keep: string, merged: string, api: [] string, work: string, platform: string) {
    joined := tprint("%/opus-%-all.o", work, platform);
    args: [..] string;
    array_add(*args, option_or("ld", "ld"), "-r", "-o", joined, "--force-group-allocation");
    array_add(*args, ..objects);
    run(..args);
    run(option_or("objcopy", "objcopy"), "--strip-debug", tprint("--keep-global-symbols=%", keep), joined, merged);
    check_exports(merged, api);
}

// Everything not listed becomes local when `ld -r` is given a list.
merge_macos :: (objects: [] string, keep: string, merged: string) {
    args: [..] string;
    array_add(*args, "ld", "-r", "-o", merged, "-exported_symbols_list", keep);
    array_add(*args, ..objects);
    run(..args);
}

// Fails unless the object defines exactly the public names, and needs nothing but libc and libm.
check_exports :: (path: string, api: [] string) {
    tool := option_or("nm", "nm");
    result, out, err := run_command(tool, "-g", path, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("% failed: %", tool, err);
    exported := 0;
    undefined: [..] string;
    for line: split(out, "\n") {
        fields: [..] string;
        for split(line, " ") if it.count array_add(*fields, it);
        if fields.count < 2 continue;
        name := fields[fields.count - 1];
        if fields.count >= 3 {
            if !array_find(api, name) die("% is still global in %", name, path);
            exported += 1;
        } else {
            array_add(*undefined, name);
        }
    }
    if exported != api.count die("% public names, but % global definitions", api.count, exported);
    print("exports exactly the % public symbols; needs from the system: %\n", exported, join(..undefined, " "));
}
