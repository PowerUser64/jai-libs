// Regenerates c/module.jai from vendor/include/jai_miniaudio.h, the shim's header. Maintainers only; consumers never
// run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// Only the shim is bound, not miniaudio.h: miniaudio's structs hold every backend's state in unions whose layout
// differs on each platform, so declarations generated on one would be wrong on the others. The shim's types are the
// same everywhere.
#import "Basic";
#import "Bindings_Generator";
Translate :: #import,dir "../../../tools/translate";   // the forms the official Jai compiler rejects, such as offset_of in the layout checks

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/miniaudio";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libminiaudio";
    else #if OS == .LINUX archive := "lib/linux-arm64/libminiaudio";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libminiaudio";
    else archive := "lib/macos-x64/libminiaudio";
    // The name carries a path on purpose: a bare name could also match a system library.
    array_add(*o.libraries, .{ filename = archive, identifier = "miniaudio_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/jai_miniaudio.h");
    array_add(*o.strip_prefixes, "jma_");
    array_add(*o.strip_prefixes, "JMA_");
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    raw := Translate.raw_output();
    if !generate_bindings(o, raw) exit(1);
    Translate.write_generated_from("c/module.jai", raw);
}
