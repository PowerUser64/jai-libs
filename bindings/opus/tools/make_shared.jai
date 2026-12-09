// Builds a shared library from this machine's Linux archive, so that compile-time code can use opus: with one in place,
// `#run` can encode and decode, and the final program still links the archive. Maintainers only:
//   jaic tools/make_shared.jai -interp
//
// Needs `zig`, for a glibc 2.28 floor (`-- local` uses `cc`, for this machine only). The archive already hides
// everything but the C API. Only Linux has this: see "Using it at compile time" in the README.
#load "../../../tools/build_common.jai";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS != .LINUX die("this only makes Linux shared libraries");
    archive := tprint("lib/%/libopus.a", host_platform());
    output := tprint("lib/%/libopus.so", host_platform());
    make_shared_library(archive, output, "-lm");
}
