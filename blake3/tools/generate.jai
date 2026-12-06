// Regenerates blake3/c/module.jai from vendor/include/blake3.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built blake3/lib/<host>/ (see tools/build_libs.jai).
#import "Basic";
#import "Bindings_Generator";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "blake3/lib/windows-x64/blake3";
    else #if OS == .LINUX && CPU == .X64 archive := "blake3/lib/linux-x64/libblake3";
    else #if OS == .LINUX archive := "blake3/lib/linux-arm64/libblake3";
    else #if CPU == .ARM64 archive := "blake3/lib/macos-arm64/libblake3";
    else archive := "blake3/lib/macos-x64/libblake3";
    // The name carries a path on purpose: a bare name would also match a system libblake3.
    array_add(*o.libraries, .{filename = archive, identifier = "blake3_lib"});
    o.generate_library_declarations = false;     // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/blake3.h");
    array_add(*o.strip_prefixes, "blake3_");
    array_add(*o.strip_prefixes, "BLAKE3_");
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    if !generate_bindings(o, "blake3/c/module.jai") exit(1);
}
