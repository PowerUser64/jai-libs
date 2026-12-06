// Builds the prebuilt archive for the host and writes it to chromaprint/lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// This replaces Chromaprint's CMake build: the sources are named here and compiled with `compile_c`, so nothing but a
// C and C++ compiler is needed. No CMake, FFmpeg, FFTW or Accelerate.
//   Linux    cc (with C++ support), ld, objcopy, nm, ar.
//   macOS    Xcode Command Line Tools.
//   Windows  A Visual Studio prompt (cl, lib).
//
// The FFT is the KissFFT bundled in Chromaprint's source, on every platform, and resampling is Chromaprint's bundled
// copy of FFmpeg's resampler. That copy is what makes the archive LGPL 2.1: see the README.
//
// On Linux and macOS, everything is merged into one relocatable object in which only the C API stays global. The C++
// runtime parts, in tools/chromaprint_shim.cpp on Linux, are then invisible to the rest of the program. COFF has no
// such step, so on Windows the archive is plain objects over the /MD CRT. So that those can't clash either, KissFFT's
// and the resampler's names are changed at compile time on every platform: other libraries contain both.
//
// To cross-build for Linux, put a `cc` and `ar` for the target first on PATH, name the target and its other tools:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64 ld=ld.lld objcopy=llvm-objcopy nm=llvm-nm
#load "../../tools/build_common.jai";

VERSION :: "1.6.2";
URL :: "https://github.com/acoustid/chromaprint/releases/download/v1.6.2/chromaprint-1.6.2.tar.gz";
SHA256 :: "d54ada62c16b2db396d3251ec54fc7a58909c163131a1cfcf7fa6407dbc14360";

// src/CMakeLists.txt's list, less fingerprint_matcher.cpp: the C API never reaches it, and it needs <iostream>.
CPP_SOURCES :: string.[
    "audio_processor.cpp", "chroma.cpp", "chroma_resampler.cpp", "chroma_filter.cpp", "spectrum.cpp", "fft.cpp",
    "fingerprinter.cpp", "image_builder.cpp", "simhash.cpp", "silence_remover.cpp", "fingerprint_calculator.cpp",
    "fingerprint_compressor.cpp", "fingerprint_decompressor.cpp", "fingerprinter_configuration.cpp",
    "utils/base64.cpp", "chromaprint.cpp", "fft_lib_kissfft.cpp",
];

C_SOURCES :: string.["avresample/resample2.c", "3rdparty/kissfft/kiss_fft.c", "3rdparty/kissfft/kiss_fftr.c"];

// Every global name KissFFT and the resampler define.
RENAMED :: string.[
    "kiss_fft", "kiss_fft_alloc", "kiss_fft_cleanup", "kiss_fft_next_fast_size", "kiss_fft_stride",
    "kiss_fftr", "kiss_fftr_alloc", "kiss_fftri",
    "av_resample", "av_resample_close", "av_resample_compensate", "av_resample_init",
];

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);

    platform := host_platform();
    if option("target") platform = option("target");
    windows := begins_with(platform, "windows");
    macos := begins_with(platform, "macos");

    output := tprint("chromaprint/lib/%/%", platform, ifx windows then "chromaprint.lib" else "libchromaprint.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    work := ".build";
    source := tprint("%/chromaprint-%", work, VERSION);
    fetch_and_unpack(URL, SHA256, tprint("%/chromaprint-%.tar.gz", work, VERSION), work);
    make_directory_if_it_does_not_exist("vendor/include", recursive = true);
    copy_file(tprint("%/src/chromaprint.h", source), "vendor/include/chromaprint.h");

    // What cmake would put in config.h. Chromaprint only reads it under HAVE_CONFIG_H, which stays off.
    d := ifx windows then "/D" else "-D";
    flags: [..] string;
    for string.["NDEBUG", "USE_KISSFFT=1", "USE_INTERNAL_AVRESAMPLE=1", "HAVE_ROUND=1", "HAVE_LRINTF=1", "CHROMAPRINT_NODLL",
                "_USE_MATH_DEFINES", "__STDC_LIMIT_MACROS", "__STDC_CONSTANT_MACROS"]
        array_add(*flags, tprint("%1%2", d, it));
    for RENAMED array_add(*flags, tprint("%1%2=chromaprint_private_%2", d, it));
    i := ifx windows then "/I" else "-I";
    array_add(*flags, tprint("%1%2/src", i, source));
    array_add(*flags, tprint("%1%2/src/avresample", i, source));
    array_add(*flags, tprint("%1%2/src/3rdparty/kissfft", i, source));
    // Compilers may otherwise fuse float multiplies and adds where the CPU allows it, so that arm64 rounds differently.
    if windows array_add(*flags, "/fp:precise");
    else array_add(*flags, "-ffp-contract=off");

    cpp_flags: [..] string;
    array_add(*cpp_flags, ..flags);
    if windows {
        for string.["/std:c++14", "/EHs-c-", "/GR-", "/D_HAS_EXCEPTIONS=0", "/DNOMINMAX"] array_add(*cpp_flags, it);
    } else {
        for string.["-std=c++14", "-fno-exceptions", "-fno-rtti", "-fno-threadsafe-statics", "-U_GLIBCXX_ASSERTIONS"]
            array_add(*cpp_flags, it);
        if !macos && compiler_is_gcc() array_add(*cpp_flags, "-fno-gnu-unique"); // See tools/chromaprint_shim.cpp.
    }

    cpp: [..] string;
    for CPP_SOURCES array_add(*cpp, tprint("%/src/%", source, it));
    if !windows && !macos array_add(*cpp, "tools/chromaprint_shim.cpp");

    c: [..] string;
    for C_SOURCES array_add(*c, tprint("%/src/%", source, it));

    objects_dir := tprint("%/obj-%", work, platform);
    objects: [..] string;
    array_add(*objects, ..compile_c(cpp, objects_dir, cpp_flags));
    array_add(*objects, ..compile_c(c, objects_dir, flags));

    if windows {
        archive_objects(objects, output);
    } else {
        api := public_symbols("vendor/include/chromaprint.h");
        keep := tprint("%/keep-%.txt", work, platform);
        builder: String_Builder;
        for api print_to_builder(*builder, "%\n", ifx macos then tprint("_%", it) else it);
        write_entire_file(keep, builder_to_string(*builder));
        print("% public symbols\n", api.count);
        merged := tprint("%/chromaprint-%.o", work, platform);
        if macos merge_macos(objects, keep, merged);
        else merge_linux(objects, keep, merged, api, work, platform);
        archive_objects(.[merged], output);
    }

    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}

compiler_is_gcc :: () -> bool {
    result, out := run_command("cc", "--version", capture_and_return_output = true);
    return result.type == .EXITED && result.exit_code == 0 && !contains(out, "clang");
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

// Every function chromaprint.h declares: the lines starting `CHROMAPRINT_API`.
public_symbols :: (header: string) -> [] string {
    text, ok := read_entire_file(header);
    if !ok die("cannot read %", header);
    names: [..] string;
    for line: split(text, "\n") {
        if !begins_with(line, "CHROMAPRINT_API ") continue;
        end := find_index_from_left(line, "(");
        if end < 0 die("unexpected line in %: %", header, line);
        begin := end;
        while begin > 0 && line[begin - 1] != #char " " && line[begin - 1] != #char "*" begin -= 1;
        array_add(*names, slice(line, begin, end - begin));
    }
    if names.count < 20 die("only found % functions in %", names.count, header);
    return names;
}

merge_linux :: (objects: [] string, keep: string, merged: string, api: [] string, work: string, platform: string) {
    // COMDAT groups must be resolved now: left in place they keep their signature's name, and a later link could
    // discard our private copy in favor of someone else's.
    joined := tprint("%/chromaprint-%-all.o", work, platform);
    args: [..] string;
    array_add(*args, option_or("ld", "ld"), "-r", "-o", joined, "--force-group-allocation");
    array_add(*args, ..objects);
    run(..args);
    run(option_or("objcopy", "objcopy"), "--strip-debug", tprint("--keep-global-symbols=%", keep), joined, merged);
    check_exports(merged, api);
}

// Everything not listed becomes local when `ld -r` is given a list. If this linker refuses, a plain merge still works:
// the renamed KissFFT and resampler can't clash, and the C++ templates are weak.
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

// Fails unless the object defines exactly the public names and needs nothing from a C++ runtime.
check_exports :: (path: string, api: [] string) {
    tool := option_or("nm", "nm");
    result, out, err := run_command(tool, "-g", path, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("% failed: %", tool, err);
    exported := 0;
    for line: split(out, "\n") {
        fields: [..] string;
        for split(line, " ") if it.count array_add(*fields, it);
        if fields.count < 2 continue;
        name := fields[fields.count - 1];
        if fields.count >= 3 {
            if !array_find(api, name) die("% is still global in %", name, path);
            exported += 1;
        } else if begins_with(name, "_Z") || begins_with(name, "__cxa_") || begins_with(name, "__gxx") || begins_with(name, "_Unwind") {
            die("% still needs % from a C++ runtime", path, name);
        }
    }
    if exported != api.count die("% public names, but % global definitions", api.count, exported);
    print("exports exactly the % public symbols; no C++ runtime needed\n", exported);
}
