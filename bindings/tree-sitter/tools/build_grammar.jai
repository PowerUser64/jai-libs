// Compiles a tree-sitter grammar that isn't bundled into its own small archive, for this machine, and writes a Jai file
// that declares it. A program then needs one `#load` and one call:
//
//   jaic tools/build_grammar.jai -interp -- name=jai url=https://github.com/constantitus/tree-sitter-jai/archive/3f8ee754d6531a1672d9e36cd54e81580fcec02c.tar.gz sha256=88ff953bf0588e66ff26a3556e89c50d659b8b7f62a22de2cc8fb843dfd6b401
//   jaic tools/build_grammar.jai -interp -- name=toml source=path/to/tree-sitter-toml
//
//   #load "grammars/tree_sitter_jai.jai";        // declares tree_sitter_jai(), with a #library line per platform
//   jai, error := language_from_pointer(tree_sitter_jai());
//
// Options, as `name=value` after `--`:
//   name     The grammar's name: the `<name>` of its `tree_sitter_<name>()` function. Required.
//   url      A .tar.gz or .zip of the grammar's repository, with `sha256` its checksum. Or:
//   source   A folder holding the grammar's repository, already on disk.
//   subdir   Where the grammar is inside the repository, for those holding several (`typescript`, `php`). Default: the top.
//   out      Where to write, relative to where you run this (on Windows, to this binding's folder, so give an absolute
//            path there). Default: `grammars`. The archive goes in
//            `<out>/<platform>/libtree-sitter-<name>.a` (`tree-sitter-<name>.lib` on Windows), and the Jai file in
//            `<out>/tree_sitter_<name>.jai`. Run it on each platform you build for, into the same `out`.
//   target   For a Linux cross build, as tools/build_libs.jai describes.
//
// It compiles the generated `src/parser.c` and, if there is one, `src/scanner.c`, with a C11 compiler: `cc` on Linux and
// macOS, `cl` from a Visual Studio prompt on Windows. Both include only `tree_sitter/parser.h`, which a grammar
// normally ships in `src/`; vendor/include has this version's copy for one that doesn't. A grammar whose scanner is
// C++ (`scanner.cc`) isn't supported: its newer releases have a C one. The grammar's parser.c must have been generated
// for ABI 13 to 15, which `language_from_pointer` checks.
//
// Don't build a grammar the binding already has (json, c, python, bash): both archives would define its function.
#load "../../../tools/build_common.jai";
#import "Extensions/Environment";

main :: () {
    // `-interp` starts in this file's folder, so relative paths are taken from the shell's PWD where there is one,
    // and from the binding's folder otherwise (Windows): pass an absolute out= there.
    caller := environment_variable("PWD");
    if !caller caller = tprint("%..", #filepath);
    binding := tprint("%..", #filepath);

    name := option("name");
    url := option("url");
    sha256 := option("sha256");
    source := option("source");
    subdir := option("subdir");
    out := option("out");
    if !out out = "grammars";
    platform := host_platform();
    if option("target") platform = option("target");
    windows := begins_with(platform, "windows");

    if !name die("give the grammar's name: -- name=<name>, as in its tree_sitter_<name>() function");
    for cast([] u8) name if !(is_alnum(it) || it == #char "_") die("a grammar name is letters, digits and _: %", name);
    if array_find(string.["json", "c", "python", "bash"], name) die("the % grammar is already in the binding: use language(.%)", name, to_upper_copy(name));
    if !source && !url die("give url=<.tar.gz or .zip> with sha256=<checksum>, or source=<folder>");
    if url && !sha256 die("give the archive's sha256=<checksum>, so the download can be checked");

    out = absolute(caller, out);
    if source source = absolute(caller, source);

    if url {
        // One folder per download, so that it holds one top folder.
        work := tprint("%/.build/grammar-%-%", binding, name, slice(sha256, 0, 12));
        make_directory_if_it_does_not_exist(work, recursive = true);
        archive := tprint("%/.build/tree-sitter-%-%", binding, name, ifx ends_with(url, ".zip") then "source.zip" else "source.tar.gz");
        fetch_and_unpack(url, sha256, archive, work);
        // A repository archive has one top folder.
        top := "";
        visitor :: (info: *File_Visit_Info, top: *string) {
            if info.is_directory && !top.* top.* = copy_string(info.full_name);
            info.descend_into_directory = false;
        }
        visit_files(work, recursive = false, *top, visitor, visit_files = false, visit_directories = true);
        if !top die("% unpacked to nothing", url);
        source = top;
    }
    src := tprint("%/src", source);
    if subdir src = tprint("%/%/src", source, subdir);
    parser_c := tprint("%/parser.c", src);
    if !file_exists(parser_c) die("% isn't there: is this a tree-sitter grammar with its generated parser? Use subdir= for one in a subfolder.", parser_c);
    if file_exists(tprint("%/scanner.cc", src)) die("% has a C++ scanner, which this can't build. Newer releases of the grammar have a C one.", src);
    parser_text, read := read_entire_file(parser_c);
    if !read die("cannot read %", parser_c);
    if !contains(parser_text, tprint("tree_sitter_%(void)", name)) && !contains(parser_text, tprint("tree_sitter_%()", name)) {
        die("% doesn't define tree_sitter_%(): check name=", parser_c, name);
    }

    sources: [..] string;
    array_add(*sources, parser_c);
    scanner := tprint("%/scanner.c", src);
    if file_exists(scanner) array_add(*sources, scanner);

    i := ifx windows then "/I" else "-I";
    flags: [..] string;
    if windows array_add(*flags, "/std:c11", "/utf-8", "/D_CRT_SECURE_NO_WARNINGS");
    else array_add(*flags, "-std=c11", "-fvisibility=hidden", "-D_POSIX_C_SOURCE=200112L", "-D_DEFAULT_SOURCE", "-D_DARWIN_C_SOURCE");
    array_add(*flags, tprint("%1%2", i, src));
    array_add(*flags, tprint("%1%2/vendor/include", i, binding)); // after the grammar's own copy

    objects_dir := tprint("%/.build/grammar-%-obj-%", binding, name, platform);
    objects: [..] string;
    for sources {
        compiled := compile_c(.[it], objects_dir, flags);
        // Unique member names: another grammar's parser.o must never replace this one in a merged archive.
        renamed := tprint("%/tree-sitter-%-%.%", objects_dir, name, path_strip_extension(path_filename(it)), ifx windows then "obj" else "o");
        if file_exists(renamed) file_delete(renamed);
        if !file_move(compiled[0], renamed) die("cannot rename % to %", compiled[0], renamed);
        array_add(*objects, renamed);
    }
    library := ifx windows then tprint("tree-sitter-%.lib", name) else tprint("libtree-sitter-%.a", name);
    output := tprint("%/%/%", out, platform, library);
    archive_objects(objects, output);
    if !file_exists(output) die("% was not written", output);

    declarations := tprint("%/tree_sitter_%.jai", out, name);
    write_entire_file(declarations, tprint(DECLARATIONS, name, ifx url then url else "a local folder"));
    print("wrote %\nwrote %\nIn your program:\n    #load \"%\";\n    language, error := language_from_pointer(tree_sitter_%());\n", output, declarations, declarations, name);
}

// %1 is the name, %2 where it came from.
DECLARATIONS :: #string END
// The tree-sitter %1 grammar, from %2, built by tree-sitter/tools/build_grammar.jai for each platform it was run on.
// Load this file, then: `language, error := language_from_pointer(tree_sitter_%1());`
#if OS == .LINUX && CPU == .X64        tree_sitter_%1_grammar :: #library,no_dll "linux-x64/libtree-sitter-%1";
else #if OS == .LINUX && CPU == .ARM64 tree_sitter_%1_grammar :: #library,no_dll "linux-arm64/libtree-sitter-%1";
else #if OS == .MACOS && CPU == .ARM64 tree_sitter_%1_grammar :: #library,no_dll "macos-arm64/libtree-sitter-%1";
else #if OS == .MACOS && CPU == .X64   tree_sitter_%1_grammar :: #library,no_dll "macos-x64/libtree-sitter-%1";
else #if OS == .WINDOWS && CPU == .X64 tree_sitter_%1_grammar :: #library,no_dll "windows-x64/tree-sitter-%1";
else #assert(false, "tree-sitter %1 grammar: not built for this OS and CPU");

tree_sitter_%1 :: () -> *void #c_call #foreign tree_sitter_%1_grammar;
END

// `name=value` from the command line, or "".
option :: (name: string) -> string {
    prefix := tprint("%=", name);
    for get_command_line_arguments() if begins_with(it, prefix) return slice(it, prefix.count, it.count - prefix.count);
    return "";
}

absolute :: (base: string, path: string) -> string {
    if begins_with(path, "/") || (path.count > 1 && path[1] == #char ":") return path;
    return tprint("%/%", base, path);
}
