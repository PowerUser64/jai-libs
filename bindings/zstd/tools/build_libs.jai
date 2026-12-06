// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// This replaces zstd's Makefile and CMake build: the library's sources are named here and compiled with `compile_c`, so
// nothing but a C compiler is needed.
//   Linux    cc and ar.
//   macOS    Xcode Command Line Tools.
//   Windows  A Visual Studio prompt (cl, lib).
//
// What's in it: compression, decompression and the dictionary builder (ZDICT). What isn't: the legacy formats from
// before v0.8 (ZSTD_LEGACY_SUPPORT=0), multithreaded compression (no ZSTD_MULTITHREAD, so no pthread dependency and
// `nb_workers` stays 0), the deprecated ZBUFF API and the `zstd` command-line program.
//
// Assembly: zstd has one x86-64 assembly file, a faster Huffman decoder in GNU syntax (huf_decompress_amd64.S). It's
// compiled on linux-x64 and macos-x64. MSVC can't assemble it, so on Windows the build defines ZSTD_DISABLE_ASM, as
// upstream's own Visual Studio and CMake builds do, and the C decoder is used. arm64 has no assembly.
//
// To cross-build for Linux, put a `cc` and `ar` for the target first on PATH and name the target:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64
#load "../../../tools/build_common.jai";

VERSION :: "1.6.0";
URL :: "https://github.com/facebook/zstd/releases/download/v1.6.0/zstd-1.6.0.tar.gz";
SHA256 :: "2ba599ae2a257976278e7e71e998433a387bfd18aa7b78678229fd5d84f5e9b8";

// lib/libzstd.mk's lists, less legacy/ and deprecated/. pool.c and threading.c stay: without ZSTD_MULTITHREAD they
// are single-threaded stand-ins that the rest of the library still calls.
C_SOURCES :: string.[
    "common/debug.c", "common/entropy_common.c", "common/error_private.c", "common/fse_decompress.c",
    "common/pool.c", "common/threading.c", "common/xxhash.c", "common/zstd_common.c",
    "compress/fse_compress.c", "compress/hist.c", "compress/huf_compress.c", "compress/zstd_compress.c",
    "compress/zstd_compress_literals.c", "compress/zstd_compress_sequences.c", "compress/zstd_compress_superblock.c",
    "compress/zstd_double_fast.c", "compress/zstd_fast.c", "compress/zstd_lazy.c", "compress/zstd_ldm.c",
    "compress/zstd_opt.c", "compress/zstd_preSplit.c", "compress/zstdmt_compress.c",
    "decompress/huf_decompress.c", "decompress/zstd_ddict.c", "decompress/zstd_decompress.c",
    "decompress/zstd_decompress_block.c",
    "dictBuilder/cover.c", "dictBuilder/divsufsort.c", "dictBuilder/fastcover.c", "dictBuilder/zdict.c",
];

ASM_SOURCE :: "decompress/huf_decompress_amd64.S";

HEADERS :: string.["zstd.h", "zdict.h", "zstd_errors.h"];

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);

    platform := host_platform();
    if option("target") platform = option("target");
    windows := begins_with(platform, "windows");
    x64 := ends_with(platform, "x64");

    output := tprint("lib/%/%", platform, ifx windows then "zstd.lib" else "libzstd.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    work := ".build";
    source := tprint("%/zstd-%/lib", work, VERSION);
    fetch_and_unpack(URL, SHA256, tprint("%/zstd-%.tar.gz", work, VERSION), work);
    make_directory_if_it_does_not_exist("vendor/include", recursive = true);
    for HEADERS copy_file(tprint("%/%", source, it), tprint("vendor/include/%", it));
    make_directory_if_it_does_not_exist("vendor/licenses", recursive = true);
    copy_file(tprint("%/zstd-%/LICENSE", work, VERSION), "vendor/licenses/zstd-LICENSE");
    // The dictionary builder's suffix sorter is libdivsufsort-lite, under the MIT license in its own header comment.
    divsufsort, read_ok := read_entire_file(tprint("%/dictBuilder/divsufsort.c", source));
    if !read_ok die("cannot read divsufsort.c");
    notice_end := find_index_from_left(divsufsort, "*/");
    if notice_end < 0 die("divsufsort.c has no license comment");
    write_entire_file("vendor/licenses/divsufsort-MIT.txt", tprint("%*/\n", slice(divsufsort, 0, notice_end)));

    sources: [..] string;
    for C_SOURCES array_add(*sources, tprint("%/%", source, it));
    if x64 && !windows array_add(*sources, tprint("%/%", source, ASM_SOURCE));

    // compile_c names each object after its source's base name, in one folder, so two sources with the same base name
    // would overwrite each other's object. None do now; this keeps it so after an upgrade.
    seen: [..] string;
    for sources {
        base := path_strip_extension(path_filename(it));
        if array_find(seen, base) die("two sources would both compile to %.o: rename one in this script", base);
        array_add(*seen, base);
    }

    d := ifx windows then "/D" else "-D";
    flags: [..] string;
    // XXH_NAMESPACE keeps the bundled xxHash's names apart from any other copy in the program, as upstream's build does.
    for string.["NDEBUG", "ZSTD_LEGACY_SUPPORT=0", "XXH_NAMESPACE=ZSTD_", "DEBUGLEVEL=0"]
        array_add(*flags, tprint("%1%2", d, it));
    if windows array_add(*flags, "/DZSTD_DISABLE_ASM");
    array_add(*flags, tprint("%1%2", ifx windows then "/I" else "-I", source));
    if !windows array_add(*flags, "-fvisibility=hidden"); // as upstream does for its shared library: a .so made from this exports only the API

    objects := compile_c(sources, tprint("%/obj-%", work, platform), flags);
    archive_objects(objects, output);

    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}

// `name=value` from the command line, or "".
option :: (name: string) -> string {
    prefix := tprint("%=", name);
    for get_command_line_arguments() if begins_with(it, prefix) return slice(it, prefix.count, it.count - prefix.count);
    return "";
}
