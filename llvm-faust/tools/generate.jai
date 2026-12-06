// Regenerates llvm-faust/c/module.jai from vendor/include. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built archive for this host (tools/build_libs.jai). The llvm-c headers
// are identical on all five platforms and use no plain `long` or `wchar_t`, so one generated file serves them all.
#import "Basic";
#import "String";
#import "File";
#import "Bindings_Generator";

// llvm-config.h describes the host it was configured on, so its macros must not reach a file shared by all platforms.
// The version macros are the same everywhere and stay.
omit_host_constants :: (decl: *Declaration, parent: *Declaration) -> Declaration_Visit_Result {
    if !parent && begins_with(decl.name, "LLVM_") && !begins_with(decl.name, "LLVM_VERSION_") decl.decl_flags |= .OMIT_FROM_OUTPUT;
    return .RECURSE;
}

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "llvm-faust/lib/windows-x64/llvm-faust";
    else #if OS == .LINUX && CPU == .X64 archive := "llvm-faust/lib/linux-x64/libllvm-faust";
    else #if OS == .LINUX archive := "llvm-faust/lib/linux-arm64/libllvm-faust";
    else #if CPU == .ARM64 archive := "llvm-faust/lib/macos-arm64/libllvm-faust";
    else archive := "llvm-faust/lib/macos-x64/libllvm-faust";
    array_add(*o.libraries, .{ filename = archive, identifier = "llvm_faust_lib" });
    o.generate_library_declarations = false; // c/link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    for string.["Analysis", "BitReader", "BitWriter", "Comdat", "Core", "DebugInfo", "Disassembler", "Error", "ErrorHandling",
                "ExecutionEngine", "IRReader", "LLJIT", "LLJITUtils", "Linker", "Object", "Orc", "OrcEE", "Support",
                "Target", "TargetMachine", "Types", "Transforms/PassBuilder"]
        array_add(*o.source_files, tprint("vendor/include/llvm-c/%.h", it));
    array_add(*o.strip_prefixes, "LLVM");
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    o.try_to_preserve_comments = false;
    o.visitor = omit_host_constants;
    if !generate_bindings(o, "llvm-faust/c/module.jai") exit(1);
}
