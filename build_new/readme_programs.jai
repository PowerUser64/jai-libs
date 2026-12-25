// The programs in README.md files, which `test` builds and runs as a reader would: readme_blocks.jai reads them.
//
//     whose                   a library's README.md is its own. The repository's README.md is tested with the library that its program imports first, as zstd's quick start is with zstd.
//                             An example folder's README.md goes with `test <library> in=<example>`
//     what it may import      what its #import lines name, and what those need. Their archives are provided first, as `libs` does, since a reader fetches what the page says
//     where it's compiled     in a folder of its own, with the folders that hold those libraries on its import path, as a reader's -import_dir jai-libs/bindings
//     where it runs           in another folder that's new and empty, as a reader's would be, since a program such as midi's writes a file there. Both are outside the repository, in
//                             the system's folder for temporary files (TMPDIR, or /tmp; TEMP on Windows), so that what a program finds around it is what a reader's finds: not this clone's
//                             git repository, nor its files a few folders up. They're cleared at the end of the run, or kept with its other files if something failed
//
// Each is a program of its own, as each has its own `main`. The file it's compiled in has the program on the lines that it has in the README, so a message about
// bindings-zstd-README-line-55.jai:60 is about line 60 of bindings/zstd/README.md.

README_FILE :: "README.md";

// Clears the run's folder outside the repository, if it made one, unless `keep`. end_run calls it.
end_outside :: (keep: bool) {
    if !outside_made return;
    outside_made = false;
    if keep { print("the README programs' folder: %\n", path_of(outside)); return; }
    problem := clear_place(outside);
    if problem.count print("note  %\n", problem);
}

// Returns how many there are.
test_readme_programs :: (l: Library, options: Provide_Options, is_example_folder := false) -> int {
    sources: [..] Readme_Source;
    add_blocks_of(*sources, tprint("%/%", l.folder, README_FILE), "");
    if !is_example_folder add_blocks_of(*sources, README_FILE, l.name);
    for sources {
        add_once(*tests_there, it.what);
        if !is_chosen(it.what, chosen_tests) continue;
        way, why := readme_way(it.block);
        if way == {
            case .WRONG; fail(it.what, why);
            case .SKIP;  skip(it.what, why);
            case;        try_readme_program(l, it, way == .RUN, options, is_example_folder);
        }
    }
    return sources.count;
}

#scope_file

outside: Owned;
outside_made: bool;

begin_outside :: () -> problem: string {
    if outside_made return "";
    problem := find_outside_root();
    if problem.count return problem;
    token, ok := new_token();
    if !ok return "can't make a name that nobody can guess";
    outside = owned("", .OUTSIDE, token);
    problem = make_place(outside, new = true);
    if problem.count return problem;
    outside_made = true;
    return "";
}

Readme_Source :: struct {
    file: string;        // in the repository
    block: Readme_Block;
    what: string;        // for the results
}

// `only_for` is "" for all of a file's blocks, or a library, for those of the repository's README that import it first.
add_blocks_of :: (sources: *[..] Readme_Source, file: string, only_for: string) {
    path := from_anywhere(file);
    if !file_exists(path) return;
    text, ok := read_entire_file(path);
    if !ok { fail(tprint("README programs in %", file), "it can't be read"); return; }
    for readme_blocks_in(text) {
        if only_for.count {
            if readme_way(it) == .SKIP continue;
            names := readme_imports(it, is_library_name);
            if !names.count || names[0] != only_for continue;
        }
        s: Readme_Source;
        s.file = copy_string(file);
        s.block = it;
        s.what = copy_string(tprint("README program %:%", file, it.line));
        array_add(sources, s);
    }
}

is_library_name :: (name: string) -> bool { return find_library(name) != null; }

try_readme_program :: (l: Library, s: Readme_Source, run: bool, options: Provide_Options, is_example_folder: bool) {
    // What it may use: its library, or what the example folder lists, and what it imports.
    names: [..] string;
    if is_example_folder array_add(*names, ..l.needs);
    else                 array_add(*names, l.name);
    for readme_imports(s.block, is_library_name) add_once(*names, it);
    ready := true;
    for names {
        needed := find_library(it);
        if needed && !provide_archive(needed, options) ready = false;
    }
    if !ready { fail(s.what, "what it imports isn't here"); return; }
    rules: Import_Rules;
    rules.allowed = with_needs(names);

    problem := begin_outside();
    if problem.count { fail(s.what, tprint("there's no folder outside the repository for it: %", problem)); return; }
    tests_run += 1;
    number := copy_string(tprint("readme-%", tests_run));
    folder := tprint("s%", tests_run);
    empty  := copy_string(tprint("t%", tests_run));
    file := tprint("%/%-line-%.jai", folder, with_dashes(cut(s.file, 0, s.file.count - ".md".count)), s.block.line);
    b: String_Builder;
    for 1..s.block.line append(*b, "\n");
    for s.block.code print_to_builder(*b, "%\n", it);
    problem = make_folders(outside, folder);
    if !problem.count problem = make_folders(outside, empty);
    if !problem.count problem = write_file(outside, file, builder_to_string(*b));
    if problem.count { fail(s.what, problem); return; }

    r: Compile_Request;
    r.label = s.what;
    files: [..] string;
    array_add(*files, path_of(outside, file));
    r.files = files;
    group := ifx is_example_folder then folder_of(folder_of(folder_of(l.folder))) else folder_of(l.folder);
    r.import_paths = import_paths_for(group, rules);
    last: [..] string;
    array_add(*last, copy_string(from_anywhere("build_new/testing")));   // as for examples: testkit's module imports Extensions/Testing
    r.last_import_paths = last;
    r.run_in = path_of(outside, folder);
    r.name = copy_string(tprint("readme_%", s.block.line));
    program := compile(r);

    for program.used if !has(rules.allowed, it)
        fail(tprint("imports of %", s.what), tprint("it brings in %, which its #import lines don't name, nor what those need", it));
    if !program.ok { fail(s.what, "it doesn't compile: see the compiler's messages above"); return; }
    tests_that_ran += 1;
    if !run { pass(tprint("%: builds", s.what)); return; }

    keep_results_so_far(tprint("running %", s.what));
    ended, unknown := run_by_itself(number, path_of(outside, empty), EXAMPLE_TIME_LIMIT_S, program.path, may_leave_nothing = true);
    why := ifx unknown.count then unknown_end(unknown) else how_it_failed(ended, EXAMPLE_TIME_LIMIT_S);
    if why.count || show_passed show_output(s.what, number, path_of(outside, empty), ended.output, ended.error);
    if why.count fail(s.what, why);
    else         pass(tprint("%: builds and runs", s.what));
}
