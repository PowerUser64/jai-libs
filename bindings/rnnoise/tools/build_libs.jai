// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// This replaces RNNoise's autotools build: the sources are Makefile.am's list, named here and compiled with
// `compile_c`, so nothing but a C compiler is needed.
//   Linux    cc, ld, objcopy, nm, ar.
//   macOS    Xcode Command Line Tools.
//   Windows  A Visual Studio prompt (cl, lib).
//
// The model. Since 0.2, RNNoise's git repository holds no weights: autogen.sh runs download_model.sh, which fetches
// https://media.xiph.org/rnnoise/models/rnnoise_data-<model_version>.tar.gz. The release tarball pinned below is what
// upstream's `make dist` made after that step, so it already holds the model, `src/rnnoise_data.c` and `.h`, for
// model_version 0b50c45: the same file as in rnnoise_data-0b50c45.tar.gz (SHA-256 MODEL_SHA256 below), less the float
// copies of the int8 layers that configure's default (`DISABLE_DEBUG_FLOAT`) leaves out anyway. Nothing else is
// downloaded, and this script checks the tarball's SHA-256.
//
// What is built, as upstream's configure does by default, plus its x86 run-time dispatch:
//   x64     `--enable-x86-rtcd`, which the README recommends: the network runs on AVX2 (with FMA), SSE4.1 or plain
//           SSE2 code, chosen by CPUID when a denoiser is made. Only nnet_avx2.c gets -mavx -mfma -mavx2 (/arch:AVX2)
//           and only nnet_sse4_1.c -msse4.1, as upstream builds them, so the archive runs on any x64 CPU.
//   arm64   NEON, which RNNoise uses whenever the compiler targets it (src/vec_neon.h). No dispatch is needed.
//   MSVC    defines none of GCC's `__SSE2__`-style macros, which RNNoise tests, so they are defined here: `__SSE__` and
//           `__SSE2__` everywhere (true of every x64 CPU, and what GCC and Clang define), `__SSE4_1__` for
//           nnet_sse4_1.c, and `__FMA__` for nnet_avx2.c, which /arch:AVX2 lets the compiler use. Without `__FMA__`,
//           src/vec_avx.h emulates the fused multiply-add with a multiply and an add, rounding differently from the
//           GCC and Clang builds.
// Floating-point contraction is off everywhere (-ffp-contract=off, /fp:precise): otherwise the compiler may fuse a
// multiply and an add where the CPU allows it, and the output differs between compilers. The oracle in tools/oracle.jai
// builds upstream's demo the same way, and the tests check that the output matches it bit for bit.
//
// One file upstream forgot: src/vec_neon.h, which arm64 builds use, includes "os_support.h", which isn't in the
// release (or in RNNoise's git: it's Opus's). tools/include/os_support.h supplies the one macro it needs, OPUS_CLEAR.
//
// One change to upstream: `rnnoise_model_from_buffer` leaves the model's `file` field unset, and `rnnoise_model_free`
// then passes that garbage to fclose. A copy of src/denoise.c with `model->file = NULL;` added is compiled instead.
//
// Symbols: RNNoise's own internal names mostly start with `rnn_`, but not all, so every global name besides the API is
// renamed to `rnnoise_private_<name>` at compile time, on every platform. On Linux and macOS the objects are then
// merged into one relocatable object in which only the API (rnnoise.h and vendor/include/rnnoise_jai.h) stays global;
// COFF has no such step, so the Windows archive is plain objects with the renamed names global.
//
// To cross-build for Linux, put a `cc` and `ar` for the target first on PATH, name the target and its other tools:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64 ld=ld.lld objcopy=llvm-objcopy nm=llvm-nm
#load "../../../tools/build_common.jai";

VERSION :: "0.2";
URL :: "https://github.com/xiph/rnnoise/releases/download/v0.2/rnnoise-0.2.tar.gz";
SHA256 :: "90fce4b00b9ff24c08dbfe31b82ffd43bae383d85c5535676d28b0a2b11c0d37";
// Not downloaded: recorded so the model's origin can be checked. See the top of this file.
MODEL_VERSION :: "0b50c45";
MODEL_URL :: "https://media.xiph.org/rnnoise/models/rnnoise_data-0b50c45.tar.gz";
MODEL_SHA256 :: "4ac81c5c0884ec4bd5907026aaae16209b7b76cd9d7f71af582094a2f98f4b43";

// Makefile.am's RNNOISE_SOURCES, with src/denoise.c patched (see above).
SOURCES :: string.[
    "rnn.c", "pitch.c", "kiss_fft.c", "celt_lpc.c", "nnet.c", "nnet_default.c", "parse_lpcnet_weights.c",
    "rnnoise_data.c", "rnnoise_tables.c",
];

X86_RTCD :: string.["x86/x86_dnn_map.c", "x86/x86cpu.c"];

// Every global name the objects define besides the API: `nm -g --defined-only` on a Linux x64 build.
PRIVATE :: string.[
    "compute_rnn", "eband20ms", "init_rnnoise", "rnnoise_arrays",
    "rnn_autocorr", "rnn_biquad", "rnn_compute_frame_features", "rnn_frame_analysis",
    "rnn_compute_activation_avx2", "rnn_compute_activation_c", "rnn_compute_activation_sse4_1", "RNN_COMPUTE_ACTIVATION_IMPL",
    "rnn_compute_conv2d_avx2", "rnn_compute_conv2d_c", "rnn_compute_conv2d_sse4_1", "RNN_COMPUTE_CONV2D_IMPL",
    "rnn_compute_linear_avx2", "rnn_compute_linear_c", "rnn_compute_linear_sse4_1", "RNN_COMPUTE_LINEAR_IMPL",
    "rnn_compute_generic_conv1d", "rnn_compute_generic_dense", "rnn_compute_generic_gru", "rnn_compute_glu",
    "rnn_conv2d_init", "rnn_linear_init", "rnn_parse_weights", "rnn_dct_table", "rnn_half_window",
    "rnn_fft_alloc", "rnn_fft_alloc_arch_c", "rnn_fft_alloc_twiddles", "rnn_fft_c", "rnn_fft_free", "rnn_fft_free_arch_c",
    "rnn_fft_impl", "rnn_ifft_c", "rnn_kfft", "rnn_lpc",
    "rnn_pitch_downsample", "rnn_pitch_filter", "rnn_pitch_search", "rnn_pitch_xcorr", "rnn_remove_doubling",
    "rnn_select_arch",
];

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);

    platform := host_platform();
    if option("target") platform = option("target");
    windows := begins_with(platform, "windows");
    macos := begins_with(platform, "macos");
    x64 := ends_with(platform, "x64");

    output := tprint("lib/%/%", platform, ifx windows then "rnnoise.lib" else "librnnoise.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    work := ".build";
    upstream := tprint("%/rnnoise-%", work, VERSION);
    fetch_and_unpack(URL, SHA256, tprint("%/rnnoise-%.tar.gz", work, VERSION), work);
    make_directory_if_it_does_not_exist("vendor/include", recursive = true);
    copy_file(tprint("%/include/rnnoise.h", upstream), "vendor/include/rnnoise.h");
    make_directory_if_it_does_not_exist("vendor/licenses", recursive = true);
    copy_file(tprint("%/COPYING", upstream), "vendor/licenses/rnnoise-COPYING");

    patched := tprint("%/patched-%", work, platform);
    make_directory_if_it_does_not_exist(patched, recursive = true);
    write_entire_file(tprint("%/denoise.c", patched), patch_denoise(tprint("%/src/denoise.c", upstream)));

    d := ifx windows then "/D" else "-D";
    i := ifx windows then "/I" else "-I";
    flags: [..] string;
    // DISABLE_DEBUG_FLOAT is configure's default. RNNOISE_BUILD as Makefile.am has it, for rnnoise.h's export macro.
    for string.["DISABLE_DEBUG_FLOAT=1", "RNNOISE_BUILD"] array_add(*flags, tprint("%1%2", d, it));
    if x64 {
        array_add(*flags, tprint("%RNN_ENABLE_X86_RTCD=1", d));
        if !windows array_add(*flags, "-DCPU_INFO_BY_ASM=1"); // as configure does with --enable-x86-rtcd
    }
    for PRIVATE array_add(*flags, tprint("%1%2=rnnoise_private_%2", d, it));
    array_add(*flags, tprint("%1%2/include", i, upstream));
    array_add(*flags, tprint("%1tools/include", i)); // the missing os_support.h: see the top of this file
    array_add(*flags, tprint("%1%2/src", i, upstream));
    if windows {
        for string.["/D__SSE__", "/D__SSE2__", "/D_USE_MATH_DEFINES", "/D_CRT_SECURE_NO_WARNINGS", "/fp:precise", "/W1"]
            array_add(*flags, it);
    } else {
        for string.["-ffp-contract=off", "-w"] array_add(*flags, it);
    }

    with :: (base: [] string, more: ..string) -> [] string {
        result: [..] string;
        array_add(*result, ..base);
        array_add(*result, ..more);
        return result;
    }

    sources: [..] string;
    for SOURCES array_add(*sources, tprint("%/src/%", upstream, it));
    array_add(*sources, tprint("%/denoise.c", patched));
    array_add(*sources, "tools/rnnoise_jai.c");
    if x64 for X86_RTCD array_add(*sources, tprint("%/src/%", upstream, it));

    objects_dir := tprint("%/obj-%", work, platform);
    objects: [..] string;
    array_add(*objects, ..compile_c(sources, objects_dir, flags));
    if x64 {
        sse4_1 := ifx windows then with(flags, "/D__SSE4_1__") else with(flags, "-msse4.1");
        avx2 := ifx windows then with(flags, "/arch:AVX2", "/D__FMA__") else with(flags, "-mavx", "-mfma", "-mavx2");
        array_add(*objects, ..compile_c(.[tprint("%/src/x86/nnet_sse4_1.c", upstream)], objects_dir, sse4_1));
        array_add(*objects, ..compile_c(.[tprint("%/src/x86/nnet_avx2.c", upstream)], objects_dir, avx2));
    }

    if windows {
        archive_objects(objects, output);
    } else {
        api: [..] string;
        array_add(*api, ..public_symbols("vendor/include/rnnoise.h", "RNNOISE_EXPORT "));
        array_add(*api, ..public_symbols("vendor/include/rnnoise_jai.h", "const char *", "long long ", "unsigned int "));
        if api.count != 13 die("expected 13 public functions, found %: %", api.count, api);
        keep := tprint("%/keep-%.txt", work, platform);
        builder: String_Builder;
        for api print_to_builder(*builder, "%\n", ifx macos then tprint("_%", it) else it);
        write_entire_file(keep, builder_to_string(*builder));
        merged := tprint("%/rnnoise-%.o", work, platform);
        if macos merge_macos(objects, keep, merged);
        else merge_linux(objects, keep, merged, api, work, platform);
        archive_objects(.[merged], output);
    }

    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}

// src/denoise.c with the one fix described at the top.
patch_denoise :: (path: string) -> string {
    text, ok := read_entire_file(path);
    if !ok die("cannot read %", path);
    before :: "  model->blob = NULL;\n  model->const_blob = ptr;\n";
    after :: "  model->blob = NULL;\n  model->file = NULL; /* Added by the Jai binding's build_libs.jai. */\n  model->const_blob = ptr;\n";
    if count_occurrences(text, before) != 1 die("rnnoise_model_from_buffer in % isn't as expected", path);
    return replace(text, before, after);
}

count_occurrences :: (text: string, what: string) -> int {
    n := 0;
    rest := text;
    while true {
        index := find_index_from_left(rest, what);
        if index < 0 return n;
        n += 1;
        rest = slice(rest, index + what.count, rest.count - index - what.count);
    }
    return n;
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

// The functions a header declares: lines starting with one of `prefixes`, whose name is the word before `(`.
public_symbols :: (header: string, prefixes: ..string) -> [] string {
    text, ok := read_entire_file(header);
    if !ok die("cannot read %", header);
    names: [..] string;
    for line: split(text, "\n") {
        matched := false;
        for prefixes if begins_with(line, it) matched = true;
        if !matched continue;
        end := find_index_from_left(line, "(");
        if end < 0 die("unexpected line in %: %", header, line);
        while end > 0 && line[end - 1] == #char " " end -= 1;
        begin := end;
        while begin > 0 && line[begin - 1] != #char " " && line[begin - 1] != #char "*" begin -= 1;
        array_add(*names, slice(line, begin, end - begin));
    }
    return names;
}

merge_linux :: (objects: [] string, keep: string, merged: string, api: [] string, work: string, platform: string) {
    joined := tprint("%/rnnoise-%-all.o", work, platform);
    args: [..] string;
    array_add(*args, option_or("ld", "ld"), "-r", "-o", joined);
    array_add(*args, ..objects);
    run(..args);
    // PRIVATE must name every internal global, since nothing hides them on Windows: check it here, before hiding them.
    for global_definitions(joined) {
        if !array_find(api, it) && !begins_with(it, "rnnoise_private_") die("% is global but not in PRIVATE", it);
    }
    run(option_or("objcopy", "objcopy"), "--strip-debug", tprint("--keep-global-symbols=%", keep), joined, merged);
    check_exports(merged, api);
}

global_definitions :: (path: string) -> [] string {
    tool := option_or("nm", "nm");
    result, out, err := run_command(tool, "-g", "--defined-only", path, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("% failed: %", tool, err);
    names: [..] string;
    for line: split(out, "\n") {
        fields: [..] string;
        for split(line, " ") if it.count array_add(*fields, it);
        if fields.count >= 3 array_add(*names, fields[fields.count - 1]);
    }
    return names;
}

// Everything not listed becomes local when `ld -r` is given a list. If this linker refuses, a plain merge still works,
// since every internal name has been given the `rnnoise_private_` prefix.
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
