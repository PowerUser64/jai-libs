// Regenerates c/module.jai from vendor/include/c-api.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// The header uses only fixed-width types, floats and pointers, so one generated file is right for all five platforms.
#import "Basic";
#import "Bindings_Generator";
Translate :: #import,dir "../../../tools/translate";   // the forms the official Jai compiler rejects, such as offset_of in the layout checks

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/sherpa-onnx";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libsherpa-onnx";
    else #if OS == .LINUX archive := "lib/linux-arm64/libsherpa-onnx";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libsherpa-onnx";
    else archive := "lib/macos-x64/libsherpa-onnx";
    array_add(*o.libraries, .{ filename = archive, identifier = "sherpa_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/c-api.h");
    array_add(*o.strip_prefixes, "SherpaOnnx");
    array_add(*o.strip_prefixes, "Sherpa");
    o.try_to_preserve_comments = false; // the header's documentation lives upstream; it would be 5,000 lines here
    array_add(*o.extra_clang_arguments, "-std=c2x"); // so `f()` in the header means no arguments, not C89 "unspecified"
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    raw := Translate.raw_output();
    if !generate_bindings(o, raw) exit(1);
    Translate.write_generated_from("c/module.jai", raw);
}
