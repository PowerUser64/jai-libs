// Regenerates c/module.jai from vendor/include/git2.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// libgit2's public headers use fixed-size types (`int64_t` for times and offsets, `size_t`, `int`, `unsigned int`),
// never `long` or `wchar_t` in a declaration, so one module fits every platform. The one difference is the macro
// GIT_PATH_LIST_SEPARATOR, ';' on Windows and ':' elsewhere, which this binding doesn't use from here. Names keep
// their C spelling (`git_repository_open`), as in libgit2's documentation, and the header has no `extern` globals.
//
// The footer declares the wrappers in tools/git2_jai.c, which are compiled into the archive.
#import "Basic";
#import "File";
#import "String";
#import "Bindings_Generator";
Translate :: #import,dir "../../../tools/translate";   // the forms the official Jai compiler rejects, such as `#align` on a procedure-typed field

OUTPUT :: "c/module.jai";

FOOTER :: #string END
#scope_export

// From tools/git2_jai.c, compiled into the archive with libgit2: fixed-argument wrappers for the variadic
// git_libgit2_opts, and git_libgit2_init with the TLS library's own start-up.
git2_jai_init :: () -> s32 #c_call #foreign git2_lib;
git2_jai_set_ssl_cert_locations :: (file: *u8, path: *u8) -> s32 #c_call #foreign git2_lib;
git2_jai_set_search_path :: (level: s32, path: *u8) -> s32 #c_call #foreign git2_lib;
git2_jai_get_search_path :: (level: s32, out: *git_buf) -> s32 #c_call #foreign git2_lib;
git2_jai_set_owner_validation :: (enabled: s32) -> s32 #c_call #foreign git2_lib;
git2_jai_set_server_timeouts :: (connect_ms: s32, io_ms: s32) -> s32 #c_call #foreign git2_lib;

#scope_file
#load "link.jai";
END

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/git2";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libgit2";
    else #if OS == .LINUX archive := "lib/linux-arm64/libgit2";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libgit2";
    else archive := "lib/macos-x64/libgit2";
    // The name carries a path on purpose: a bare name would also match a system libgit2.
    array_add(*o.libraries, .{ filename = archive, identifier = "git2_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/git2.h");
    o.generate_compile_time_struct_checks = false;
    o.try_to_preserve_comments = false;
    o.footer = FOOTER;
    if !generate_bindings(o, OUTPUT) exit(1);
    {
        text, ok := read_entire_file(OUTPUT);
        if !ok exit(1);
        // The one constant in these headers that isn't the same everywhere: it separates paths as PATH does.
        text = expect_replace(text, "GIT_PATH_LIST_SEPARATOR :: 58;", "#if OS == .WINDOWS GIT_PATH_LIST_SEPARATOR :: #char \";\"; else GIT_PATH_LIST_SEPARATOR :: #char \":\";");
        if !write_entire_file(OUTPUT, Translate.translate_generated(text, OUTPUT)) exit(1);
    }
    print("wrote %\n", OUTPUT);
}

expect_replace :: (text: string, old: string, new: string) -> string {
    if !contains(text, old) {
        print("generate.jai: expected to find: %\n", old);
        exit(1);
    }
    return replace(text, old, new);
}
