// `examples`: builds a library's examples, runs those that need no arguments, and checks what each imports. `imports` only type-checks them, and the
// tests, for that check.
//
// An example folder with a jai-libs.toml of its own is a project of its own: it says what it needs, which `examples` provides first.

// How long one example may run. The slowest seen in CI took 15.4 s; this only names a hang and frees the machine.
EXAMPLE_TIME_LIMIT_S :: 120;

build_examples :: (l: Library, options: Provide_Options) {
    // First, so that what a folder lists is here for all of them: it may name the library itself.
    usable: [..] bool;
    for example: l.example_folders {
        ok := true;
        for example.needs {
            needed := find_library(it);
            if !needed { fail(tprint("%/%", example.folder, MANIFEST), tprint("it needs %, and no library has that name", it)); ok = false; }
            else if !provide_archive(needed, options) ok = false;
        }
        array_add(*usable, ok);
    }
    if l.run.count + l.compile.count {
        if archive_missing(l) fail(tprint("examples of %", l.name), tprint("its archive isn't here. %", how_to_get_archive(l)));
        else {
            for l.run     build_example(l, it, run = true);
            for l.compile build_example(l, it, run = false);
        }
    }
    for example: l.example_folders {
        if !usable[it_index] { fail(tprint("examples in %", example.folder), "what it needs isn't here"); continue; }
        for example.run     build_example_in_folder(example, it, run = true);
        for example.compile build_example_in_folder(example, it, run = false);
    }
    if !results.count pass(tprint("examples of %: it has none", l.name));
}

check_imports :: (l: Library) {
    if archive_missing(l) print("note  % has no archive here, so what its modules say about that may fail the check\n", l.name);
    for string_list: ([] string).[l.run, l.compile] for string_list check_one(tprint("imports of %/examples/%.jai", l.folder, it), example_program(l, it), rules_for_library(l, tests = false));
    for example: l.example_folders for string_list: ([] string).[example.run, example.compile] for string_list
        check_one(tprint("imports of %/%.jai", example.folder, it), folder_example_program(example, it), rules_for_example_folder(example));

    folders: [..] string;
    array_add(*folders, l.folder);
    for folders_in(from_anywhere(l.folder)) if file_exists(from_anywhere(tprint("%/%/module.jai", l.folder, it))) array_add(*folders, copy_string(tprint("%/%", l.folder, it)));
    for folder: folders {
        files := test_files_in(folder);
        if !files.unit.count continue;
        rules := rules_for_library(l, tests = true);
        check_one(tprint("imports of the tests of %", folder), test_program(l, folder, files.unit, rules), rules);
    }
    if !results.count pass(tprint("imports of %: it has no examples or tests", l.name));
}

#scope_file

check_one :: (what: string, r: Compile_Request, rules: Import_Rules) {
    program := compile(r);
    problem := undeclared_imports(program, rules);
    if problem.count fail(what, problem);
    if !program.ok   fail(what, "it doesn't compile, so there may be more: see the compiler's messages above");
    if !problem.count && program.ok pass(what);
}

example_program :: (l: Library, name: string) -> Compile_Request {
    return example_request(l.folder, tprint("examples/%", name), import_paths_for(folder_of(l.folder), rules_for_library(l, tests = false)));
}

// `name` is a program in the example's folder.
folder_example_program :: (example: Library, name: string) -> Compile_Request {
    // <library>/examples/<name> is three folders below the one that holds the library.
    group := folder_of(folder_of(folder_of(example.folder)));
    return example_request(example.folder, name, import_paths_for(group, rules_for_example_folder(example)));
}

example_request :: (folder: string, file: string, paths: [] string) -> Compile_Request {
    r: Compile_Request;
    r.label = copy_string(tprint("example %/%", folder, file));
    files: [..] string;
    array_add(*files, copy_string(from_anywhere(tprint("%/%.jai", folder, file))));
    r.files = files;
    r.import_paths = paths;
    // For testkit, whose module imports Extensions/Testing, on a compiler that has none.
    last: [..] string;
    array_add(*last, copy_string(from_anywhere("build_new/testing")));
    r.last_import_paths = last;
    r.run_in = copy_string(folder_of(files[0]));
    return r;
}

// "orm_tracker/main" is in a folder of its own, and its program isn't.
as_file_name :: (name: string) -> string {
    r := copy_string(tprint("example_%", name));
    for i: 0..r.count-1 if r[i] == #char "/" r[i] = #char "-";
    return r;
}

build_example :: (l: Library, name: string, run: bool) {
    r := example_program(l, name);
    r.name = as_file_name(name);
    build_and_run(tprint("example %/%", l.name, name), r, rules_for_library(l, tests = false), from_anywhere(l.folder), run);
}

build_example_in_folder :: (example: Library, name: string, run: bool) {
    r := folder_example_program(example, name);
    r.name = as_file_name(name);
    build_and_run(tprint("example %/%", example.folder, name), r, rules_for_example_folder(example), from_anywhere(example.folder), run);
}

build_and_run :: (what: string, r: Compile_Request, rules: Import_Rules, run_in: string, run: bool) {
    request := r;
    request.may_write_nothing = !run;
    program := compile(request);
    problem := undeclared_imports(program, rules);
    if problem.count fail(tprint("imports of %", what), problem);
    if !program.ok { fail(what, "it doesn't compile: see the compiler's messages above"); return; }
    if !run { pass(tprint("%: builds", what)); return; }
    result, output, error, timed_out := run_command(program.path, working_directory = run_in, capture_and_return_output = true, timeout_ms = EXAMPLE_TIME_LIMIT_S * 1000);
    if !timed_out && result.type == .EXITED && result.exit_code == 0 { pass(tprint("%: builds and runs", what)); return; }
    print("---- what it printed ----\n%\n---- standard error ----\n%\n", output, error);
    if timed_out && result.type == .EXITED && result.exit_code == 0 fail(what, tprint("it ended, but something it started still held its output after % s", EXAMPLE_TIME_LIMIT_S));
    else if timed_out                        fail(what, tprint("it hung or is too slow: killed after % s", EXAMPLE_TIME_LIMIT_S));
    else if result.type == .FAILED_TO_LAUNCH fail(what, "it was built, and couldn't be started");
    else if result.type != .EXITED           fail(what, tprint("it was ended by signal %", result.signal));
    else                                     fail(what, tprint("it ended with exit code %", result.exit_code));
}
