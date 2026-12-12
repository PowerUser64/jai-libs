// Regenerates c/module.jai from ggml's headers in vendor/include. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// The CPU backend's own header, ggml-cpu.h, is left out: its functions live inside the CPU variants, which the archive
// keeps private (see tools/cpu_dispatch.c). Reach them through the backend registry instead, as whisper.cpp and
// llama.cpp do: `ggml_backend_reg_get_proc_address(reg, "ggml_backend_set_n_threads")`.
#import "Basic";
#import "String";
#import "File";
#import "Bindings_Generator";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/ggml";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libggml";
    else #if OS == .LINUX archive := "lib/linux-arm64/libggml";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libggml";
    else archive := "lib/macos-x64/libggml";
    // The name carries a path on purpose: a bare name could also match a system libggml.
    array_add(*o.libraries, .{filename = archive, identifier = "ggml_lib"});
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    for string.["ggml.h", "ggml-alloc.h", "ggml-backend.h", "gguf.h", "ggml-opt.h", "ggml-jai.h"]
        array_add(*o.source_files, tprint("vendor/include/%", it));
    o.generate_compile_time_struct_checks = false;
    o.try_to_preserve_comments = false; // the headers' comments use [brackets] that read as broken doc links; read them there
    o.footer = "#scope_export\n// C's stdio FILE, which the generator leaves out; pointers only.\nFILE :: struct {}\n#scope_file\n#load \"link.jai\";\n";
    if !generate_bindings(o, "c/module.jai") exit(1);

    // Parameters named after Jai keywords don't compile, so they get an underscore.
    text, ok := read_entire_file("c/module.jai");
    if !ok exit(1);
    for keyword: string.["context", "type_info", "type_of", "size_of", "cast", "it", "defer", "using", "operator", "inline", "null", "remove"] {
        text = replace(text, tprint("(%: ", keyword), tprint("(_%: ", keyword));
        text = replace(text, tprint(", %: ", keyword), tprint(", _%: ", keyword));
    }
    if !write_entire_file("c/module.jai", text) exit(1);
}
