// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// libebur128 is one C file, so this replaces its CMake build with one `compile_c` call: nothing but a C compiler is
// needed. Its own copy of BSD's <sys/queue.h> is used on every platform, as Windows has none.
//   Linux    cc, ar.
//   macOS    Xcode Command Line Tools.
//   Windows  A Visual Studio prompt (cl, lib).
//
// To cross-build for Linux, put a `cc` and `ar` for the target first on PATH and name the target:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64
#load "../../../tools/build_common.jai";

VERSION :: "1.2.6";
URL :: "https://github.com/jiixyj/libebur128/archive/refs/tags/v1.2.6.tar.gz";
SHA256 :: "baa7fc293a3d4651e244d8022ad03ab797ca3c2ad8442c43199afe8059faa613";

main :: () {
    set_working_directory(tprint("%..", #filepath));

    platform := host_platform();
    for get_command_line_arguments() if begins_with(it, "target=") platform = slice(it, 7, it.count - 7);
    windows := begins_with(platform, "windows");

    output := tprint("lib/%/%", platform, ifx windows then "ebur128.lib" else "libebur128.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    work := ".build";
    source := tprint("%/libebur128-%", work, VERSION);
    fetch_and_unpack(URL, SHA256, tprint("%/libebur128-%.tar.gz", work, VERSION), work);

    // The pinned header and license texts, kept beside the binding.
    make_directory_if_it_does_not_exist("vendor/include", recursive = true);
    make_directory_if_it_does_not_exist("vendor/licenses", recursive = true);
    copy_file(tprint("%/ebur128/ebur128.h", source), "vendor/include/ebur128.h");
    copy_file(tprint("%/COPYING", source), "vendor/licenses/libebur128-COPYING");
    copy_file(tprint("%/doc/license/queue.txt", source), "vendor/licenses/queue.h-BSD-3-Clause");
    copy_file(tprint("%/doc/license/R128Scan.txt", source), "vendor/licenses/R128Scan.txt");

    flags: [..] string;
    if windows {
        array_add(*flags, "/D_USE_MATH_DEFINES", tprint("/I%/ebur128/queue", source), "/fp:precise");
    } else {
        // Compilers may otherwise fuse multiplies and adds where the CPU allows, so that arm64 rounds differently.
        array_add(*flags, "-ffp-contract=off", tprint("-I%/ebur128/queue", source));
    }
    objects := compile_c(.[tprint("%/ebur128/ebur128.c", source)], tprint("%/obj-%", work, platform), flags);
    archive_objects(objects, output);

    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}
