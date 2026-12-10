// Regenerates c/module.jai from vendor/include/onnxruntime_c_api.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// ONNX Runtime's C API is one exported function, `OrtGetApiBase`, which hands out a table of function pointers, `OrtApi`.
// The archive exports it as `OrtJaiGetApiBase` (see tools/entry.c), declared by hand in link.jai.
//
// The header uses fixed-width types, `size_t`, floats and pointers, with one exception: paths are `ORTCHAR_T`, which is
// `char` everywhere but Windows, where it's `wchar_t`. This is generated on Linux, so path parameters come out as `*u8`,
// and module.jai passes UTF-16 through them on Windows. Nothing else differs between platforms.
#import "Basic";
#import "String";
#import "File";
#import "Bindings_Generator";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/onnxruntime";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libonnxruntime";
    else #if OS == .LINUX archive := "lib/linux-arm64/libonnxruntime";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libonnxruntime";
    else archive := "lib/macos-x64/libonnxruntime";
    array_add(*o.libraries, .{ filename = archive, identifier = "onnxruntime_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/onnxruntime_c_api.h");
    o.try_to_preserve_comments = false; // the header's documentation is 8,000 lines; read it there
    o.generate_compile_time_struct_checks = false;
    array_add(*o.extra_clang_arguments, "-std=c2x"); // so `f()` in the header means no arguments, not C89 "unspecified"
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    if !generate_bindings(o, "c/module.jai") exit(1);

    // Parameters named after Jai keywords don't compile, so they get an underscore.
    text, ok := read_entire_file("c/module.jai");
    if !ok exit(1);
    for keyword: string.["context", "type_info", "type_of", "size_of", "is_constant", "initializer_of", "cast", "it", "defer", "using", "operator", "inline", "null"] {
        text = replace(text, tprint("(%: ", keyword), tprint("(_%: ", keyword));
        text = replace(text, tprint(", %: ", keyword), tprint(", _%: ", keyword));
    }
    text = drop_align_on_procedure_fields(text);
    if !write_entire_file("c/module.jai", text) exit(1);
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
