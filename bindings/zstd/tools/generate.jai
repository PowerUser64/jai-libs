// Regenerates c/module.jai from vendor/include/. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// The headers are read with ZSTD_STATIC_LINKING_ONLY and ZDICT_STATIC_LINKING_ONLY, so the advanced API is bound too:
// it's safe here because the archive is linked statically and matches these headers exactly.
#import "Basic";
#import "String";
#import "File";
#import "Bindings_Generator";
Translate :: #import,dir "../../../tools/translate";   // the forms the official Jai compiler rejects, such as offset_of in the layout checks

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/zstd";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libzstd";
    else #if OS == .LINUX archive := "lib/linux-arm64/libzstd";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libzstd";
    else archive := "lib/macos-x64/libzstd";
    // The name carries a path on purpose: a bare name would also match a system libzstd.
    array_add(*o.libraries, .{ filename = archive, identifier = "zstd_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/zstd.h", "vendor/include/zdict.h", "vendor/include/zstd_errors.h");
    array_add(*o.extra_clang_arguments, "-DZSTD_STATIC_LINKING_ONLY", "-DZDICT_STATIC_LINKING_ONLY");
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    if !generate_bindings(o, "c/module.jai") exit(1);
    fix_ternaries("c/module.jai");
    fix_constants("c/module.jai");
    Translate.translate_generated_file("c/module.jai");
}

// The generator copies C's `?:` in macro constants, which Jai spells `ifx`. zstd has one, ZSTD_HASHLOG_MAX; any other
// stops this script, so that a new one is looked at rather than broken.
fix_ternaries :: (path: string) {
    text, ok := read_entire_file(path);
    if !ok {
        print("cannot read %\n", path);
        exit(1);
    }
    FROM :: "ZSTD_HASHLOG_MAX :: (ZSTD_WINDOWLOG_MAX < 30) ? ZSTD_WINDOWLOG_MAX : 30;";
    FROM_045 :: "ZSTD_HASHLOG_MAX :: ifx (ZSTD_WINDOWLOG_MAX < 30) then ZSTD_WINDOWLOG_MAX else 30;";   // 0.45.0's generator writes the ifx itself
    // An int in C. Without a cast, two whole numbers in an ifx have another type on the official compiler.
    TO :: "ZSTD_HASHLOG_MAX :: cast(s32) (ifx ZSTD_WINDOWLOG_MAX < 30 then ZSTD_WINDOWLOG_MAX else 30);";
    if !contains(text, FROM) && !contains(text, FROM_045) {
        print("expected ZSTD_HASHLOG_MAX with a choice between two numbers\n");
        exit(1);
    }
    text = replace(text, FROM, TO);
    text = replace(text, FROM_045, TO);
    for line: split(text, "\n") {
        code := line;
        comment := find_index_from_left(code, "//");
        if comment >= 0 code.count = comment;
        if contains(code, " ? ") {
            print("an unconverted ternary in %: %\n", path, line);
            exit(1);
        }
    }
    write_entire_file(path, text);
}

// Two constants that are errors once a compiler looks at them, which Jacket does only where they're used.
// ZSTD_SRCSIZEHINT_MAX is C's INT_MAX, written as S32_MAX, which is in Math. ZSTD_defaultCMem has two null procedures and a
// null pointer, written as zeros.
fix_constants :: (path: string) {
    text, ok := read_entire_file(path);
    if !ok {
        print("cannot read %\n", path);
        exit(1);
    }
    FROM :: "ZSTD_defaultCMem: ZSTD_customMem : .{(0), (0), (0)};";
    if !contains(text, FROM) {
        print("expected \"%\" in the output\n", FROM);
        exit(1);
    }
    text = replace(text, FROM, "ZSTD_defaultCMem: ZSTD_customMem : .{};");
    write_entire_file(path, tprint("#import \"Math\";\n\n%", text));
}
