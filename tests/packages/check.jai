// Tests the packages themselves, on the platform it runs on, with no checkout of this repository involved:
//   jaic check.jai -interp -- <folder holding the downloaded assets> <platform> <empty scratch folder>
// Give absolute paths: -interp starts in this file's folder.
// Every package for this platform, and every platform-independent one, is unpacked from both its .tar.gz and its .zip into
// empty folders. The two must hold the same files. Then a small program is compiled against the unpacked package and run:
// the program in this folder named for the library if there is one, else the first example its manifest runs (the copy
// shipped in the package). The all-libraries package runs all_libraries.jai, which must import every library in it.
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

list_files :: (root: string) -> [] string {
    files: [..] string;
    collect :: (info: *File_Visit_Info, files: *[..] string) { array_add(files, copy_string(info.full_name)); }
    visit_files(root, true, *files, collect);
    for * files it.* = slice(it.*, root.count, it.count - root.count);
    quick_sort(files, compare_strings);
    return files;
}

same_trees :: (a: string, b: string, name: string) -> bool {
    left := list_files(a);
    right := list_files(b);
    if left.count != right.count { fail("% : .tar.gz has % files, .zip has %", name, left.count, right.count); return false; }
    for left {
        if it != right[it_index] { fail("%: .tar.gz has %, .zip has %", name, it, right[it_index]); return false; }
        x, x_ok := read_entire_file(tprint("%/%", a, it));
        y, y_ok := read_entire_file(tprint("%/%", b, it));
        same := x_ok && y_ok && x == y;
        free(x); free(y);
        if !same { fail("%: % differs between .tar.gz and .zip", name, it); return false; }
    }
    print("ok    % : .tar.gz and .zip hold the same % files\n", name, left.count);
    return true;
}

// The first example the library's own manifest runs isn't in the package (the manifest is left out), so these name them.
#load "programs.jai";

compile_and_run :: (name: string, source: string, import_dir: string, work: string, check_dir: string, cwd: string) {
    make_directory_if_it_does_not_exist(work, recursive = true);
    #if OS == .WINDOWS exe := tprint("%/check.exe", work); else exe := tprint("%/check", work);
    if !run_quiet(tprint("% builds %", name, path_filename(source)), "jaic", source, "-import_dir", import_dir, "-exe", exe, cwd = cwd) return;
    // From the library's folder, as build.jai does: some examples write under examples/.
    run_quiet(tprint("% runs %", name, path_filename(source)), exe, cwd = cwd);
    checks += 1;
}

check_licenses :: (root: string, name: string) {
    visit :: (info: *File_Visit_Info, found: *bool) {
        if info.is_directory && info.short_name != "." {
            if file_exists(tprint("%/module.jai", info.full_name)) && !file_exists(tprint("%/LICENSE", info.full_name)) && !file_exists(tprint("%/LICENSE.md", info.full_name)) {
                print("FAIL  no LICENSE in %\n", info.full_name);
                found.* = false;
            }
        }
    }
    ok := true;
    visit_files(root, false, *ok, visit, visit_files = false, visit_directories = true);
    if !ok array_add(*failures, tprint("% is missing a license", name));
}

main :: () {
    args := get_command_line_arguments();
    arguments: [..] string;
    for args if it_index > 0 && it != "--" array_add(*arguments, it);
    if arguments.count != 3 { print("usage: check.jai -interp -- <assets> <platform> <scratch>\n"); exit(2); }
    assets := get_absolute_path(arguments[0]);
    platform := arguments[1];
    scratch := arguments[2];
    make_directory_if_it_does_not_exist(scratch, recursive = true);
    scratch = get_absolute_path(scratch);
    here := #filepath;

    names: [..] string;
    collect :: (info: *File_Visit_Info, names: *[..] string) {
        if ends_with(info.short_name, ".tar.gz") array_add(names, copy_string(slice(info.short_name, 0, info.short_name.count - ".tar.gz".count)));
    }
    visit_files(assets, false, *names, collect);
    quick_sort(names, compare_strings);
    if !names.count { print("no packages in %\n", assets); exit(1); }

    packages := 0;
    for package: names {
        is_platform := ends_with(package, tprint("-%", platform));
        if !is_platform && !ends_with(package, "-any") continue;
        packages += 1;
        print("\n== % ==\n", package);
        from_tar := tprint("%/%/tar", scratch, package);
        from_zip := tprint("%/%/zip", scratch, package);
        if !unpack(tprint("%/%.tar.gz", assets, package), from_tar) continue;
        if !file_exists(tprint("%/%.zip", assets, package)) { fail("% has no .zip", package); continue; }
        if !unpack(tprint("%/%.zip", assets, package), from_zip) continue;
        same_trees(from_tar, from_zip, package);
        root := tprint("%/%", from_tar, package);
        zip_root := tprint("%/%", from_zip, package);
        if !file_exists(tprint("%/README.txt", root)) fail("% has no README.txt", package);
        check_licenses(root, package);

        if begins_with(package, "jai-libs-all-") {
            check_bundle_imports(root, here);
            // Both formats: the bundle is the package most people will take.
            compile_and_run(tprint("% (tar.gz)", package), tprint("%/all_libraries.jai", here), root, tprint("%/%/run_tar", scratch, package), here, scratch);
            compile_and_run(tprint("% (zip)", package), tprint("%/all_libraries.jai", here), zip_root, tprint("%/%/run_zip", scratch, package), here, scratch);
            continue;
        }
        lib := package;
        if is_platform lib = slice(package, 0, package.count - platform.count - 1);
        else lib = slice(package, 0, package.count - "-any".count);
        if ends_with(lib, "-GPL") lib = slice(lib, 0, lib.count - "-GPL".count);
        own := tprint("%/%.jai", here, lib);
        source := ifx file_exists(own) then own else tprint("%/%/examples/%.jai", root, lib, first_program(lib));
        compile_and_run(package, source, root, tprint("%/%/run", scratch, package), here, tprint("%/%", root, lib));
        // A real plugin, linking the ahead-of-time DSP that comes with the package.
        if lib == "audio-plugin" {
            run_quiet("audio-plugin builds the Faust reverb plugin", "jaic", "examples/faust_reverb/build.jai", "-import_dir", "..", cwd = tprint("%/%", root, lib));
        }
        // One library is built from each format, as well as every package being compared file by file.
        if lib == "zstd" {
            source = ifx file_exists(own) then own else tprint("%/%/examples/%.jai", zip_root, lib, first_program(lib));
            compile_and_run(tprint("% (zip)", package), source, zip_root, tprint("%/%/run_zip", scratch, package), here, tprint("%/%", zip_root, lib));
        }
    }
    print("\n% packages, % programs built and run, on %\n", packages, checks, platform);
    if !packages { print("no packages for %\n", platform); exit(1); }
    if failures.count {
        print("% FAILED:\n", failures.count);
        for failures print("  %\n", it);
        exit(1);
    }
    print("ALL PASSED\n");
}

// all_libraries.jai must import every library in the bundle, so that a new one can't be left out by accident.
check_bundle_imports :: (root: string, here: string) {
    source, ok := read_entire_file(tprint("%/all_libraries.jai", here));
    if !ok { fail("no all_libraries.jai"); return; }
    names: [..] string;
    visit :: (info: *File_Visit_Info, names: *[..] string) { if info.is_directory array_add(names, copy_string(info.short_name)); }
    visit_files(root, false, *names, visit, visit_files = false, visit_directories = true);
    for names {
        if !contains(source, tprint("#import \"%\"", it)) fail("all_libraries.jai doesn't import %, which the bundle holds", it);
    }
    if contains(source, "staffpad") fail("all_libraries.jai mentions the GPL port");
    if array_find(names, "staffpad-timestretch") fail("the bundle holds the GPL port");
    print("ok    the bundle's % libraries are all imported by all_libraries.jai\n", names.count);
}
