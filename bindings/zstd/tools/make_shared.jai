// Builds a shared library from this machine's Linux archive, so that compile-time code can use zstd: with one in place,
// `#run compress(...)` works and the final program still links the archive. Maintainers only:
//   jaic tools/make_shared.jai -interp
//
// Needs `zig`, for a glibc 2.28 floor (`-- local` uses `cc`, for this machine only). zstd needs only libc. Only Linux
// has this: see "Using it at compile time" in the README.
#load "../../../tools/build_common.jai";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS != .LINUX die("this only makes Linux shared libraries");
    archive := tprint("lib/%/libzstd.a", host_platform());
    output := tprint("lib/%/libzstd.so", host_platform());
    make_shared_library(archive, output);
}
