// Every binding imports its raw module so that a program's own `#import "library/c"` gives the same types, on both compilers: see "The raw
// module" in docs/MAKING_BINDINGS.md. From the repository's root, with blake3's and zstd's archives there (`jaic build.jai -interp -- libs blake3 zstd`):
//   jaic tests/raw_modules/check.jai -interp
//
// On Jacket raw.jai always imports by file. The libraries as they are get a few checks here. The rest is about the other branch, for the official compiler, with copies of
// the libraries in which raw.jai takes that branch, and says while compiling which way it went. On Jacket a module is the same by name and by file if it's the same
// folder, so whether a program compiles says little about that. Where the right way is by name, a copy that always imports by file is tried too, and must be caught.
// An arrangement that worked when every binding imported by file has to go on working.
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
last_way: string;    // "name" or "file", as the last library compiled said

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
    last_way = "";
    if contains(said, "raw module by name") last_way = "name";
    if contains(said, "raw module by file") last_way = ifx last_way.count then "both" else "file";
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

ON_JACKET    :: "#if #exists(BUILD_OS) C";
SAYS_THE_WAY :: "\n#run Raw_Basic.print(\"raw module by %1\\n\", ifx raw_module_by_name_is_this_one(\"NAME/c\") then \"name\" else \"file\");\n";

// A copy of the library in <folder>/<name>, which says the way, with its own raw.jai or the form that always goes by file.
copy_library :: (name: string, folder: string, by_file := false) {
    make_directory_if_it_does_not_exist(folder, recursive = true);
    copy_tree(tprint("%/bindings/%", root, name), tprint("%/%", folder, name));
    raw := tprint("%/%/raw.jai", folder, name);
    text := text_of(raw);
    if !contains(text, ON_JACKET) { print("%: raw.jai has no \"%\"\n", name, ON_JACKET); exit(1); }
    text = replace(text, ON_JACKET, "#if false C");
    if by_file text = replace(text, "if real.count return real == ours;", "if real.count return false;");
    write(raw, tprint("%1%2", text, replace(SAYS_THE_WAY, "NAME", name)));
}

link :: (target: string, path: string) {
    made, out, err := run_command("ln", "-s", target, path, capture_and_return_output = true);
    if made.exit_code != 0 { print("can't link %: %\n", path, err); exit(1); }
}

try_library :: (name: string, program: string, alone: string) {
    at :: (path: string) -> string { return tprint("%/%", work, path); }
    raw_name := tprint("#import \"%/c\";", name);
    passes := at(tprint("app/%_passes.jai", name));
    write(passes, filled(program, tprint("#import \"%\";", name), raw_name));
    program_alone := at(tprint("app/%_alone.jai", name));
    write(program_alone, filled(alone, tprint("#import \"%\";", name)));

    // The library as it is.
    said, ok := build_and_run(passes, work, tprint("%/bindings", root));
    check(ok && contains(said, "true"), "%: its handle passes to the program's own \"%/c\"", name, name);

    copy_library(name, at("the libraries"));
    copy_library(name, at("old/the libraries"), by_file = true);
    libraries := at("the libraries");

    // Links: to the library, and to its raw module alone.
    for string.["", "old/"] {
        links := at(tprint("%links to libraries", it));
        raw_links := at(tprint("%links to raw modules/%", it, name));
        make_directory_if_it_does_not_exist(links, recursive = true);
        make_directory_if_it_does_not_exist(raw_links, recursive = true);
        link(at(tprint("%the libraries/%", it, name)), tprint("%/%", links, name));
        link(at(tprint("%the libraries/%/c", it, name)), tprint("%/c", raw_links));
    }

    // By name. A relative folder of the import path is taken from the folder of the file that the compiler was started with, here tests/raw_modules.
    By_Name :: struct { what: string; folders: [] string; relative: bool; }
    cases := By_Name.[
        .{"its handle passes to the program's own", .["the libraries"], false},
        .{"the same with a relative import path with a space in it", .["the libraries"], true},
        .{"the same with the library reached through a link", .["links to libraries"], false},
        .{"the same with its raw module also reached through a link, first on the import path", .["links to raw modules", "the libraries"], false},
    ];
    for c: cases {
        for old: string.["", "old/"] {
            folders: [..] string;
            for c.folders array_add(*folders, ifx c.relative then tprint("../../.build/raw_modules/%1%2", old, it) else at(tprint("%1%2", old, it)));
            said, ok := build_and_run(passes, work, ..folders);
            right := ok && contains(said, "true") && last_way == "name";
            if !old.count  check(right, "%: by name: %", name, c.what);
            else           check(!right && last_way == "file", "%: and the form that always goes by file is caught there", name);
        }
    }

    // By file: wherever the name leads to something else, or to nothing.
    deps := at("app/deps");
    copy_library(name, deps);
    folder := at(tprint("app/%_folder.jai", name));
    write(folder, filled(program, tprint("#import,dir \"deps/%\";", name), tprint("#import,dir \"deps/%/c\";", name)));
    by_file :: (name: string, what: string, program: string, folders: ..string) {
        said, ok := build_and_run(program, work, ..folders);
        check(ok && contains(said, "true") && last_way == "file", "%: by file: %", name, what);
    }
    by_file(name, "imported by folder, its handle passes to the program's own import by folder", folder);
    by_file(name, "the same with an identical copy on the import path", folder, libraries);

    other := at("another version");
    write(tprint("%/%/c/module.jai", other, name), "VERSION_NUMBER :: 0;\n");
    by_file(name, "another version's raw module is first on the import path", program_alone, other, libraries);

    one_file := at("a file");
    write(tprint("%/%/c.jai", one_file, name), "VERSION_NUMBER :: 0;\n");
    by_file(name, "a file c.jai is first on the import path", program_alone, one_file, libraries);
    both := at("a file beside the raw module");
    copy_library(name, both);
    write(tprint("%/%/c.jai", both, name), "VERSION_NUMBER :: 0;\n");
    by_file(name, "a file c.jai is beside the folder c", program_alone, both);

    empty := at("an empty folder");
    make_directory_if_it_does_not_exist(tprint("%/%/c", empty, name), recursive = true);
    by_file(name, "an empty folder c is first on the import path", program_alone, empty, libraries);

    // A copy of the raw module alone, first on the import path, is another module on both compilers. The library keeps its own, so it works, and the program's handle doesn't pass.
    copy := at("a copy");
    make_directory_if_it_does_not_exist(tprint("%/%", copy, name), recursive = true);
    copy_tree(tprint("%/bindings/%/c", root, name), tprint("%/%/c", copy, name));
    copy_tree(tprint("%/bindings/%/lib", root, name), tprint("%/%/lib", copy, name));
    by_file(name, "a copy of the raw module is first on the import path", program_alone, copy, libraries);
    said, ok = build_and_run(passes, work, copy, libraries);
    check(!ok && contains(said, "does not match") && last_way == "file", "%: and there its handle doesn't pass to the copy, as before", name);
}

// Two libraries in one program, for this system and for another, built by a metaprogram. A raw.jai that read files in #run broke the first on Jacket 0.45.0, and the
// second ended the compiler.
TWO_LIBRARIES :: #string END
#import "Basic";
Blake3 :: #import "blake3";
Zstd :: #import "zstd";
Raw_Blake3 :: #import "blake3/c";
main :: () {
    h: Blake3.Hasher;
    Raw_Blake3.hasher_update(*h.state, "".data, 0);
    c := Zstd.open_compressor();
    defer Zstd.close(*c);
    print("%\n", c.handle != null);
}
END

try_two :: () {
    program := tprint("%/app/two.jai", work);
    write(program, TWO_LIBRARIES);
    said, ok := build_and_run(program, work, tprint("%/bindings", root));
    check(ok && contains(said, "true"), "two libraries in one program");
    for string.["linux", "windows", "macos"] {
        compiled, out, errors := run_command("jaic", tprint("%/tests/raw_modules/compile.jai", root), "-", program, tprint("%/out", work), tprint("target=%", it), tprint("%/bindings", root), working_directory = work, capture_and_return_output = true);
        note(tprint("%\n%", out, errors));
        check(compiled.exit_code == 0, "two libraries in one program, type-checked for %", it);
    }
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
    try_two();
    #if OS != .WINDOWS try_package();
    print("%, % checks, % failures\n", ifx failures then "FAILED" else "OK", checks, failures);
    if failures exit(1);
}
