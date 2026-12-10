// Regenerates c/module.jai from vendor/include/llama.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai). ggml's headers come from
// ../ggml/vendor/include; the few ggml types llama.h names are taken from the ggml binding (see the footer).
#import "Basic";
#import "String";
#import "File";
#import "Bindings_Generator";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/llama";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libllama";
    else #if OS == .LINUX archive := "lib/linux-arm64/libllama";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libllama";
    else archive := "lib/macos-x64/libllama";
    // The name carries a path on purpose: a bare name could also match a system libggml.
    array_add(*o.libraries, .{filename = archive, identifier = "llama_lib"});
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.include_paths, "../ggml/vendor/include");
    array_add(*o.source_files, "vendor/include/llama.h");
    array_add(*o.source_files, "vendor/include/llama_jai.h");
    o.generate_compile_time_struct_checks = false;
    o.try_to_preserve_comments = false; // the headers' comments use [brackets] that read as broken doc links; read them there
    o.visitor = only_llama_functions;
    o.footer = "// C's stdio FILE, which the generator leaves out; pointers only.\nFILE :: struct {}\n#scope_file\n#load \"link.jai\";\n";
    if !generate_bindings(o, "c/module.jai") exit(1);

    // Parameters named after Jai keywords don't compile, so they get an underscore.
    text, ok := read_entire_file("c/module.jai");
    if !ok exit(1);
    for keyword: string.["context", "type_info", "type_of", "size_of", "cast", "it", "defer", "using", "operator", "inline", "null", "remove"] {
        text = replace(text, tprint("(%: ", keyword), tprint("(_%: ", keyword));
        text = replace(text, tprint(", %: ", keyword), tprint(", _%: ", keyword));
    }
    text = drop_align_on_procedure_fields(text);
    if !write_entire_file("c/module.jai", text) exit(1);
}

// On Linux the archive carries a copy of ggml's object (see c/link.jai), so ggml's functions would match it too. They
// belong to the ggml binding; only llama's own are declared here.
only_llama_functions :: (decl: *Declaration, parent: *Declaration) -> Declaration_Visit_Result {
    if !parent && decl.kind == .FUNCTION && !begins_with(decl.name, "llama_") decl.decl_flags |= .OMIT_FROM_OUTPUT;
    return .RECURSE;
}

// The official Jai compiler rejects `#align` on a procedure-typed field ("Invalid directive in procedure header"), which
// Bindings_Generator writes on a struct's first member when the C struct has an explicit alignment. A function pointer is
// 8-byte aligned anyway on every platform this repository targets, so dropping it moves nothing.
drop_align_on_procedure_fields :: (text: string) -> string {
    lines := split(text, "\n");
    for * line: lines {
        at := find_index_from_left(line.*, " #c_call #align ");
        if at < 0 || !ends_with(line.*, ";") continue;
        line.* = tprint("% #c_call;", slice(line.*, 0, at));
    }
    return join(..lines, separator = "\n");
}
