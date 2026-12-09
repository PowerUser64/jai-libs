// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// The archive holds the tree-sitter runtime (upstream's unity build, lib/src/lib.c, without the Wasm feature) and the
// bundled grammars, each grammar's parser.c and scanner.c as separate members. A linker only takes the members a
// program refers to, so a grammar the program never asks for costs nothing. This replaces upstream's Makefile and CMake:
// nothing but a C11 compiler is needed.
//   Linux    cc, ar.
//   macOS    Xcode Command Line Tools.
//   Windows  A Visual Studio 2019 16.8 or later prompt (cl, lib), for /std:c11.
//
// It also copies the pinned headers, the license texts and the grammars' test corpora used by tests/ into vendor/ and
// tests/corpus/.
//
// To cross-build for Linux, put a `cc` for the target first on PATH and name the target:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64
// The same trick with a `cc` running `zig cc -target x86_64-linux-gnu.2.28` gives a glibc 2.28 floor locally.
#load "../../../tools/build_common.jai";

VERSION :: "0.27.2";
URL :: "https://github.com/tree-sitter/tree-sitter/archive/refs/tags/v0.27.2.tar.gz";
SHA256 :: "356528363bf7fbad12a2cfeb5a2678c0118ef886a4d69ad9a379db5fdef0735f";

// One grammar compiled into the archive. `name` is the suffix of its `tree_sitter_<name>` function. `corpus` lists the
// files of the grammar's own test/corpus/ that tests/corpus.jai checks against.
Grammar :: struct {
    name: string;
    version: string;
    url: string;
    sha256: string;
    folder: string; // the top folder in the tarball
    scanner: bool; // has src/scanner.c
    corpus: [] string;
}

GRAMMARS :: Grammar.[
    .{ "json", "0.24.8", "https://github.com/tree-sitter/tree-sitter-json/archive/refs/tags/v0.24.8.tar.gz",
      "acf6e8362457e819ed8b613f2ad9a0e1b621a77556c296f3abea58f7880a9213", "tree-sitter-json-0.24.8", false,
      .["main.txt"] },
    .{ "c", "0.24.2", "https://github.com/tree-sitter/tree-sitter-c/archive/refs/tags/v0.24.2.tar.gz",
      "2eeb4db31f8fa0865e45488503d13403923bcb485a1bdb637abff8c42dd97364", "tree-sitter-c-0.24.2", false,
      .["expressions.txt", "statements.txt", "declarations.txt"] },
    .{ "python", "0.25.0", "https://github.com/tree-sitter/tree-sitter-python/archive/refs/tags/v0.25.0.tar.gz",
      "4609a3665a620e117acf795ff01b9e965880f81745f287a16336f4ca86cf270c", "tree-sitter-python-0.25.0", true,
      .["expressions.txt", "statements.txt"] },
    .{ "bash", "0.25.1", "https://github.com/tree-sitter/tree-sitter-bash/archive/refs/tags/v0.25.1.tar.gz",
      "2e785a761225b6c433410ef9c7b63cfb0a4e83a35a19e0f2aec140b42c06b52d", "tree-sitter-bash-0.25.1", true,
      .["commands.txt", "statements.txt"] },
];

main :: () {
    set_working_directory(tprint("%..", #filepath));

    platform := host_platform();
    for get_command_line_arguments() if begins_with(it, "target=") platform = slice(it, 7, it.count - 7);
    windows := begins_with(platform, "windows");

    output := tprint("lib/%/%", platform, ifx windows then "tree-sitter.lib" else "libtree-sitter.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    work := ".build";
    source := tprint("%/tree-sitter-%", work, VERSION);
    fetch_and_unpack(URL, SHA256, tprint("%/tree-sitter-%.tar.gz", work, VERSION), work);
    for GRAMMARS fetch_and_unpack(it.url, it.sha256, tprint("%/tree-sitter-%-%.tar.gz", work, it.name, it.version), work);

    // The pinned headers, license texts and corpora, kept beside the binding.
    make_directory_if_it_does_not_exist("vendor/include/tree_sitter", recursive = true);
    make_directory_if_it_does_not_exist("vendor/licenses", recursive = true);
    copy_or_die(tprint("%/lib/include/tree_sitter/api.h", source), "vendor/include/tree_sitter/api.h");
    // What a generated grammar includes as "tree_sitter/parser.h": tools/build_grammar.jai uses it when a grammar
    // doesn't ship its own copy.
    copy_or_die(tprint("%/lib/src/parser.h", source), "vendor/include/tree_sitter/parser.h");
    copy_or_die(tprint("%/LICENSE", source), "vendor/licenses/tree-sitter-LICENSE");
    copy_or_die(tprint("%/lib/src/unicode/LICENSE", source), "vendor/licenses/tree-sitter-icu-LICENSE");
    for g: GRAMMARS {
        copy_or_die(tprint("%/%/LICENSE", work, g.folder), tprint("vendor/licenses/tree-sitter-%-LICENSE", g.name));
        make_directory_if_it_does_not_exist(tprint("tests/corpus/%", g.name), recursive = true);
        for g.corpus copy_or_die(tprint("%/%/test/corpus/%", work, g.folder, it), tprint("tests/corpus/%/%", g.name, it));
    }

    objects_dir := tprint("%/obj-%", work, platform);
    objects: [..] string;

    // Upstream's flags: C11, POSIX and BSD declarations (le16toh, fdopen), and internals hidden from a shared build.
    flags: [..] string;
    if windows {
        array_add(*flags, "/std:c11", "/utf-8", "/D_CRT_SECURE_NO_WARNINGS", "/wd4018", "/wd4244", "/wd4267", "/wd4232", "/wd4701");
    } else {
        array_add(*flags, "-std=c11", "-fvisibility=hidden", "-D_POSIX_C_SOURCE=200112L", "-D_DEFAULT_SOURCE", "-D_BSD_SOURCE", "-D_DARWIN_C_SOURCE");
    }

    runtime_flags: [..] string;
    array_add(*runtime_flags, ..flags);
    // The runtime's only global names outside `ts_`: generic enough to meet another library's, so renamed.
    d := ifx windows then "/D" else "-D";
    for string.["range_intersects", "range_within", "_ts_dup"] array_add(*runtime_flags, tprint("%1%2=ts_private_%2", d, it));
    i := ifx windows then "/I" else "-I";
    array_add(*runtime_flags, tprint("%1%2/lib/src", i, source), tprint("%1%2/lib/include", i, source));
    array_add(*objects, ..compile_unique(tprint("%/lib/src/lib.c", source), tprint("%/runtime", objects_dir), "tree-sitter", runtime_flags, windows));

    for g: GRAMMARS {
        grammar_flags: [..] string;
        array_add(*grammar_flags, ..flags);
        array_add(*grammar_flags, tprint("%1%2/%3/src", i, work, g.folder));
        dir := tprint("%/%", objects_dir, g.name);
        array_add(*objects, ..compile_unique(tprint("%/%/src/parser.c", work, g.folder), dir, tprint("tree-sitter-%-parser", g.name), grammar_flags, windows));
        if g.scanner array_add(*objects, ..compile_unique(tprint("%/%/src/scanner.c", work, g.folder), dir, tprint("tree-sitter-%-scanner", g.name), grammar_flags, windows));
    }

    archive_objects(objects, output);
    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}

// Compiles one source into `dir` and renames the object to `name`, since every grammar has a parser.c and an archive
// can't hold two members of one name.
compile_unique :: (source: string, dir: string, name: string, flags: [] string, windows: bool) -> [] string {
    objects := compile_c(.[source], dir, flags);
    extension := ifx windows then "obj" else "o";
    renamed := tprint("%/%.%", dir, name, extension);
    if file_exists(renamed) file_delete(renamed);
    if !file_move(objects[0], renamed) die("cannot rename % to %", objects[0], renamed);
    result := NewArray(1, string);
    result[0] = renamed;
    return result;
}

copy_or_die :: (from: string, to: string) {
    if !copy_file(from, to) die("cannot copy % to %", from, to);
}
