// Regenerates c/module.jai from vendor/include. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built archive for this host (tools/build_libs.jai). The headers use no
// plain `long` or `wchar_t`, so one generated file serves all five platforms. MSVC sees `typedef void` for the opaque
// handles where other compilers see an empty struct; pointers to either have the same layout.
#import "Basic";
#import "File";
#import "String";
#import "Bindings_Generator";
Translate :: #import,dir "../../../tools/translate";   // the forms the official Jai compiler rejects, such as offset_of in the layout checks

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/faust";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libfaust";
    else #if OS == .LINUX archive := "lib/linux-arm64/libfaust";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libfaust";
    else archive := "lib/macos-x64/libfaust";
    array_add(*o.libraries, .{ filename = archive, identifier = "faust_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/faust_api.h");
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    o.try_to_preserve_comments = false;
    builder, ok := generate_bindings(o);
    if !ok exit(1);
    // A C declaration `f()` says nothing about its parameters and arrives as variadic; upstream means `f(void)`.
    text := replace(builder_to_string(*builder), "(varargs_0: ..Any)", "()");
    if !write_entire_file("c/module.jai", Translate.translate_generated(text, "c/module.jai")) exit(1);
}
