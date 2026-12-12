// Checks that each binding's committed c/module.jai is what its tools/generate.jai writes. Maintainers and CI only.
//   jaic tools/check_generated.jai -interp                   every binding
//   jaic tools/check_generated.jai -interp -- ggml opus      these
// Use Jacket 0.45.0: another version's Bindings_Generator may write something else. It needs what the generators do, a C
// compiler, and the bindings' archives for this machine (`jaic build.jai -interp -- libs`), from which they read which symbols exist. The headers are in
// each vendor/include, so nothing is downloaded.
//
// It runs the generator in place, compares every file of the binding that git tracks, and puts back what was there.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "Sort";
#import "String";
#load "reserved_names.jai";

// Not regenerated yet: their committed files differ from what Jacket 0.45.0's generator writes. One that no longer differs must leave this list.
PENDING :: string.[];

File_Before :: struct { path: string; text: string; }

failures := 0;

main :: () {
    set_working_directory(tprint("%..", #filepath));
    args := get_command_line_arguments();
    names: [..] string;
    for array_view(args, 1) array_add(*names, it);
    if !names.count {
        visit_files("bindings", false, *names, (info: *File_Visit_Info, names: *[..] string) {
            if info.is_directory && file_exists(tprint("bindings/%/tools/generate.jai", info.short_name)) array_add(names, copy_string(info.short_name));
        }, visit_files = false, visit_directories = true);
        if names.count < 20 { print("only % generators found\n", names.count); exit(2); }
    }
    for quick_sort(names, compare_strings) check(it);
    for names check_names(it);
    for PENDING if !file_exists(tprint("bindings/%/tools/generate.jai", it)) fail("%: in PENDING, and has no generator", it);
    print("% bindings, % failures\n", names.count, failures);
    if failures exit(1);
}

// No name in a raw module may be a reserved word, whether its generator is pending or not.
check_names :: (name: string) {
    for tracked_files(tprint("bindings/%/c", name)) {
        if !ends_with(it, ".jai") continue;
        text, ok := read_entire_file(it);
        if !ok { fail("%: can't read %", name, it); continue; }
        for line: split(text, "\n") {
            start, word := find_reserved_name(line);
            if start >= 0 fail("%:%: `%` is a reserved word on the official compiler: see tools/reserved_names.jai", it, it_index + 1, word);
        }
    }
}

fail :: (format: string, args: ..Any) { print("FAIL "); print(format, ..args); print("\n"); failures += 1; }

tracked_files :: (folder: string) -> [] string {
    result, out := run_command("git", "ls-files", "-z", "--", folder, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 { print("git ls-files failed\n"); exit(2); }
    files: [..] string;
    for split(out, "\0") if it.count array_add(*files, copy_string(it));
    return files;
}

check :: (name: string) {
    folder := tprint("bindings/%", name);
    if !file_exists(tprint("%/tools/generate.jai", folder)) { fail("%: no tools/generate.jai", name); return; }
    before: [..] File_Before;
    for tracked_files(folder) {
        text, ok := read_entire_file(it);
        if !ok { fail("%: can't read %", name, it); return; }
        array_add(*before, .{it, text});
    }
    result, out, err := run_command("jaic", "tools/generate.jai", "-interp", working_directory = folder, capture_and_return_output = true);
    changed := 0;
    for before {
        text, ok := read_entire_file(it.path, log_errors = false);
        if ok && text == it.text continue;
        changed += 1;
        if !array_find(PENDING, name) show_difference(it.path, it.text, text);
        if !write_entire_file(it.path, it.text) { print("can't put % back: see git diff\n", it.path); exit(2); }
    }
    pending := array_find(PENDING, name);
    if result.type != .EXITED || result.exit_code != 0 fail("%: its generator failed, exit code %\n%\n%", name, result.exit_code, out, err);
    else if pending && !changed                        fail("%: no longer differs, so take it out of PENDING", name);
    else if pending                                    print("pending  %\n", name);
    else if changed                                    fail("%: % files differ from what tools/generate.jai writes. Run it, and read what changed", name, changed);
    else                                               print("same     %\n", name);
}

// The first lines that differ: enough to see what kind of difference it is.
show_difference :: (path: string, committed: string, generated: string) {
    a, b := split(committed, "\n"), split(generated, "\n");
    i := 0;
    while i < a.count && i < b.count && a[i] == b[i] i += 1;
    print("%:%\n", path, i + 1);
    for i..min(i + 4, a.count - 1) print("  committed: %\n", a[it]);
    for i..min(i + 4, b.count - 1) print("  generated: %\n", b[it]);
}
