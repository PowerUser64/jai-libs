// Regenerates c/module.jai from vendor/include/sodium.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// libsodium's headers use `size_t` and `unsigned long long`, never `long` or `wchar_t`, so one module fits every
// platform. Names keep their C spelling (`crypto_box_easy`), as in libsodium's documentation.
#import "Basic";
#import "File";
#import "String";
#import "Bindings_Generator";
Translate :: #import,dir "../../../tools/translate";   // the forms the official Jai compiler rejects, such as `#align` on a procedure-typed field

OUTPUT :: "c/module.jai";

// The header's `extern` globals. The generator drops `extern`, which would make them new, zeroed Jai variables, so
// the footer points them at the archive.
EXTERN_GLOBALS :: string.["randombytes_sysrandom_implementation", "randombytes_internal_implementation"];

visitor :: (decl: *Declaration, parent: *Declaration) -> Declaration_Visit_Result {
    if !parent && decl.kind == .DECLARATION && array_find(EXTERN_GLOBALS, decl.name) {
        decl.decl_flags |= .OMIT_FROM_OUTPUT; // written in the footer
        found_globals += 1;
    }
    return .RECURSE;
}

found_globals := 0;

FOOTER :: #string END
#scope_export
randombytes_internal_implementation: randombytes_implementation #elsewhere sodium_lib;
randombytes_sysrandom_implementation: randombytes_implementation #elsewhere sodium_lib;

#scope_file
#load "link.jai";
END

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/sodium";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libsodium";
    else #if OS == .LINUX archive := "lib/linux-arm64/libsodium";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libsodium";
    else archive := "lib/macos-x64/libsodium";
    // The name carries a path on purpose: a bare name would also match a system libsodium.
    array_add(*o.libraries, .{ filename = archive, identifier = "sodium_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.include_paths, "vendor/include/sodium");
    array_add(*o.source_files, "vendor/include/sodium.h");
    o.generate_compile_time_struct_checks = false;
    o.try_to_preserve_comments = false;
    o.visitor = visitor;
    o.footer = FOOTER;
    if !generate_bindings(o, OUTPUT) exit(1);
    {
        text, ok := read_entire_file(OUTPUT);
        if !ok exit(1);
        if !write_entire_file(OUTPUT, Translate.translate_generated(type_constants(text), OUTPUT)) exit(1);
    }
    if found_globals != EXTERN_GLOBALS.count {
        print("error: expected % extern globals, found %; check the headers\n", EXTERN_GLOBALS.count, found_globals);
        exit(1);
    }
    print("wrote %\n", OUTPUT);
}

// Limits that are unsigned in C and that the generator writes without a type. A variable made from one would be an s64, which a u64 parameter doesn't take.
UNSIGNED_CONSTANTS :: string.[
    "u64 crypto_aead_chacha20poly1305_IETF_MESSAGEBYTES_MAX", "u64 crypto_stream_chacha20_IETF_MESSAGEBYTES_MAX", "u64 crypto_pwhash_BYTES_MAX",
    "u64 crypto_pwhash_argon2i_MEMLIMIT_MAX", "u64 crypto_pwhash_argon2id_MEMLIMIT_MAX",
    "u32 crypto_box_curve25519xsalsa20poly1305_ZEROBYTES", "u32 crypto_secretbox_xsalsa20poly1305_ZEROBYTES",
];

type_constants :: (text: string) -> string {
    lines := split(text, "\n");
    for constant: UNSIGNED_CONSTANTS {
        type := slice(constant, 0, 3);
        name := slice(constant, 4, constant.count - 4);
        done := false;
        for * line: lines {
            found, left, rest := split_from_left(line.*, " :: ");
            if !found || left != name continue;
            end := find_index_from_left(rest, ";");
            if end <= 0 || !is_digit(rest[0]) break;
            line.* = tprint("% :: cast(%) (%)%", name, type, slice(rest, 0, end), slice(rest, end, rest.count - end));
            done = true;
            break;
        }
        if !done {
            print("expected % as a plain number in the output\n", name);
            exit(1);
        }
    }
    return join(..lines, separator = "\n");
}
