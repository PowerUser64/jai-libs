// Builds a shared library from this machine's Linux archive, so that compile-time code can use BLAKE3: with one in place,
// `#run hash(...)` works and the final program still links the archive. Maintainers only:
//   jaic tools/make_shared.jai -interp
//
// Needs `cc`. Only Linux has this: see "Using it at compile time" in the README.
#load "../../tools/build_common.jai";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS != .LINUX die("this only makes Linux shared libraries");
    archive := tprint("blake3/lib/%/libblake3.a", host_platform());
    if !file_exists(archive) die("% isn't here. Run: jaic tools/build_libs.jai -interp", archive);
    output := tprint("blake3/lib/%/libblake3.so", host_platform());
    run("cc", "-shared", "-o", output, "-Wl,--whole-archive", archive, "-Wl,--no-whole-archive", "-Wl,-z,noexecstack");
    print("wrote %\n", output);
}
