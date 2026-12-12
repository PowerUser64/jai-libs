// Tests the released packages themselves, on the platform it runs on, with no checkout of this repository involved:
//   jaic tests/packages/check.jai -exe .build/packages_check && .build/packages_check <folder from .github/index/fetch_platform.py> <platform> <empty scratch folder> [<folder from .github/index/make_all.py with this platform's archive>]
// Give absolute paths.
// For each library in the index: its file and those of the libraries it needs are unpacked into an empty folder, and a small
// program is compiled against them and run. That's the program in this folder named for the library if there is one, else the
// first example its manifest runs, the copy shipped in the package. Then every library but those kept apart goes in one
// folder, and all_libraries.jai, which must import each, runs against that. With the last argument, that folder is the one in the archive of all libraries, as people download it,
// and the program in its README is compiled and run as the README says: beside `modules`, with no import path.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";
#import "Sort";

failures: [..] string;
checks := 0;

fail :: (format: string, args: ..Any) {
    message := tprint(format, ..args);
    print("FAIL  %\n", message);
    array_add(*failures, copy_string(message));
}

run_quiet :: (what: string, args: ..string, cwd := "") -> bool {
    start := seconds_since_init();
    result, out, err := run_command(..args, working_directory = cwd, capture_and_return_output = true);
    ok := result.type == .EXITED && result.exit_code == 0;
    print("%  % (%s)\n", ifx ok then "ok  " else "FAIL", what, formatFloat(seconds_since_init() - start, trailing_width = 1));
    if !ok {
        print("%\n%\n", out, err);
        array_add(*failures, copy_string(what));
    }
    return ok;
}

unpack :: (asset: string, into: string) -> bool {
    make_directory_if_it_does_not_exist(into, recursive = true);
    // bsdtar, on Windows and macOS, reads both formats. GNU tar on Linux doesn't read zip.
    #if OS == .LINUX {
        if ends_with(asset, ".zip") return run_quiet(tprint("unzip %", path_filename(asset)), "unzip", "-q", asset, "-d", into);
    }
    return run_quiet(tprint("tar %", path_filename(asset)), "tar", "-xf", asset, "-C", into);
}

// The first example the library's own manifest runs: the manifest isn't in the package, so these name them.
#load "programs.jai";

compile_and_run :: (name: string, source: string, import_dir: string, work: string, check_dir: string, cwd: string) {
    make_directory_if_it_does_not_exist(work, recursive = true);
    #if OS == .WINDOWS exe := tprint("%/check.exe", work); else exe := tprint("%/check", work);
    if !run_quiet(tprint("% builds %", name, path_filename(source)), "jaic", source, "-import_dir", import_dir, "-exe", exe, cwd = cwd) return;
    // From the library's folder, as build.jai does: some examples write under examples/.
    run_quiet(tprint("% runs %", name, path_filename(source)), exe, cwd = cwd);
    checks += 1;
}

check_library_files :: (root: string, lib: string) {
    for string.["LICENSE", "README.md", "PACKAGE.txt", "module.jai"] {
        if !file_exists(tprint("%/%/%", root, lib, it)) fail("% has no %", lib, it);
    }
}

Entry :: struct {
    name: string;
    file: string;
    apart: bool;
    closure: [] string;   // the library and all it needs, on this platform
}

entry_named :: (entries: [] Entry, name: string) -> *Entry {
    for * entries if it.name == name return it;
    return null;
}

main :: () {
    args := get_command_line_arguments();
    arguments: [..] string;
    for args if it_index > 0 && it != "--" array_add(*arguments, it);
    if arguments.count != 3 && arguments.count != 4 { print("usage: packages_check <assets> <platform> <scratch> [<folder with the archive of all libraries>]\n"); exit(2); }
    assets := arguments[0];
    platform := arguments[1];
    scratch := arguments[2];
    make_directory_if_it_does_not_exist(scratch, recursive = true);
    here := #filepath;

    // <name> <file> <kept apart: 0 or 1> <the library and what it needs, comma-separated>
    listing, ok := read_entire_file(tprint("%/libraries.txt", assets));
    if !ok { print("no libraries.txt in %\n", assets); exit(1); }
    entries: [..] Entry;
    for line: split(listing, "\n") {
        fields := split(trim(line), " ");
        if fields.count != 4 continue;
        array_add(*entries, .{name = fields[0], file = fields[1], apart = fields[2] == "1", closure = split(fields[3], ",")});
    }
    if !entries.count { print("no libraries listed\n"); exit(1); }

    for entry: entries {
        print("\n== % ==\n", entry.name);
        root := tprint("%/%/modules", scratch, entry.name);
        unpacked := true;
        for entry.closure {
            other := entry_named(entries, it);
            if !other { fail("% needs %, which isn't in the index", entry.name, it); unpacked = false; continue; }
            if !unpack(tprint("%/%", assets, other.file), root) unpacked = false;
        }
        if !unpacked continue;
        check_library_files(root, entry.name);
        own := tprint("%/%.jai", here, entry.name);
        source := ifx file_exists(own) then own else tprint("%/%/examples/%.jai", root, entry.name, first_program(entry.name));
        compile_and_run(entry.name, source, root, tprint("%/%/run", scratch, entry.name), here, tprint("%/%", root, entry.name));
        // A real plugin, linking the ahead-of-time DSP that comes with the package.
        if entry.name == "audio-plugin" {
            run_quiet("audio-plugin builds the Faust reverb plugin", "jaic", "examples/faust_reverb/build.jai", "-import_dir", "..", cwd = tprint("%/%", root, entry.name));
        }
    }

    print("\n== every library in one program ==\n");
    together := tprint("%/all/modules", scratch);
    names: [..] string;
    for entries if !it.apart array_add(*names, it.name);
    if arguments.count == 4 {
        archive := tprint("%/jai-libs-%", arguments[3], platform);
        #if OS == .WINDOWS archive = tprint("%.zip", archive); else archive = tprint("%.tar.gz", archive);
        if unpack(archive, tprint("%/all", scratch)) check_archive(together, entries, scratch);
    } else {
        for entries if !it.apart unpack(tprint("%/%", assets, it.file), together);
    }
    check_all_imported(names, here);
    compile_and_run("all libraries", tprint("%/all_libraries.jai", here), together, tprint("%/all/run", scratch), here, scratch);

    print("\n% libraries, % programs built and run, on %\n", entries.count, checks, platform);
    if failures.count {
        print("% FAILED:\n", failures.count);
        for failures print("  %\n", it);
        exit(1);
    }
    print("ALL PASSED\n");
}

// What people download has every library in `modules`, but those kept apart for their license, which are in `modules-gpl`, and the program in its README works.
check_archive :: (modules: string, entries: [] Entry, scratch: string) {
    for string.["README.md", "VERSIONS.md", "LICENSES.md"] {
        if !file_exists(tprint("%/%", modules, it)) fail("the archive has no modules/%", it);
    }
    for entries {
        there := file_exists(tprint("%/%/PACKAGE.txt", modules, it.name));
        if it.apart {
            gpl := tprint("%/all/modules-gpl", scratch);
            if there fail("the archive has % in modules, and it's kept apart for its license", it.name);
            check_library_files(gpl, it.name);
            // Found when its folder is named.
            compile_and_run(it.name, tprint("%/%/examples/%.jai", gpl, it.name, first_program(it.name)), gpl, tprint("%/all/run-%", scratch, it.name), "", tprint("%/%", gpl, it.name));
        }
        if !it.apart {
            if !there fail("the archive has no %", it.name);
            else check_library_files(modules, it.name);
        }
    }
    readme, ok := read_entire_file(tprint("%/README.md", modules));
    if !ok return;
    readme = replace(readme, "\r\n", "\n");
    BEGIN :: "```jai\n";
    start := find_index_from_left(readme, BEGIN);
    if start < 0 { fail("the archive's README has no program"); return; }
    program := slice(readme, start + BEGIN.count, readme.count - start - BEGIN.count);
    end := find_index_from_left(program, "```");
    if end < 0 { fail("the program in the archive's README has no end"); return; }
    folder := tprint("%/all", scratch);
    if !write_entire_file(tprint("%/main.jai", folder), slice(program, 0, end)) { fail("can't write main.jai"); return; }
    #if OS == .WINDOWS exe := "main.exe"; else exe := "main";
    if !run_quiet("the README's program builds, beside modules and with no import path", "jaic", "main.jai", "-exe", exe, cwd = folder) return;
    run_quiet("the README's program runs", tprint("%/%", folder, exe), cwd = folder);
    checks += 1;
}

// all_libraries.jai must import every library not kept apart, so that a new one can't be left out by accident.
check_all_imported :: (names: [] string, here: string) {
    source, ok := read_entire_file(tprint("%/all_libraries.jai", here));
    if !ok { fail("no all_libraries.jai"); return; }
    for names {
        if !contains(source, tprint("#import \"%\"", it)) fail("all_libraries.jai doesn't import %, which the index holds", it);
    }
    if contains(source, "staffpad") fail("all_libraries.jai mentions the GPL port");
    print("ok    all_libraries.jai imports all % libraries\n", names.count);
}
