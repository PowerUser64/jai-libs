// Regenerates c/module.jai from vendor/include/tree_sitter/api.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// The names stay as in C (`ts_parser_new`, `TSNode`), so the raw API reads like upstream's documentation. The bundled
// grammars' `tree_sitter_<name>` functions are declared too: api.h doesn't name them.
#import "Basic";
#import "Bindings_Generator";
Translate :: #import,dir "../../../tools/translate";   // the forms the official Jai compiler rejects, such as offset_of in the layout checks
#import "String";
#import "File";

GRAMMAR_NAMES :: string.["json", "c", "python", "bash"];

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/tree-sitter";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libtree-sitter";
    else #if OS == .LINUX archive := "lib/linux-arm64/libtree-sitter";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libtree-sitter";
    else archive := "lib/macos-x64/libtree-sitter";
    // The name carries a path on purpose: a bare name would also match a system libtree-sitter.
    array_add(*o.libraries, .{ filename = archive, identifier = "tree_sitter_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/tree_sitter/api.h");

    footer: String_Builder;
    append(*footer, "\n#scope_export\n\n// The bundled grammars, from tools/build_libs.jai. Each is its own member of the archive, linked only if used.\n");
    for GRAMMAR_NAMES print_to_builder(*footer, "tree_sitter_% :: () -> *TSLanguage #c_call #foreign tree_sitter_lib;\n", it);
    // What frees the strings and arrays tree-sitter hands back (ts_node_string, ts_tree_get_changed_ranges): `free`, or
    // whatever ts_set_allocator installed. From tree-sitter's alloc.h, which api.h doesn't include.
    append(*footer, "\n// The deallocator tree-sitter uses, for what api.h says to `free`. From lib/src/alloc.h.\n");
    // Through a named type: written inline, `x: (...) -> void #c_call #elsewhere lib;` takes `#elsewhere` as part of the
    // procedure type, and jacket 0.44.0 silently makes a zeroed global of its own.
    append(*footer, "TSFreeFunction :: #type (memory: *void) -> void #c_call;\n");
    append(*footer, "ts_current_free: TSFreeFunction #elsewhere tree_sitter_lib;\n");
    append(*footer, "\n#scope_file\n#load \"link.jai\";\n");
    o.footer = builder_to_string(*footer);

    if !generate_bindings(o, "c/module.jai") exit(1);

    // The generator turns an `extern` global into a plain Jai one that silently reads 0. api.h has none today: fail if
    // that changes, rather than let one through.
    text, read := read_entire_file("c/module.jai");
    if !read {
        print("error: cannot read c/module.jai\n");
        exit(1);
    }
    // A parameter named `string` shadows the type and doesn't compile.
    BEFORE :: "TSDecodeFunction :: #type (_string: *u8,";
    if !contains(text, BEFORE) {
        print("error: TSDecodeFunction has changed; check its parameter names\n");
        exit(1);
    }
    text = replace(text, BEFORE, "TSDecodeFunction :: #type (bytes: *u8,");
    // api.h's comments link names in rustdoc style, [`ts_node_child`], which mostly don't resolve here: keep the code
    // spans, drop the links.
    text = replace(text, "[`", "`");
    text = replace(text, "`]", "`");
    write_entire_file("c/module.jai", text);
    for line: split(text, "\n") {
        if contains(line, "::") || !contains(line, ":") || contains(line, "#elsewhere") || begins_with(trim(line), "//") continue;
        if begins_with(line, " ") || begins_with(line, "\t") || begins_with(line, "}") continue;
        print("error: c/module.jai has a top-level global, which the generator can't link: %\n", line);
        exit(1);
    }
    Translate.translate_generated_file("c/module.jai");
}
