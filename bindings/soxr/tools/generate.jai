// Regenerates c/module.jai from vendor/include/soxr.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// soxr.h uses `unsigned long` for flags and recipes, which is 64 bits on Linux and macOS but 32 on Windows. The
// generated text names it `C_Ulong` instead, defined per platform at the end.
#import "Basic";
#import "String";
#import "File";
#import "Bindings_Generator";
Translate :: #import,dir "../../../tools/translate";   // the forms the official Jai compiler rejects, such as offset_of in the layout checks

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/soxr";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libsoxr";
    else #if OS == .LINUX archive := "lib/linux-arm64/libsoxr";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libsoxr";
    else archive := "lib/macos-x64/libsoxr";
    // The name carries a path on purpose: a bare name would also match a system libsoxr.
    array_add(*o.libraries, .{ filename = archive, identifier = "soxr_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/soxr.h");
    o.footer = FOOTER;
    output := "c/module.jai";
    if !generate_bindings(o, output) exit(1);

    // Every `unsigned long` in soxr.h is a flags field or a recipe; nothing else in it is 64 bits but size_t and double.
    text, ok := read_entire_file(output);
    if !ok {
        print("cannot read %\n", output);
        exit(1);
    }
    count := 0;
    for string.["flags: u64", "recipe: u64"] {
        n: int;
        text, n = replace(text, it, tprint("%: C_Ulong", slice(it, 0, find_index_from_left(it, ":"))));
        count += n;
    }
    if count != 5 {
        print("expected 5 unsigned long uses in soxr.h, replaced %\n", count);
        exit(1);
    }
    write_entire_file(output, Translate.translate_generated(text, output));
}

FOOTER :: #string END
#scope_export
// C's `unsigned long`: 32 bits on Windows, 64 elsewhere.
#if OS == .WINDOWS C_Ulong :: u32; else C_Ulong :: u64;

#scope_file
#load "link.jai";
END
