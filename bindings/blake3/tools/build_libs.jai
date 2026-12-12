// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
// Needs a C compiler on PATH (cc, or cl + ml64 + lib from a Visual Studio prompt on Windows).
#load "../../../tools/build_common.jai";

VERSION :: "1.8.9";
URL     :: "https://github.com/BLAKE3-team/BLAKE3/archive/refs/tags/1.8.9.zip";
SHA256  :: "ec0a7958a1b3cff84a1b70bde9e013c89a52ad0985c0c50471cd2d9255e402dc";

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);
    #if OS == .WINDOWS name := "blake3.lib"; else name := "libblake3.a";
    output := tprint("lib/%/%", host_platform(), name);
    if file_exists(output) && !wants_force() { print("% exists, nothing to do\n", output); return; }

    work := ".build";
    fetch_and_unpack(URL, SHA256, tprint("%/blake3-%.zip", work, VERSION), work);
    c := tprint("%/BLAKE3-%/c", work, VERSION);

    sources: [..] string;
    flags: [..] string;
    #if OS == .WINDOWS array_add(*flags, "/DNDEBUG"); else array_add(*flags, "-DNDEBUG");
    for string.["blake3.c", "blake3_dispatch.c", "blake3_portable.c"] array_add(*sources, tprint("%/%", c, it));
    #if CPU == .X64 {
        #if OS == .WINDOWS suffix, ext := "windows_msvc", "asm"; else suffix, ext := "unix", "S";
        for string.["sse2", "sse41", "avx2", "avx512"]
            array_add(*sources, tprint("%/blake3_%_x86-64_%.%", c, it, suffix, ext));
    } else {
        array_add(*sources, tprint("%/blake3_neon.c", c));
        array_add(*flags, "-DBLAKE3_USE_NEON=1");
    }
    objects := compile_c(sources, tprint("%/obj", work), flags);

    archive_objects(objects, output);
    // The official Jai compiler doesn't link the C compiler's own runtime library.
    if host_platform() == "linux-x64" check_needs_no_libgcc(output);

    make_directory_if_it_does_not_exist("vendor/include", recursive = true);
    copy_file(tprint("%/blake3.h", c), "vendor/include/blake3.h");
    print("wrote %\n", output);
}
