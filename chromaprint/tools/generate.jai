// Regenerates chromaprint/c/module.jai from vendor/include/chromaprint.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built chromaprint/lib/<host>/ (see tools/build_libs.jai).
#import "Basic";
#import "Bindings_Generator";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "chromaprint/lib/windows-x64/chromaprint";
    else #if OS == .LINUX && CPU == .X64 archive := "chromaprint/lib/linux-x64/libchromaprint";
    else #if OS == .LINUX archive := "chromaprint/lib/linux-arm64/libchromaprint";
    else #if CPU == .ARM64 archive := "chromaprint/lib/macos-arm64/libchromaprint";
    else archive := "chromaprint/lib/macos-x64/libchromaprint";
    // The name carries a path on purpose: a bare name would also match a system libchromaprint.
    array_add(*o.libraries, .{ filename = archive, identifier = "chromaprint_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/chromaprint.h");
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    if !generate_bindings(o, "chromaprint/c/module.jai") exit(1);
}
