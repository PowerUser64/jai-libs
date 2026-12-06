// Builds a shared library from this machine's Linux archive, so that compile-time code can use Chromaprint: with one in
// place, `#run fingerprint(...)` works and the final program still links the archive. Maintainers only:
//   jaic tools/make_shared.jai -interp
//
// Needs `cc`. The archive already hides everything but the C API, and contains its own C++ runtime, so nothing else
// comes along. Only Linux has this: see "Using it at compile time" in the README.
#load "../../tools/build_common.jai";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS != .LINUX die("this only makes Linux shared libraries");
    archive := tprint("chromaprint/lib/%/libchromaprint.a", host_platform());
    if !file_exists(archive) die("% isn't here. Run: jaic tools/build_libs.jai -interp", archive);
    output := tprint("chromaprint/lib/%/libchromaprint.so", host_platform());
    run("cc", "-shared", "-o", output, "-Wl,--whole-archive", archive, "-Wl,--no-whole-archive", "-lm", "-Wl,-z,noexecstack");
    print("wrote %\n", output);
}
