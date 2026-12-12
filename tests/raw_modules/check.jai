// Every binding imports its raw module so that a program's own `#import "library/c"` gives the same types, on both compilers: see "The raw
// module" in docs/MAKING_BINDINGS.md. From the repository's root, with blake3's and zstd's archives there (`jaic build.jai -interp -- libs blake3 zstd`):
//   jaic tests/raw_modules/check.jai -interp
//
// On Jacket a module is the same by name and by file, so nothing here could fail if a program simply imported both. What makes the difference
// visible is a second copy of the raw module, first on the import path: then by name and by file are two modules, as they always are on the official
// compiler. Each check with such a copy is also made with the old form, `C :: #import,file "c/module.jai";`, and must fail.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";

failures := 0;
checks := 0;
root: string;
work: string;
last_output: string; // what the last program or its compiler said, for a check that fails

note :: (text: string) -> string {
    last_output = copy_string(trim(text));
    return last_output;
}

check :: (ok: bool, what: string, args: ..Any) {
    checks += 1;
    if !ok failures += 1;
    print("%  %\n", ifx ok then "ok  " else "FAIL", tprint(what, ..args));
    if !ok print("      %\n", last_output);
}

write :: (path: string, text: string) {
    make_directory_if_it_does_not_exist(path_strip_filename(path), recursive = true);
    if !write_entire_file(path, text) { print("can't write %\n", path); exit(1); }
}

text_of :: (path: string) -> string {
    text, ok := read_entire_file(path);
    if !ok { print("can't read %\n", path); exit(1); }
    return text;
}

// Compiles and runs a program in `cwd`. Returns what it printed, or what the compiler said.
build_and_run :: (program: string, cwd: string, import_path: ..string) -> output: string, ok: bool {
    out := tprint("%/out", work);
    make_directory_if_it_does_not_exist(out, recursive = true);
    #if OS == .WINDOWS exe := tprint("%/program.exe", out); else exe := tprint("%/program", out);
    if file_exists(exe) file_delete(exe);
    command: [..] string;
    array_add(*command, "jaic", tprint("%/tests/raw_modules/compile.jai", root), "-", program, out);
    array_add(*command, ..import_path);
    compiled, said, errors := run_command(..command, working_directory = cwd, capture_and_return_output = true);
    if compiled.exit_code != 0 || !file_exists(exe) return note(tprint("%\n%", said, errors)), false;
    ran, printed, more := run_command(exe, working_directory = cwd, capture_and_return_output = true);
    return note(tprint("% %", printed, more)), ran.exit_code == 0;
}

// A program that makes a handle with the library and passes it to the raw module it imports itself.
BLAKE3_PROGRAM :: #string END
#import "Basic";
LIBRARY_IMPORT
Raw :: RAW_IMPORT
main :: () {
    h: Hasher;
    update(*h, "hel");
    Raw.hasher_update(*h.state, "lo".data, 2);
    print("%\n", equal(finalize(*h), hash("hello")));
}
END

ZSTD_PROGRAM :: #string END
#import "Basic";
LIBRARY_IMPORT
Raw :: RAW_IMPORT
main :: () {
    c := open_compressor();
    defer close(*c);
    print("%\n", Raw.ZSTD_isError(Raw.ZSTD_CCtx_reset(c.handle, .ZSTD_reset_session_only)) == 0);
}
END

// Uses the library and nothing raw.
BLAKE3_ALONE :: #string END
#import "Basic";
LIBRARY_IMPORT
main :: () { print("%\n", equal(hash(""), hash(""))); }
END

filled :: (program: string, library: string, raw := "") -> string {
    return replace(replace(program, "LIBRARY_IMPORT", library), "RAW_IMPORT", raw);
}

ZSTD_ALONE :: #string END
#import "Basic";
LIBRARY_IMPORT
main :: () {
    c := open_compressor();
    defer close(*c);
    print("%\n", c.handle != null);
}
END

copy_tree :: (from: string, to: string) {
    made, out, err := run_command("cp", "-R", from, to, capture_and_return_output = true);
    if made.exit_code != 0 { print("can't copy %: %\n", from, err); exit(1); }
}

try_library :: (name: string, program: string, alone: string) {
    bindings := tprint("%/bindings", root);
    by_name  := tprint("#import \"%\";", name);
    raw_name := tprint("#import \"%/c\";", name);
    passes := tprint("%/app/%_passes.jai", work, name);
    write(passes, filled(program, by_name, raw_name));

    said, ok := build_and_run(passes, work, bindings);
    check(ok && contains(said, "true"), "%: by name, its handle passes to the program's own \"%/c\"", name, name);

    // As the official compiler sees it: the module by name isn't the one by file.
    copy := tprint("%/a copy", work);
    make_directory_if_it_does_not_exist(tprint("%/%", copy, name), recursive = true);
    copy_tree(tprint("%/%/c", bindings, name), tprint("%/%/c", copy, name));
    copy_tree(tprint("%/%/lib", bindings, name), tprint("%/%/lib", copy, name));
    said, ok = build_and_run(passes, work, copy, bindings);
    check(ok && contains(said, "true"), "%: the same where by name and by file are two modules", name);
    said, ok = build_and_run(passes, tprint("%/app", work), "../a copy", bindings);
    check(ok && contains(said, "true"), "%: the same with a relative import path with a space in it", name);

    // The old form, in the same place, must fail, or the two checks above show nothing.
    old := tprint("%/old", work);
    make_directory_if_it_does_not_exist(old, recursive = true);
    copy_tree(tprint("%/%", bindings, name), tprint("%/%", old, name));
    write(tprint("%/%/raw.jai", old, name), "#scope_module\nC :: #import,file \"c/module.jai\";\n");
    said, ok = build_and_run(passes, work, copy, old);
    check(!ok && contains(said, "does not match") , "%: with `C :: #import,file` instead, the handle doesn't pass", name);

    // By folder, with no import path that has it.
    deps := tprint("%/app/deps", work);
    make_directory_if_it_does_not_exist(deps, recursive = true);
    copy_tree(tprint("%/%", bindings, name), tprint("%/%", deps, name));
    folder := tprint("%/app/%_folder.jai", work, name);
    write(folder, filled(program, tprint("#import,dir \"deps/%\";", name), tprint("#import,dir \"deps/%/c\";", name)));
    said, ok = build_and_run(folder, work);
    check(ok && contains(said, "true"), "%: imported by folder, its handle passes to the program's own \"deps/%/c\"", name, name);

    // Another version's raw module, ahead of the library on the import path: the library must keep its own, and not be built from two versions.
    other := tprint("%/another version", work);
    write(tprint("%/%/c/module.jai", other, name), "VERSION_NUMBER :: 0;\n");
    program_alone := tprint("%/app/%_alone.jai", work, name);
    write(program_alone, filled(alone, by_name));
    said, ok = build_and_run(program_alone, work, other, bindings);
    check(ok && contains(said, "true"), "%: another version's raw module on the import path isn't taken", name);
}

// What a release asset holds, in a modules folder with nothing else.
try_package :: () {
    made, out, err := run_command("jaic", "tools/package.jai", "-exe", tprint("%/package", work), working_directory = root, capture_and_return_output = true);
    if made.exit_code != 0 { check(false, "the packing tool builds: %", err); return; }
    #if OS == .LINUX platform := ifx CPU == .X64 then "linux-x64" else "linux-arm64";
    else             platform := ifx CPU == .X64 then "macos-x64" else "macos-arm64";
    packed, out2, err2 := run_command(tprint("%/package", work), tprint("%/assets", work), "blake3", platform, tprint("bindings/blake3/lib/%", platform), working_directory = root, capture_and_return_output = true);
    modules := tprint("%/my modules", work);
    make_directory_if_it_does_not_exist(modules, recursive = true);
    unpacked, out3, err3 := run_command("tar", "-xzf", tprint("%/assets/blake3-%.tar.gz", work, platform), "-C", modules, capture_and_return_output = true);
    if packed.exit_code != 0 || unpacked.exit_code != 0 { check(false, "blake3's package is made and unpacked: % %", err2, err3); return; }
    check(file_exists(tprint("%/blake3/raw.jai", modules)), "blake3's package holds raw.jai");
    said, ok := build_and_run(tprint("%/app/blake3_passes.jai", work), work, modules);
    check(ok && contains(said, "true"), "blake3's package: its handle passes to the program's own \"blake3/c\"");
}

// The same file in every binding but for the name, loaded by module.jai, and no other way to the raw module.
check_files :: () {
    template := replace(text_of(tprint("%/bindings/blake3/raw.jai", root)), "blake3/c", "NAME/c");
    Names :: struct { list: [..] string; }
    names: Names;
    visit_files(tprint("%/bindings", root), false, *names, (entry: *File_Visit_Info, names: *Names) {
        if entry.is_directory array_add(*names.list, copy_string(entry.short_name));
    }, visit_directories = true);
    count := 0;
    for names.list {
        folder := tprint("%/bindings/%", root, it);
        if !file_exists(tprint("%/c/module.jai", folder)) continue;
        count += 1;
        module := text_of(tprint("%/module.jai", folder));
        if !file_exists(tprint("%/raw.jai", folder)) { check(false, "% has no raw.jai", it); continue; }
        same := replace(text_of(tprint("%/raw.jai", folder)), tprint("%/c", it), "NAME/c") == template;
        if !same || !contains(module, "#load \"raw.jai\";") || contains(module, "#import,file \"c/module.jai\"")
            check(false, "%: raw.jai is blake3's but for the name, and module.jai loads it and doesn't import the raw module itself", it);
    }
    check(count >= 28, "% bindings with a raw module have the same raw.jai, but for the name", count);
}

main :: () {
    root = copy_string(get_absolute_path(tprint("%../..", #filepath)));
    work = copy_string(tprint("%/.build/raw_modules", root));
    // A copy left from an earlier run could differ from the library, and then it's right not to take it.
    if file_exists(work) delete_directory_tree(work);
    if file_exists(work) { print("can't delete %\n", work); exit(1); }
    make_directory_if_it_does_not_exist(work, recursive = true);
    check_files();
    try_library("blake3", BLAKE3_PROGRAM, BLAKE3_ALONE);
    try_library("zstd", ZSTD_PROGRAM, ZSTD_ALONE);
    #if OS != .WINDOWS try_package();
    print("%, % checks, % failures\n", ifx failures then "FAILED" else "OK", checks, failures);
    if failures exit(1);
}
