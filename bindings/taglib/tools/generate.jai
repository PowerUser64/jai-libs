// Regenerates c/module.jai from vendor/include/taglib_shim.h, the C API in tools/taglib_shim.cpp. Maintainers only;
// consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
#import "Basic";
#import "Bindings_Generator";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/taglib";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libtaglib";
    else #if OS == .LINUX archive := "lib/linux-arm64/libtaglib";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libtaglib";
    else archive := "lib/macos-x64/libtaglib";
    // The name carries a path on purpose: a bare name could also match a system libtaglib.
    array_add(*o.libraries, .{ filename = archive, identifier = "taglib_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/taglib_shim.h");
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    if !generate_bindings(o, "c/module.jai") exit(1);
}
