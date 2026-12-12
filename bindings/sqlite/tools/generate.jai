// Regenerates c/module.jai from vendor/include/sqlite3.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// sqlite3.h uses `long` only in sqlite3_win32_*, which the Unix archive lacks, so they are dropped and one module is
// right for every platform.
#import "Basic";
#import "String";
#import "File";
#import "Bindings_Generator";
Translate :: #import,dir "../../../tools/translate";   // the forms the official Jai compiler rejects, such as `#align` on a procedure-typed field

visitor :: (decl: *Declaration, parent: *Declaration) -> Declaration_Visit_Result {
    // The generator drops `extern` from globals, which would make them new, zeroed Jai variables (guide 2.5).
    // sqlite3_version is a `const char[]`, not a pointer; it is declared by hand in the footer so it keeps its address.
    if !parent && decl.kind == .DECLARATION {
        if decl.name == "sqlite3_version" || decl.name == "sqlite3_temp_directory" || decl.name == "sqlite3_data_directory" {
            decl.decl_flags |= .OMIT_FROM_OUTPUT;
        }
    }
    return .RECURSE;
}

FOOTER :: #string END
#scope_export
// Hand-written: what the generator cannot express (guide 2.5).
version: [1] u8 #elsewhere sqlite3_lib "sqlite3_version";    // Really `const char[]`: use `version.data`.
temp_directory: *u8 #elsewhere sqlite3_lib "sqlite3_temp_directory";
data_directory: *u8 #elsewhere sqlite3_lib "sqlite3_data_directory";

// What C has as constants. A cast to a procedure type is no constant for the official compiler.
STATIC    :: () -> destructor_type { return null; }                                // The memory stays as it is: SQLite doesn't copy it.
TRANSIENT :: () -> destructor_type { return cast(destructor_type) cast(*void) -1; }    // SQLite copies it before the call returns.

// vec1, the vector-search extension built into the same archive (tools/build_libs.jai). Its entry point, for
// `auto_extension`; `sqlite/vector` wraps it. A program that never calls it links none of vec1.
vec1_init :: (db: *sqlite3, error_message: **u8, api: *void) -> s32 #c_call #foreign sqlite3_lib "sqlite3_vec1_init";

#scope_file
#load "link.jai";
END

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/sqlite3";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libsqlite3";
    else #if OS == .LINUX archive := "lib/linux-arm64/libsqlite3";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libsqlite3";
    else archive := "lib/macos-x64/libsqlite3";
    // The name carries a path on purpose: a bare name would also match a system libsqlite3.
    array_add(*o.libraries, .{filename = archive, identifier = "sqlite3_lib"});
    o.generate_library_declarations = false;     // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/sqlite3.h");
    array_add(*o.strip_prefixes, "sqlite3_");
    array_add(*o.strip_prefixes, "SQLITE_");
    o.generate_compile_time_struct_checks = false;   // 0.44.0 writes checks for nested structs that do not compile.
    o.try_to_preserve_comments = false;              // The header's long comments are on sqlite.org, and they lint badly.
    o.visitor = visitor;
    o.footer = FOOTER;
    raw := Translate.raw_output();
    if !generate_bindings(o, raw) exit(1);
    {
        text, ok := read_entire_file(raw);
        if !ok exit(1);
        // C's `((sqlite3_destructor_type)0)` and `((sqlite3_destructor_type)-1)` are procedures in the footer.
        text = expect_replace(text, "STATIC :: cast(destructor_type) 0x0;\n", "");
        text = expect_replace(text, "TRANSIENT :: cast,trunc(destructor_type) -1;\n", "");
        Translate.write_generated("c/module.jai", text);
    }
}

expect_replace :: (text: string, old: string, new: string) -> string {
    if !contains(text, old) {
        print("generate.jai: expected to find: %\n", old);
        exit(1);
    }
    return replace(text, old, new);
}
