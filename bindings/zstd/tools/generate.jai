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
#load "../../../tools/reserved_names.jai";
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
    raw := Translate.raw_output();
    if !generate_bindings(o, raw) exit(1);
    fix_ternaries(raw);
    fix_constants(raw);
    rename_reserved_names_in_file(raw);
    Translate.write_generated_from("c/module.jai", raw);
}

// C's `?:` in macro constants is `ifx` in Jai, which the official compiler doesn't take in a constant: "Declaration claims to be constant, but
// uses an expression that is not constant" (round 10). zstd has one, ZSTD_HASHLOG_MAX, written here as the number it comes to. Another one, or
// a `?:` that the generator leaves as it is, stops this script, so that it's looked at rather than broken.
fix_ternaries :: (path: string) {
    text, ok := read_entire_file(path);
    if !ok {
        print("cannot read %\n", path);
        exit(1);
    }
    FROM :: "ZSTD_HASHLOG_MAX :: ifx (ZSTD_WINDOWLOG_MAX < 30) then ZSTD_WINDOWLOG_MAX else 30;";
    if !contains(text, FROM) {
        print("expected \"%\" in the output\n", FROM);
        exit(1);
    }
    // An int in C.
    text = replace(text, FROM, tprint("ZSTD_HASHLOG_MAX: s32 : %;", min(constant_number(text, "ZSTD_WINDOWLOG_MAX"), 30)));
    for line: split(text, "\n") {
        code := line;
        comment := find_index_from_left(code, "//");
        if comment >= 0 code.count = comment;
        if contains(code, " ? ") {
            print("an unconverted ternary in %: %\n", path, line);
            exit(1);
        }
        if contains(code, " :: ") && contains(code, "ifx ") {
            print("an ifx in a constant in %: %\n", path, line);
            exit(1);
        }
    }
    write_entire_file(path, text);
}

// The value of `NAME :: 123;` in the generated text.
constant_number :: (text: string, name: string) -> int {
    for line: split(text, "\n") {
        start := tprint("% :: ", name);
        if !begins_with(line, start) continue;
        value, ok := string_to_int(slice(line, start.count, line.count - start.count));
        if ok return value;
    }
    print("expected a whole number for % in the output\n", name);
    exit(1);
    return 0;
}

// Two constants that are errors once a compiler looks at them, which Jacket does only where they're used.
// ZSTD_SRCSIZEHINT_MAX is C's INT_MAX, written as S32_MAX, a name of another module: it's written as the number, with the same type.
// ZSTD_defaultCMem has two null procedures and a null pointer, written as zeros.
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
    INT_MAX_FROM :: "ZSTD_SRCSIZEHINT_MAX :: S32_MAX;";
    if !contains(text, INT_MAX_FROM) {
        print("expected \"%\" in the output\n", INT_MAX_FROM);
        exit(1);
    }
    text = replace(text, INT_MAX_FROM, "ZSTD_SRCSIZEHINT_MAX: s32 : 2147483647;");
    if contains(text, "S32_MAX") || contains(text, "S64_MAX") || contains(text, "U32_MAX") || contains(text, "U64_MAX") {
        print("a limit by a name that this module doesn't declare in %\n", path);
        exit(1);
    }
    write_entire_file(path, text);
}
