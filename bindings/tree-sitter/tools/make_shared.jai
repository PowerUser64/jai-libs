// Builds a shared library from this machine's Linux archive, so that compile-time code can parse: with one in place,
// `#run parse(language(.C), ...)` works and the final program still links the archive. Maintainers only:
//   jaic tools/make_shared.jai -interp
//
// It holds the runtime and the JSON and C grammars, about 850 KB. Python and Bash would more than double that, for a file
// committed to the repository, so they're left out: in `#run` they fail with "not available here". Pass `-- all` for
// a local build with every grammar.
//
// Needs `zig`, for a glibc 2.28 floor (`-- local` uses `cc`, for this machine only), and `ar`. The archive is C only, so
// nothing else comes along. Only Linux has this: see "Using it at compile time" in the README.
#load "../../../tools/build_common.jai";

SHARED_MEMBERS :: string.["tree-sitter.o", "tree-sitter-json-parser.o", "tree-sitter-c-parser.o"];

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS != .LINUX die("this only makes Linux shared libraries");
    archive := tprint("lib/%/libtree-sitter.a", host_platform());
    output := tprint("lib/%/libtree-sitter.so", host_platform());
    if !file_exists(archive) die("% isn't here. Build it first with tools/build_libs.jai.", archive);

    all := false;
    for get_command_line_arguments() if it == "all" all = true;
    if all {
        make_shared_library(archive, output);
        return;
    }

    // A smaller archive of just those members, linked whole.
    work := tprint(".build/shared-%", host_platform());
    make_directory_if_it_does_not_exist(work, recursive = true);
    absolute := tprint("%/%", get_working_directory(,, temp), archive);
    args: [..] string;
    array_add(*args, "ar", "x", absolute);
    array_add(*args, ..SHARED_MEMBERS);
    run(..args, cwd = work);
    subset := tprint("%/libtree-sitter-shared.a", work);
    objects: [..] string;
    for SHARED_MEMBERS array_add(*objects, tprint("%/%", work, it));
    archive_objects(objects, subset);
    make_shared_library(subset, output);
}
