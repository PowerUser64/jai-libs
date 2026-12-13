// The whole-repository combined programs, `integration` and `demo`: each is one program that imports every binding and library, links into one
// executable, and runs from the repository's root. They're not a library of one, so they don't do one library a run.
//
//     integration  tests/integration/all_bindings.jai: every binding in one program, checked. Its models are optional: it says what it skipped without
//                  them, or fails with JAI_LIBS_REQUIRE_MODELS set. A clash between two bindings' symbols, or C++ runtimes, shows as a link failure or a crash.
//     demo         tests/demo/demo.jai: every binding working together on one job, composing a piece of music and publishing it.
//
// The old build forks a compiler for each of them (build.jai's build_and_run_combined). This build compiles it in its own run, with
// compile.jai's workspace, so no second compiler is ever started. Its dependencies' archives are provided first, the way the other commands do, so
// the build links against them.

// Both take seconds, twelve with every model here, so this names a hang rather than waiting for the job's own limit.
COMBINED_TIME_LIMIT_MS :: 300_000;

// The combined programs don't hold one library's .build: their programs are many libraries', so this locks the repository's, as
// begin_run does for one. this_run, whose compile.jai holds, is where the compiler writes, and end_run clears.
begin_combined_run :: () -> problem: string {
    run_handle, got, problem := lock_run("");
    if got != .HELD return problem;
    run_lock = run_handle;
    for tokens_of("", .RUN) {
        leftover := clear_place(owned("", .RUN, it));
        if leftover.count print("note  %, which an earlier run left\n", leftover);
    }
    token, ok := new_token();
    if !ok return "can't make a name that nobody can guess";
    this_run = owned("", .RUN, token);
    return make_place(this_run, new = true);
}

// The two folders the combined programs import from, as the old build does with "-import_dir bindings -import_dir libs".
combined_import_paths :: () -> [..] string {
    paths: [..] string;
    array_add(*paths, copy_string(from_anywhere("bindings")));
    array_add(*paths, copy_string(from_anywhere("libs")));
    return paths;
}

// The source, and the executable's name without an ending, of the combined program of `command`.
combined_source :: (command: string) -> string {
    return ifx command == "integration" then "tests/integration/all_bindings.jai" else "tests/demo/demo.jai";
}
combined_name :: (command: string) -> string {
    return ifx command == "integration" then "all_bindings" else "demo";
}

// What `command` imports, so its archives can be provided. A compile with no output links nothing, so it needs no archive, and the compiler says
// exactly what it read: its messages, not a reading of the program's source.
libraries_used :: (source: string) -> [..] string {
    r: Compile_Request;
    r.label = copy_string(tprint("% imports", source));
    files: [..] string;
    array_add(*files, copy_string(from_anywhere(source)));
    r.files = files;
    r.import_paths = combined_import_paths();
    r.run_in = copy_string(repository);
    r.name = "";   // no output, so no link, and no archive is needed to know what it imports
    program := compile(r);
    return program.used;
}

// The request for the real build: an executable, from the repository's root, where the program finds its own files and the repository.
combined_request :: (source: string, name: string) -> Compile_Request {
    r: Compile_Request;
    r.label = copy_string(tprint("% builds", source));
    files: [..] string;
    array_add(*files, copy_string(from_anywhere(source)));
    r.files = files;
    r.import_paths = combined_import_paths();
    r.run_in = copy_string(repository);
    r.name = copy_string(name);
    return r;
}

// Builds `command` in this run, and runs it. Its dependencies' archives are provided first, then it is compiled and run: no compiler is started.
build_combined :: (command: string, options: Provide_Options) {
    source := combined_source(command);
    used := libraries_used(source);
    ok := true;
    for it: used {
        library := find_library(it);
        if !library { fail(tprint("% builds", command), tprint("% isn't a library in this repository", it)); ok = false; continue; }
        if !provide_archive(library, options) { ok = false; continue; }   // it already said why its archive isn't here
    }
    if !ok return;   // an archive the build links against isn't here, and provide_archive said so
    program: Program;
    program = compile(combined_request(source, combined_name(command)));
    if !program.ok fail(tprint("% builds", command), "it didn't compile, as the messages above say");
    result, output, error, timed_out := run_command(program.path, working_directory = repository, capture_and_return_output = true, timeout_ms = COMBINED_TIME_LIMIT_MS);
    if !timed_out && result.type == .EXITED && result.exit_code == 0 pass(tprint("%", command));
    else {
        print("---- what it printed ----\n%\n---- standard error ----\n%\n", output, error);
        if timed_out                  fail(tprint("%", command), tprint("it hung or is too slow: killed after % s", COMBINED_TIME_LIMIT_MS / 1000));
        else if result.type == .FAILED_TO_LAUNCH fail(tprint("%", command), "it built, and couldn't be started");
        else if result.type != .EXITED           fail(tprint("%", command), tprint("it ended by signal %", result.signal));
        else                                     fail(tprint("%", command), tprint("it ended with exit code %", result.exit_code));
    }
}
