// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// This replaces soxr's CMake build: the sources are named here, soxr-config.h is written here for each platform, and
// everything is compiled with `compile_c`. Nothing but a C compiler is needed:
//   Linux    cc, ld, objcopy, nm, ar.
//   macOS    Xcode Command Line Tools.
//   Windows  A Visual Studio prompt (cl, lib).
//
// What is built, on every platform:
//   - No OpenMP, so there's no runtime to link; soxr's `#pragma omp` lines are ignored and it runs on the calling thread.
//   - The bundled PFFFT for the SIMD engines and soxr's own fft4g for the scalar ones. No FFmpeg (AVFFT).
//   - The variable-rate engine (vr32), and the constant-rate engines below. No libsamplerate-style API (soxr-lsr).
//   - No developer trace, so soxr never reads SOXR_TRACE or writes to stderr.
//
// SIMD, per CPU:
//   x64     cr32 and cr32s (SSE, always present on x64), cr64 and cr64s (AVX). soxr picks cr64s at run time only when
//           CPUID says the CPU and OS support AVX, so the archive still runs on CPUs without it. Only the three
//           cr64s files are compiled with -mavx (/arch:AVX).
//   arm64   cr32s using NEON, and the scalar cr64. Upstream's NEON code tests for `__arm__`, which only 32-bit ARM
//           defines, so it would build no SIMD at all on arm64. Its intrinsics all exist on AArch64, so this script
//           compiles a copy of the sources in which those tests also accept `__aarch64__`. soxr has no double-precision
//           NEON code, so the 28- and 32-bit recipes use the scalar cr64 here.
//
// Symbols: PFFFT's functions are all static in soxr's copy, and upstream's aliases.h already gives every other internal
// name a `_soxr_` prefix, so nothing in the objects can meet another library's PFFFT or FFT. On Linux and macOS the
// objects are still merged into one relocatable object in which only the soxr_* API stays global; COFF has no such
// step, so the Windows archive is plain objects, with those `_soxr_` names global.
//
// To cross-build for Linux, put a `cc` and `ar` for the target first on PATH, name the target and its other tools:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64 ld=ld.lld objcopy=llvm-objcopy nm=llvm-nm
#load "../../../tools/build_common.jai";

VERSION :: "0.1.3";
// GitHub's mirror of the 0.1.3 tag: the tag object is the same as in upstream's git at git.code.sf.net/p/soxr/code
// (6e80f8b5, commit 945b592b), and its files are identical. SourceForge only offers this release as .tar.xz.
URL :: "https://github.com/chirlu/soxr/archive/refs/tags/0.1.3.tar.gz";
SHA256 :: "db6ca1b1e8405c6ef92f8294fc123d910abf0a114003b3f0f13fa57a95fd62d0";

// src/CMakeLists.txt's list for these options.
COMMON_SOURCES :: string.["soxr.c", "data-io.c", "dbesi0.c", "filter.c", "fft4g64.c", "cr.c", "cr64.c", "vr32.c"];
X64_SCALAR32 :: string.["cr32.c", "fft4g32.c"];
SIMD32_SOURCES :: string.["cr32s.c", "pffft32s.c", "util32s.c"];
SIMD64_SOURCES :: string.["cr64s.c", "pffft64s.c", "util64s.c"];

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);

    platform := host_platform();
    if option("target") platform = option("target");
    windows := begins_with(platform, "windows");
    macos := begins_with(platform, "macos");
    arm64 := ends_with(platform, "arm64");

    output := tprint("lib/%/%", platform, ifx windows then "soxr.lib" else "libsoxr.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    work := ".build";
    upstream := tprint("%/soxr-%", work, VERSION);
    fetch_and_unpack(URL, SHA256, tprint("%/soxr-%.tar.gz", work, VERSION), work);
    make_directory_if_it_does_not_exist("vendor/include", recursive = true);
    copy_file(tprint("%/src/soxr.h", upstream), "vendor/include/soxr.h");
    make_directory_if_it_does_not_exist("vendor/licenses", recursive = true);
    copy_file(tprint("%/LICENCE", upstream), "vendor/licenses/soxr-LICENCE");
    copy_file(tprint("%/COPYING.LGPL", upstream), "vendor/licenses/LGPL-2.1.txt");
    write_pffft_license(tprint("%/src/pffft.c", upstream), "vendor/licenses/pffft-LICENSE");
    write_ooura_notice(upstream, "vendor/licenses/ooura-NOTICE");

    // A copy of src/ for this platform, patched for NEON on arm64 (see the top of this file).
    source := tprint("%/src-%", work, platform);
    copy_sources(tprint("%/src", upstream), source, arm64);

    // What cmake would write to soxr-config.h.
    config_dir := tprint("%/config-%", work, platform);
    make_directory_if_it_does_not_exist(config_dir, recursive = true);
    write_entire_file(tprint("%/soxr-config.h", config_dir), config_header(arm64));

    d := ifx windows then "/D" else "-D";
    i := ifx windows then "/I" else "-I";
    flags: [..] string;
    for string.["SOXR_LIB", "NDEBUG"] array_add(*flags, tprint("%1%2", d, it));
    array_add(*flags, tprint("%1%2", i, config_dir));
    array_add(*flags, tprint("%1%2", i, source));
    if windows {
        for string.["/D_USE_MATH_DEFINES", "/D_CRT_SECURE_NO_WARNINGS", "/W1"] array_add(*flags, it);
    } else {
        // As upstream: gnu89 lets the compiler use its own sinf and cosf.
        for string.["-std=gnu89", "-w"] array_add(*flags, it);
    }

    simd64_flags: [..] string;
    array_add(*simd64_flags, ..flags);
    array_add(*simd64_flags, ifx windows then "/arch:AVX" else "-mavx");

    sources :: (names: [] string, dir: string) -> [] string {
        result: [..] string;
        for names array_add(*result, tprint("%/%", dir, it));
        return result;
    }

    objects_dir := tprint("%/obj-%", work, platform);
    objects: [..] string;
    array_add(*objects, ..compile_c(sources(COMMON_SOURCES, source), objects_dir, flags));
    array_add(*objects, ..compile_c(sources(SIMD32_SOURCES, source), objects_dir, flags));
    if !arm64 {
        array_add(*objects, ..compile_c(sources(X64_SCALAR32, source), objects_dir, flags));
        array_add(*objects, ..compile_c(sources(SIMD64_SOURCES, source), objects_dir, simd64_flags));
    }

    if windows {
        archive_objects(objects, output);
    } else {
        api := public_symbols("vendor/include/soxr.h");
        keep := tprint("%/keep-%.txt", work, platform);
        builder: String_Builder;
        for api print_to_builder(*builder, "%\n", ifx macos then tprint("_%", it) else it);
        write_entire_file(keep, builder_to_string(*builder));
        print("% public symbols\n", api.count);
        merged := tprint("%/soxr-%.o", work, platform);
        if macos merge_macos(objects, keep, merged);
        else merge_linux(objects, keep, merged, api, work, platform);
        archive_objects(.[merged], output);
    }

    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}

config_header :: (arm64: bool) -> string {
    // On arm64 the SIMD engine is the only 32-bit constant-rate one: with cr32 present too, soxr would ask the CPU
    // for SIMD by a test that only knows x86, and fall back to cr32.
    values := string.[
        "AVCODEC_FOUND", "0", "AVUTIL_FOUND", "0", "WITH_PFFFT", "1",
        "HAVE_FENV_H", "1", "HAVE_STDBOOL_H", "1", "HAVE_STDINT_H", "1", "HAVE_LRINT", "1", "HAVE_BIGENDIAN", "0",
        "WITH_CR32", ifx arm64 then "0" else "1",
        "WITH_CR32S", "1",
        "WITH_CR64", "1",
        "WITH_CR64S", ifx arm64 then "0" else "1",
        "WITH_VR32", "1",
        "WITH_HI_PREC_CLOCK", "1", "WITH_FLOAT_STD_PREC_CLOCK", "0", "WITH_DEV_TRACE", "0",
    ];
    builder: String_Builder;
    append(*builder, "/* Written by bindings/soxr/tools/build_libs.jai in place of CMake's. */\n");
    append(*builder, "#if !defined soxr_config_included\n#define soxr_config_included\n");
    for k: 0..values.count / 2 - 1 print_to_builder(*builder, "#define % %\n", values[k * 2], values[k * 2 + 1]);
    append(*builder, "#endif\n");
    return builder_to_string(*builder);
}

// Copies every file of upstream's src/ into `dest`. For arm64, the tests for 32-bit ARM also accept AArch64.
copy_sources :: (from: string, dest: string, arm64: bool) {
    make_directory_if_it_does_not_exist(dest, recursive = true);
    files := file_list(from);
    if files.count < 50 die("only % files in %", files.count, from);
    patched := 0;
    for files {
        text, ok := read_entire_file(it);
        if !ok die("cannot read %", it);
        if arm64 {
            before := text;
            text = replace(text, "defined __arm__", "(defined __arm__ || defined __aarch64__)");
            text = replace(text, "defined(__arm__)", "(defined(__arm__) || defined(__aarch64__))");
            text = replace(text, "#ifdef __arm__", "#if defined __arm__ || defined __aarch64__");
            if text != before {
                patched += 1;
                text = join("/* Changed by jai-libs, 2026-12-05: the tests for __arm__ also accept __aarch64__. */\n", text);
            }
        }
        write_entire_file(tprint("%/%", dest, path_filename(it)), text);
    }
    // dev32s.h, cr-core.c, pffft.c and pffft-wrap.c.
    if arm64 && patched != 4 die("expected to patch 4 files for NEON on arm64, patched %", patched);
}

// pffft.c's licence, which it carries in its opening comment.
write_pffft_license :: (pffft: string, dest: string) {
    text, ok := read_entire_file(pffft);
    if !ok die("cannot read %", pffft);
    end := find_index_from_left(text, "*/\n\n/*\n");
    start := find_index_from_left(text, "/* Copyright (c) 2013  Julien Pommier");
    if start < 0 || end < 0 die("pffft.c's licence isn't where it was");
    // The licence runs to the end of the second comment.
    second_end := find_index_from_left(text, "*/", start);
    if second_end < 0 die("pffft.c's licence has no end");
    write_entire_file(dest, tprint("From src/pffft.c in soxr %:\n\n%*/\n", VERSION, slice(text, start, second_end - start)));
}

// Takuya Ooura's permissive notices, from the two files soxr took from him: its scalar FFT and Bessel function.
write_ooura_notice :: (upstream: string, dest: string) {
    builder: String_Builder;
    print_to_builder(*builder, "Notices from soxr % files written by Takuya Ooura:\n", VERSION);
    for string.["fft4g.c", "dbesi0.c"] {
        text, ok := read_entire_file(tprint("%/src/%", upstream, it));
        if !ok die("cannot read %", it);
        end := find_index_from_left(text, "Package home:");
        if !begins_with(text, "/*") || end < 0 die("% doesn't start with Ooura's notice", it);
        line_end := find_index_from_left(text, "\n", end);
        print_to_builder(*builder, "\nsrc/%:\n%\n", it, slice(text, 0, line_end));
    }
    write_entire_file(dest, builder_to_string(*builder));
}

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

// Every function soxr.h declares: the lines starting `SOXR `, whose name is the word before `(`.
public_symbols :: (header: string) -> [] string {
    text, ok := read_entire_file(header);
    if !ok die("cannot read %", header);
    names: [..] string;
    for line: split(text, "\n") {
        if !begins_with(line, "SOXR ") continue;
        end := find_index_from_left(line, "(");
        if end < 0 die("unexpected line in %: %", header, line);
        while end > 0 && line[end - 1] == #char " " end -= 1;
        begin := end;
        while begin > 0 && line[begin - 1] != #char " " && line[begin - 1] != #char "*" begin -= 1;
        array_add(*names, slice(line, begin, end - begin));
    }
    if names.count < 15 die("only found % functions in %", names.count, header);
    return names;
}

merge_linux :: (objects: [] string, keep: string, merged: string, api: [] string, work: string, platform: string) {
    joined := tprint("%/soxr-%-all.o", work, platform);
    args: [..] string;
    array_add(*args, option_or("ld", "ld"), "-r", "-o", joined, "--force-group-allocation");
    array_add(*args, ..objects);
    run(..args);
    run(option_or("objcopy", "objcopy"), "--strip-debug", tprint("--keep-global-symbols=%", keep), joined, merged);
    check_exports(merged, api);
}

// Everything not listed becomes local when `ld -r` is given a list. If this linker refuses, a plain merge still works,
// since soxr's internal names all start with `_soxr_`.
merge_macos :: (objects: [] string, keep: string, merged: string) {
    args: [..] string;
    array_add(*args, "ld", "-r", "-o", merged, "-exported_symbols_list", keep);
    array_add(*args, ..objects);
    if run(..args, may_fail = true) == 0 return;
    print("warning: ld -r with an export list failed, so internal symbols stay global\n");
    args.count = 0;
    array_add(*args, "ld", "-r", "-o", merged);
    array_add(*args, ..objects);
    run(..args);
}

// Fails unless the object defines exactly the public names.
check_exports :: (path: string, api: [] string) {
    tool := option_or("nm", "nm");
    result, out, err := run_command(tool, "-g", "--defined-only", path, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("% failed: %", tool, err);
    exported := 0;
    for line: split(out, "\n") {
        fields: [..] string;
        for split(line, " ") if it.count array_add(*fields, it);
        if fields.count < 3 continue;
        name := fields[fields.count - 1];
        if !array_find(api, name) die("% is still global in %", name, path);
        exported += 1;
    }
    if exported != api.count die("% public names, but % global definitions", api.count, exported);
    print("exports exactly the % public symbols\n", exported);
}
