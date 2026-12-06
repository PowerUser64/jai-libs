// Builds a shared library from this machine's Linux archive, so that compile-time code can use libebur128: with one in
// place, `#run measure_loudness(...)` works and the final program still links the archive. Maintainers only:
//   jaic tools/make_shared.jai -interp
//
// Needs `zig`, for a glibc 2.28 floor (`-- local` uses `cc`, for this machine only). Only Linux has this: see
// "Using it at compile time" in the README.
#load "../../../tools/build_common.jai";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS != .LINUX die("this only makes Linux shared libraries");
    archive := tprint("lib/%/libebur128.a", host_platform());
    output := tprint("lib/%/libebur128.so", host_platform());
    make_shared_library(archive, output, "-lm");
}
