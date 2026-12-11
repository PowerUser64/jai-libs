// Regenerates c/module.jai from vendor/include/ebur128.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// The header uses `unsigned long` for sample rates and durations, which is 64 bits on Linux and macOS but 32 on
// Windows. Those are rewritten as `C_Ulong`, which the footer defines per platform, so one file fits every target.
#import "Basic";
#import "File";
#import "String";
#import "Bindings_Generator";
Translate :: #import,dir "../../../tools/translate";   // the forms the official Jai compiler rejects, such as offset_of in the layout checks

OUTPUT :: "c/module.jai";

// Every `unsigned long` in ebur128.h, as the generator spells it on a 64-bit Unix host.
UNSIGNED_LONGS :: string.[
    "samplerate: u64", // ebur128_state, ebur128_init, ebur128_change_parameters
    "window: u64", // ebur128_set_max_window, ebur128_loudness_window
    "history: u64", // ebur128_set_max_history
];

EXPECTED_REPLACEMENTS :: 6;

FOOTER :: #string END
#scope_export
#if OS == .WINDOWS C_Ulong :: u32; // C's unsigned long
else               C_Ulong :: u64;

#scope_file
#load "link.jai";
END

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/ebur128";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libebur128";
    else #if OS == .LINUX archive := "lib/linux-arm64/libebur128";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libebur128";
    else archive := "lib/macos-x64/libebur128";
    #if OS == .WINDOWS #assert false "generate on a 64-bit Unix host: the unsigned long rewrite below expects u64";
    // The name carries a path on purpose: a bare name would also match a system libebur128.
    array_add(*o.libraries, .{ filename = archive, identifier = "ebur128_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/ebur128.h");
    o.footer = FOOTER;
    if !generate_bindings(o, OUTPUT) exit(1);

    text, ok := read_entire_file(OUTPUT);
    if !ok {
        print("error: cannot read %\n", OUTPUT);
        exit(1);
    }
    replaced := 0;
    for UNSIGNED_LONGS {
        count := 0;
        text, count = replace(text, it, tprint("%C_Ulong", slice(it, 0, it.count - 3)));
        replaced += count;
    }
    if replaced != EXPECTED_REPLACEMENTS {
        print("error: expected % unsigned longs in %, found %; check the header for new ones\n", EXPECTED_REPLACEMENTS, OUTPUT, replaced);
        exit(1);
    }
    if !write_entire_file(OUTPUT, Translate.translate_generated(text, OUTPUT)) {
        print("error: cannot write %\n", OUTPUT);
        exit(1);
    }
    print("wrote %, with % unsigned longs as C_Ulong\n", OUTPUT, replaced);
}
