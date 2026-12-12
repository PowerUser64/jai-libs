// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// miniaudio is one C file. It's compiled once, with tools/shim/jai_miniaudio.c, which includes it with MA_API defined
// as static, so the archive is a single object whose only global symbols are the shim's jma_ procedures.
//   Linux    cc, ar. No audio headers: miniaudio loads PulseAudio, ALSA or JACK with dlopen when a context opens.
//   macOS    Xcode Command Line Tools. Core Audio is linked rather than loaded at run time (MA_NO_RUNTIME_LINKING),
//            which Apple's notarization prefers; the frameworks are part of the OS.
//   Windows  A Visual Studio prompt (cl, lib). WASAPI, DirectSound and WinMM, loaded at run time by miniaudio itself.
//
// For a Linux archive that loads on older systems, put a `cc` first on PATH that targets an old glibc, such as a
// wrapper around `zig cc -target x86_64-linux-gnu.2.28`; CI builds on its oldest runners for the same reason. To
// cross-build for Linux, put a `cc` and `ar` for the target first on PATH and name the target:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64
//
// It's a changed copy of miniaudio.h that is compiled: header_changes.jai has the changes and why.
#load "../../../tools/build_common.jai";
#load "header_changes.jai";

VERSION :: "0.11.26";
URL     :: "https://github.com/mackron/miniaudio/archive/refs/tags/0.11.26.tar.gz";
SHA256  :: "838ba55a21c9142adf7b76bdc4351e5cd8b7ae128f46b25ec25f94ae9969c600";

// What's left out: the engine, node graph and resource manager (high-level playback; use bindings/soloud for that),
// encoding (write WAV with the stdlib), and waveform and noise generation. Decoding stays, for FLAC and MP3, which
// the stdlib doesn't read.
FEATURES :: string.["MA_NO_ENCODING", "MA_NO_GENERATION", "MA_NO_ENGINE", "MA_NO_NODE_GRAPH", "MA_NO_RESOURCE_MANAGER"];

main :: () {
    set_working_directory(tprint("%..", #filepath));

    platform := host_platform();
    for get_command_line_arguments() if begins_with(it, "target=") platform = slice(it, 7, it.count - 7);
    windows := begins_with(platform, "windows");
    macos := begins_with(platform, "macos");

    output := tprint("lib/%/%", platform, ifx windows then "miniaudio.lib" else "libminiaudio.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    work := ".build";
    source := tprint("%/miniaudio-%", work, VERSION);
    fetch_and_unpack(URL, SHA256, tprint("%/miniaudio-%.tar.gz", work, VERSION), work);

    // The license, and the shim's header for the generator. miniaudio.h itself, 4 MB with its implementation, stays in
    // .build: the shim is all that's bound.
    make_directory_if_it_does_not_exist("vendor/include", recursive = true);
    copy_file(tprint("%/LICENSE", source), "vendor/LICENSE-miniaudio");
    copy_file("tools/shim/jai_miniaudio.h", "vendor/include/jai_miniaudio.h");

    changed := tprint("%/changed", work);
    make_directory_if_it_does_not_exist(changed, recursive = true);
    header, header_ok := read_entire_file(tprint("%/miniaudio.h", source));
    if !header_ok die("cannot read miniaudio.h");
    if !write_entire_file(tprint("%/miniaudio.h", changed), change_header(header)) die("cannot write the changed miniaudio.h");

    flags: [..] string;
    if windows {
        array_add(*flags, tprint("/I%", changed), "/Itools/shim", "/DNDEBUG", "/D_CRT_SECURE_NO_WARNINGS");
        for FEATURES array_add(*flags, tprint("/D%", it));
    } else {
        array_add(*flags, tprint("-I%", changed), "-Itools/shim", "-DNDEBUG", "-g0");
        for FEATURES array_add(*flags, tprint("-D%", it));
        if macos array_add(*flags, "-DMA_NO_RUNTIME_LINKING");
    }
    objects := compile_c(.["tools/shim/jai_miniaudio.c"], tprint("%/obj-%", work, platform), flags);
    archive_objects(objects, output);

    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}
