// Regenerates c/module.jai from vendor/include/blake3.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
#import "Basic";
#import "Bindings_Generator";
Translate :: #import,dir "../../../tools/translate";   // the forms the official Jai compiler rejects, such as offset_of in the layout checks

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/blake3";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libblake3";
    else #if OS == .LINUX archive := "lib/linux-arm64/libblake3";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libblake3";
    else archive := "lib/macos-x64/libblake3";
    // The name carries a path on purpose: a bare name would also match a system libblake3.
    array_add(*o.libraries, .{filename = archive, identifier = "blake3_lib"});
    o.generate_library_declarations = false;     // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/blake3.h");
    array_add(*o.strip_prefixes, "blake3_");
    array_add(*o.strip_prefixes, "BLAKE3_");
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    raw := Translate.raw_output();
    if !generate_bindings(o, raw) exit(1);
    Translate.write_generated_from("c/module.jai", raw);
}
