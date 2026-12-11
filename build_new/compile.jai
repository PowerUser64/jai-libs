// Compiling one program, inside the compiler run that is already going: a workspace of its own, and its messages read until it's done. No
// compiler is ever started.

Found_Test :: struct {
    name: string;
    takes_test: bool;      // whether it has a parameter, the *Test
    notes: [..] string;    // without @test itself
}

Program :: struct {
    ok: bool;                  // it compiled, and if it was to be written, it's there
    path: string;              // the executable
    used: [..] string;         // names of this repository's libraries that it brought in, each once
    loaded: [..] string;       // the same, for those whose file it read with #load rather than #import
    tests: [..] Found_Test;    // the procedures noted @test in the files given, in name order
}

Compile_Request :: struct {
    label: string;             // names the workspace
    files: [] string;          // absolute paths of the program's own files
    import_paths: [] string;   // absolute, in order, before the compiler's own. Always spelled from `repository`, and each folder once: the official
                               // compiler takes a module found through two paths for two modules, with types of their own
    last_import_paths: [] string;  // the same, after them
    run_in: string;            // the folder to be in while compiling, where a compiler started on the file would be
    folder: string;            // where to write the executable, or "" to only type-check
    name: string;              // the executable's name, without .exe
    may_write_nothing: bool;   // it can be a build script, which writes its own files and no executable
    tests: bool;               // find @test procedures, and add a main that runs the one named on the command line
}

// Where programs go, in the folder of the library or example that they're built for. Each is overwritten by the next of its name.
PROGRAMS :: ".build/programs";

// Where the compiler keeps what it makes on the way to a program, such as object files: a folder here, inside the program's, with one for each
// program. It's given and made beforehand, as the official compiler doesn't make the one it would use otherwise, and then can't write to it.
INTERMEDIATE :: "intermediate";

compile :: (r: Compile_Request) -> Program {
    program: Program;
    keep_results_so_far(tprint("compiling %", r.label));
    // The working folder belongs to the whole run, so one program's compile-time code could have left it anywhere.
    set_working_directory(r.run_in);
    defer set_working_directory(repository);

    intermediate := "";
    if r.folder.count {
        intermediate = copy_string(tprint("%/%/%", r.folder, INTERMEDIATE, r.name));
        if !make_folder(intermediate) { print("can't make the folder %\n", intermediate); return program; }
        // So that one left from before can't be taken for this one.
        for string.["", ".exe"] {
            old := tprint("%1/%2%3", r.folder, r.name, it);
            if file_exists(old) && !file_delete(old) { print("can't replace %\n", old); return program; }
        }
    }
    w := compiler_create_workspace(r.label);
    options := get_build_options(w);
    if r.folder.count {
        options.output_executable_name = r.name;
        options.output_path = r.folder;
        options.intermediate_path = intermediate;
    } else {
        options.output_type = .NO_OUTPUT;
    }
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
    main_added := false;
    while true {
        message := compiler_wait_for_message();
        if !message || message.workspace != w continue;
        if message.kind == {
          case .IMPORT;
            owner := library_of_path((cast(*Message_Import) message).fully_pathed_filename);
            if owner.count add_once(*program.used, owner);
          case .FILE;
            file := cast(*Message_File) message;
            if is_one_of(file.fully_pathed_filename, r.files) continue;
            owner := library_of_path(file.fully_pathed_filename);
            if !owner.count continue;
            add_once(*program.used, owner);
            if is_main_program(file.enclosing_import, r.files) add_once(*program.loaded, owner);
          case .TYPECHECKED;
            if r.tests collect_tests(*program, cast(*Message_Typechecked) message, r.files);
          case .PHASE;
            phase := cast(*Message_Phase) message;
            if r.tests && phase.phase == .TYPECHECKED_ALL_WE_CAN && !main_added {
                main_added = true;
                sort_tests(program.tests);  // the official compiler reports them in another order than Jacket
                add_build_string(test_main(program.tests), w);
            }
          case .COMPLETE;
            program.ok = (cast(*Message_Complete) message).error_code == .NONE;
            break;
        }
    }
    compiler_end_intercept(w);
    if r.folder.count && program.ok {
        program.path = copy_string(tprint("%/%", r.folder, r.name));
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

collect_tests :: (program: *Program, m: *Message_Typechecked, files: [] string) {
    for m.procedure_headers {
        header := it.expression;
        is_test := false;
        for header.notes if it.text == "test" is_test = true;
        // Modules have @test procedures of their own: the official compiler's String has one, and a build once ran it as ours.
        if !is_test || !is_one_of(get_filename(header), files) continue;
        known := false;
        for program.tests if it.name == header.name known = true;
        if known continue;
        t: Found_Test;
        t.name = copy_string(header.name);
        t.takes_test = header.arguments.count > 0;
        for header.notes if it.text != "test" array_add(*t.notes, copy_string(it.text));
        array_add(*program.tests, t);
    }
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
