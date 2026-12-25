// Compiling one program, inside the compiler run that is already going: a workspace of its own, and its messages read until it's done. The build starts no compiler. A
// library's own compile-time code or tests could: tests.jai lists the tests known to, and tests/build/compare.py finds others.

Found_Test :: struct {
    name: string;
    place: string;         // its file, line and column
    takes_test: bool;      // whether it has a parameter, the *Test
    notes: [..] string;    // without @test itself
}

Program :: struct {
    ok: bool;                  // it compiled, and if it was to be written, it's there
    path: string;              // the executable
    used: [..] string;         // names of this repository's libraries that it brought in, each once
    loaded: [..] string;       // the same, for those whose file it read with #load rather than #import
    tests: [..] Found_Test;    // the procedures noted @test in the main program's files, in name order
    own_files: [..] string;    // the files given, and those of this repository that they #load: the main program
    same_names: [..] string;   // names that more than one of those has. They can't be told apart on a command line, so none of them is in `tests`
}

Compile_Request :: struct {
    label: string;             // names the workspace
    files: [] string;          // absolute paths of the program's own files
    import_paths: [] string;   // absolute, in order, before the compiler's own. Always spelled from `repository`, and each folder once: the official
                               // compiler takes a module found through two paths for two modules, with types of their own
    last_import_paths: [] string;  // the same, after them
    run_in: string;            // the folder to be in while compiling, where a compiler started on the file would be
    name: string;              // the executable's name, without .exe, or "" to only type-check. Plain
    may_write_nothing: bool;   // it can be a build script, which writes its own files and no executable
    optimized: bool;           // with optimization
    tests: bool;               // find @test procedures, and add a main that runs the one named on the command line
}

// This run's own folder, for its programs and its tests' files: in its library's .build, or in the repository's own when the library can't be written, as with a library that's there to be used only.
// It's made at the start, with a name that can't be guessed, and cleared at the end unless something failed. A run that was killed leaves its own, which the next one there clears.
this_run: Owned;
run_lock: Lock_Handle;

// `repository_locked` is for a step of `all`, which holds the lock of the repository's .build for its whole run. The step locks its library's .build as a run of its own would, and
// fails as that would if another run has it. Where that can't be written, and for a step with every library, its folder is a new one in the repository's .build: that's locked already,
// and what an earlier run left there was cleared when `all` began. `took_lock` says whether run_lock is this step's own, to let go of when it ends. `clear_earlier` is false for a
// step in a library that an earlier step was in, whose folder is kept if it failed.
begin_run :: (l: Library, repository_locked := false, clear_earlier := true) -> problem: string, took_lock: bool {
    in_library := l.folder;
    if in_library.count || !repository_locked {
        lock, got, problem := lock_run(in_library);
        if got == .CAN_NOT && kind_of(owned(l.folder, .RUN, "0000000000000000")) == .NOTHING {
            in_library = "";
            if !repository_locked lock, got, problem = lock_run(in_library);
        }
        if in_library.count || !repository_locked {
            if got != .HELD return problem, false;
            run_lock = lock;
            if clear_earlier for tokens_of(in_library, .RUN) {
                leftover := clear_place(owned(in_library, .RUN, it));
                if leftover.count print("note  %, which an earlier run left\n", leftover);
            }
        }
    }
    took_lock := in_library.count || !repository_locked;
    token, ok := new_token();
    if !ok return "can't make a name that nobody can guess", took_lock;
    this_run = owned(in_library, .RUN, token);
    made := make_place(this_run, new = true);
    return made, took_lock;
}

end_run :: (keep: bool) {
    end_outside(keep = failed || keep);
    if failed || keep { print("\nthis run's programs and its tests' files: %\n", path_of(this_run)); return; }
    problem := clear_place(this_run);
    if problem.count print("note  %. The next run tries again\n", problem);
}

programs_compiled := 0;

compile :: (r: Compile_Request) -> Program {
    program: Program;
    keep_results_so_far(tprint("compiling %", r.label));
    // The working folder belongs to the whole run, so one program's compile-time code could have left it anywhere.
    set_working_directory(r.run_in);
    defer set_working_directory(repository);

    // A new folder for each program, made just before: the compiler writes into it at a path. Its intermediate files have one too, as the official
    // compiler doesn't make the one that it would use otherwise, and then can't write to it.
    folder, in_run := "", "";
    held: Held_Folder;
    if r.name.count {
        if !is_plain_path(r.name) || find_byte(r.name, #char "/") >= 0 { print("\"%\" can't be a program's name\n", r.name); return program; }
        token, ok := new_token();
        programs_compiled += 1;
        name := copy_string(tprint("p%-%", programs_compiled, token));
        problem := ifx ok then make_folders(this_run, tprint("%/i", name)) else "can't make a name that nobody can guess";
        if !problem.count held, problem = hold_folder(this_run, name);
        if problem.count { print("%\n", problem); return program; }
        folder = held.path;
        in_run = name;
    }
    w := compiler_create_workspace(r.label);
    options := get_build_options(w);
    if folder.count {
        options.output_executable_name = r.name;
        options.output_path = folder;
        options.intermediate_path = tprint("%/i", folder);
    } else {
        options.output_type = .NO_OUTPUT;
    }
    if r.optimized set_optimization(*options, .OPTIMIZED);
    // A new array each time: the options are a copy, but the array in them would be shared.
    paths: [..] string;
    array_add(*paths, ..r.import_paths);
    array_add(*paths, ..options.import_path);
    array_add(*paths, ..r.last_import_paths);
    options.import_path = paths;
    set_build_options(options, w);

    compiler_begin_intercept(w);
    if r.tests add_build_string(TEST_SUPPORT, w);
    for r.files add_build_file(it, w);
    array_add(*program.own_files, ..r.files);
    main_added := false;
    main_import := "";
    while true {
        message := compiler_wait_for_message();
        if !message || message.workspace != w continue;
        if message.kind == {
          case .IMPORT;
            // On Jacket the main program is an import too, named as its file. An example is in its library's folder, but that doesn't make it use the library.
            path := (cast(*Message_Import) message).fully_pathed_filename;
            owner := ifx is_one_of(path, r.files) then "" else library_of_path(path);
            if owner.count add_once(*program.used, owner);
          case .FILE;
            file := cast(*Message_File) message;
            if is_one_of(file.fully_pathed_filename, r.files) {
                // Whatever this file is in is the main program. On Jacket that import has the name of what was added first, which can be text.
                if file.enclosing_import main_import = copy_string(file.enclosing_import.fully_pathed_filename);
                continue;
            }
            in_main := is_main_program(file.enclosing_import, r.files) || (file.enclosing_import && main_import.count && file.enclosing_import.fully_pathed_filename == main_import);
            if in_main && begins(with_plain_slashes(file.fully_pathed_filename), tprint("%/", repository)) array_add(*program.own_files, copy_string(file.fully_pathed_filename));
            owner := library_of_path(file.fully_pathed_filename);
            if !owner.count continue;
            add_once(*program.used, owner);
            if in_main add_once(*program.loaded, owner);
          case .TYPECHECKED;
            if r.tests collect_tests(*program, cast(*Message_Typechecked) message);
          case .PHASE;
            phase := cast(*Message_Phase) message;
            if r.tests && phase.phase == .TYPECHECKED_ALL_WE_CAN && !main_added {
                main_added = true;
                drop_same_names(*program);
                sort_tests(program.tests);  // the official compiler reports them in another order than Jacket
                add_build_string(test_main(program.tests), w);
            }
          case .COMPLETE;
            program.ok = (cast(*Message_Complete) message).error_code == .NONE;
            break;
        }
    }
    compiler_end_intercept(w);
    if folder.count {
        release_folder(*held);
        // What owned.jai says can't be prevented everywhere.
        if kind_of(this_run, in_run) != .FOLDER || kind_of(this_run, tprint("%/i", in_run)) != .FOLDER {
            print("% isn't the folder that it was when % was compiled, so something else is changing it. What was compiled may be where a link led\n", path_of(this_run, in_run), r.label);
            program.ok = false;
        }
    }
    if folder.count && program.ok {
        program.path = path_of(this_run, tprint("%/%", in_run, r.name));
        if !file_exists(program.path) program.path = copy_string(tprint("%.exe", program.path));
        if !file_exists(program.path) && r.may_write_nothing program.path = "";
        else if !file_exists(program.path) {
            print("the compiler reported no error for %, but wrote no program\n", r.label);
            program.ok = false;
        }
    }
    return program;
}

#scope_file

collect_tests :: (program: *Program, m: *Message_Typechecked) {
    for m.procedure_headers {
        header := it.expression;
        is_test := false;
        for header.notes if it.text == "test" is_test = true;
        // Modules have @test procedures of their own: the official compiler's String has one. A file that a test file loads is part of the tests.
        if !is_test || !is_one_of(get_filename(header), program.own_files) continue;
        t: Found_Test;
        t.name = copy_string(header.name);
        t.place = copy_string(tprint("%:%:%", file_name_of(with_plain_slashes(get_filename(header))), header.l0, header.c0));
        t.takes_test = header.arguments.count > 0;
        for header.notes if it.text != "test" array_add(*t.notes, copy_string(it.text));
        another := "";
        told_again := false;
        for program.tests if it.name == t.name {
            if it.place == t.place told_again = true;
            else another = it.place;
        }
        if told_again continue;
        if another.count add_once(*program.same_names, copy_string(tprint("%1 (%2 and %3)", t.name, another, t.place)));
        array_add(*program.tests, t);
    }
}

// Takes out the tests whose name another has.
drop_same_names :: (program: *Program) {
    kept: [..] Found_Test;
    for t: program.tests {
        others := 0;
        for program.tests if it.name == t.name others += 1;
        if others == 1 array_add(*kept, t);
    }
    program.tests = kept;
}

sort_tests :: (tests: [] Found_Test) {
    for i: 1..tests.count-1 {
        j := i;
        while j > 0 && comes_before(tests[j].name, tests[j-1].name) { t := tests[j]; tests[j] = tests[j-1]; tests[j-1] = t; j -= 1; }
    }
}

is_one_of :: (path: string, files: [] string) -> bool {
    p := with_plain_slashes(path);
    for files if with_plain_slashes(it) == p return true;
    return false;
}

// A file that came in by #load belongs to the import that loaded it. The main program's own are in none on the official compiler, and
// on Jacket in the import of the main program itself.
is_main_program :: (enclosing: *Message_Import, files: [] string) -> bool {
    if !enclosing return true;
    if !enclosing.module_name.count return true;
    return is_one_of(enclosing.fully_pathed_filename, files);
}

// The library of this repository that a file is in, or "" (the compiler's own modules, generated text, the test module).
library_of_path :: (path: string) -> string {
    p := with_plain_slashes(path);
    for libraries if begins(p, tprint("%/%/", repository, it.folder)) return it.name;
    // In case the compiler spells this repository's folder another way, as through a link: the longest match of what follows it.
    for libraries if holds(p, tprint("/%/", it.folder)) && file_exists(tprint("%/%", repository, from(p, find(p, tprint("/%/", it.folder)) + 1))) return it.name;
    return "";
}
