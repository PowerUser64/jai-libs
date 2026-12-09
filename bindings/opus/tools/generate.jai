// Regenerates c/module.jai from the headers in vendor/include/ and tools/opus_shim.h. Maintainers only; consumers
// never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// Left out: opus's variadic `*_ctl` functions, which module.jai reaches through the fixed-arity ones in
// tools/opus_shim.c, and opusfile's URL functions, which live in libopusurl, not built here. The headers use no `long`
// or `wchar_t`, so one module is right for every platform.
#import "Basic";
#import "String";
#import "Bindings_Generator";

visitor :: (decl: *Declaration, parent: *Declaration) -> Declaration_Visit_Result {
    if !parent && decl.kind == .FUNCTION {
        name := decl.name;
        if ends_with(name, "_ctl") || contains(name, "_url") decl.decl_flags |= .OMIT_FROM_OUTPUT;
    }
    return .RECURSE;
}

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/opus";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libopus";
    else #if OS == .LINUX archive := "lib/linux-arm64/libopus";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libopus";
    else archive := "lib/macos-x64/libopus";
    // The name carries a path on purpose: a bare name would also match a system libopus.
    array_add(*o.libraries, .{filename = archive, identifier = "opus_lib"});
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.include_paths, "tools");
    for string.["vendor/include/opus.h", "vendor/include/opus_multistream.h", "vendor/include/opus_projection.h",
                "vendor/include/opusfile.h", "tools/opus_shim.h"]
        array_add(*o.source_files, it);
    o.generate_compile_time_struct_checks = false;
    o.try_to_preserve_comments = false; // The headers' Doxygen comments are long, and on opus-codec.org.
    o.visitor = visitor;
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    if !generate_bindings(o, "c/module.jai") exit(1);
}
