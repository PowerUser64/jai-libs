// `test`: all of a library's tests/*.jai go into one program, as with `jacket test`, and the compiler says which procedures are noted @test. Then
// the program runs once for each test, so a crash, an exit or a hang ends that one only.
//
//     a test is     a procedure at file level, noted @test after its body, that takes nothing or a *Test (testing/jai_libs_testing)
//     it runs in    a process of its own, in the library's folder, with a temporary folder of its own (temp_dir) that's new and empty
//     @timeout(n)   it's killed after n seconds, with what it started, and fails; 0 is never. 120 without the note. What it started is stopped when it passes
//                   too. A process that makes a session of its own gets away
//     @serial       no other test runs at the same time. These come last
//     @slow         it takes long, so it starts first
//     @only(.LINUX, .MACOS)  it's skipped on the others
//     @native_only  it isn't for an interpreter: only a remark here, where every test is compiled
//     @should_fail("text")   it must fail, with that text in a failure's message or on standard error, where a crash says why. Without text, any failure will do
//     @compile_time the compiler runs it, while it compiles the tests, and the program reports what it said
//
// Any other note is a failure, so that nothing is ignored by mistake. A test that leaks memory fails too.
//
// A program with an expected output is a test as well: a file in tests/, or in a folder below it, with a .stdout, .stderr or .exit beside it. It's built by
// itself and run, and what it printed is compared. Those that must not compile are for `rejections`. What only the old build's `jacket test` does is listed as LATER.
// So are the examples in doc comments (doc_examples.jai) and the programs in README.md files (readme_programs.jai).

// Several run at once, as many as there are processors, or as `jobs=<n>` says. Each has its own process, folder, process group and mark. They're started by test_runner.jai, a small program that the build
// compiles for that: a thread for each test that runs. The same code has run on the official compiler too (round 12, test_runner_process).
// Results are told in name order, so that two runs say the same, and only when all in a folder have ended.

test_library :: (l: Library, options: Provide_Options) {
    what := tprint("tests of %", l.name);
    if archive_missing(l) { fail(what, tprint("its archive isn't here. %", how_to_get_archive(l))); return; }
    rules := rules_for_library(l, tests = true);
    build_what_tests_need(l, rules);
    found := 0;
    for folders_with_tests(l) found += test_folder(l, it, name_of_module(l, it), rules);
    if !found fail(what, "no tests were found");
    test_doc_examples(l);
    test_readme_programs(l, options);
    all_chosen_were_found();
}

// The tests of an example that's a project of its own, examples/<name> with a jai-libs.toml and a tests/ folder. They may use what that file lists, and the test helpers.
test_example_folder :: (l: Library, example: Library, options: Provide_Options) {
    what := tprint("tests of %", example.folder);
    ready := true;
    for example.needs {
        needed := find_library(it);
        if !needed { fail(tprint("%/%", example.folder, MANIFEST), tprint("it needs %, and no library has that name", it)); ready = false; }
        else if !provide_archive(needed, options) ready = false;
    }
    if !ready { fail(what, "what they need isn't here"); return; }
    rules := rules_for_example_folder(example, tests = true);
    build_what_tests_need(example, rules);
    if !test_folder(example, example.folder, tprint("%/%", l.name, example.name), rules) fail(what, "no tests were found");
    test_readme_programs(example, options, is_example_folder = true);
    all_chosen_were_found();
}

all_chosen_were_found :: () {
    missing := texts_without_a_test(chosen_tests, tests_there);
    for missing fail(tprint("tests chosen by \"%\"", it), "no test has that in its name");
    problem := nothing_chosen_ran(chosen_tests, tests_that_ran);
    if problem.count && !missing.count && !failed fail("the chosen tests", problem);
    more_for_done = only_chosen(chosen_tests);
}

// The folders of a library's modules that have tests. The library's own first.
folders_with_tests :: (l: Library) -> [..] string {
    folders: [..] string;
    for module_folders(l) if it == l.folder || file_exists(from_anywhere(tprint("%/tests", it))) array_add(*folders, it);
    return folders;
}

// What to compile the tests in `folder` with. `l` is the library that it's in or is.
test_program :: (l: Library, folder: string, files: [] string, rules: Import_Rules) -> Compile_Request {
    r: Compile_Request;
    r.label = copy_string(tprint("tests of %", folder));
    r.files = files;
    paths: [..] string;
    array_add(*paths, copy_string(from_anywhere("build_new/testing")));  // first, so that it's found before Jacket's module of the same name
    array_add(*paths, ..import_paths_for(folder_of(l.folder), rules));
    r.import_paths = paths;
    r.run_in = copy_string(from_anywhere(folder));
    r.tests = true;
    r.optimized = optimized_tests;
    return r;
}

// Added to a test program before anything is type-checked, so that the main added later imports nothing.
TEST_SUPPORT :: #string END
Jai_Libs_Testing :: #import "jai_libs_testing";
END

test_main :: (tests: [] Found_Test) -> string {
    b: String_Builder;
    for tests if has(it.notes, "compile_time")
        print_to_builder(*b, "Jai_Libs_Told_%1 :: #run Jai_Libs_Testing.testing_at_compile_time(\"%2\", %3);\n", it_index, it.name, call_of(it));
    append(*b, "main :: () {\n    name := Jai_Libs_Testing.testing_begin();\n");
    for tests {
        if has(it.notes, "compile_time") print_to_builder(*b, "    if name == \"%1\" Jai_Libs_Testing.testing_replay(Jai_Libs_Told_%2);\n", it.name, it_index);
        else                             print_to_builder(*b, "    if name == \"%1\" Jai_Libs_Testing.testing_run(%2);\n", it.name, call_of(it));
    }
    append(*b, "    Jai_Libs_Testing.testing_no_such_test(name);\n}\n");
    return builder_to_string(*b);
}

tests_run := 0;
chosen_tests: [..] string;    // parts of the names of those to run, or none for all
tests_there: [..] string;     // the names of all that there are
tests_that_ran := 0;          // and weren't skipped
show_passed, optimized_tests: bool;
tests_at_once := 0;   // 0 is one for each processor

// The next test's own folder in this run's, new and empty. A short name: some tests put a socket in it, and a socket's path can be about 100 characters long.
next_folder :: () -> number: string, path: string, problem: string {
    tests_run += 1;
    number := copy_string(tprint("t/%", tests_run));
    problem := make_folders(this_run, number);
    return number, path_of(this_run, number), problem;
}

show_output :: (name: string, number: string, files: string, output: string, error: string) {
    not_written := write_file(this_run, tprint("%-output.txt", number), tprint("%1\n---- standard error ----\n%2", output, error));
    if not_written.count print("note  %\n", not_written);
    print("---- what % printed (all of it: %-output.txt) ----\n", name, files);
    print("%", last_part(output));
    if error.count print("---- standard error ----\n%", last_part(error));
    print("---- its files: % ----\n", files);
}

// Enough of a long output to see how it ended.
last_part :: (text: string) -> string {
    LIMIT :: 20_000;
    shown := ifx text.count > LIMIT then from(text, text.count - LIMIT) else text;
    line_end := ifx shown.count && !ends(shown, "\n") then "\n" else "";
    if text.count > LIMIT return tprint("(%1 bytes before this)\n%2%3", text.count - LIMIT, shown, line_end);
    return tprint("%1%2", shown, line_end);
}

#scope_file

call_of :: (t: Found_Test) -> string {
    return tprint("(t: *Jai_Libs_Testing.Test) { %1(%2); }", t.name, ifx t.takes_test then "t" else "");
}

// Returns how many tests it found.
test_folder :: (l: Library, folder: string, prefix: string, rules: Import_Rules) -> int {
    what := tprint("tests of %", folder);
    files := test_files_in(folder);
    others := files.must_not_compile.count + files.must_warn.count;
    if others print("note  % programs in %/tests are for `rejections`\n", others, folder);
    found := 0;
    if files.unit.count {
        r := test_program(l, folder, files.unit, rules);
        r.name = "tests";
        program := compile(r);
        imports := undeclared_imports(program, rules);
        if imports.count fail(tprint("imports of the %", what), imports);
        for program.same_names fail(tprint("test %.%", prefix, it), "two tests have this name, so neither was run");
        if !program.ok fail(what, "they didn't compile: see the compiler's messages above");
        else run_tests(l, folder, prefix, program);
        found += program.tests.count + program.same_names.count;
    }
    for files.with_output {
        found += 1;
        name := in_repository(it);
        add_once(*tests_there, name);
        if !is_chosen(name, chosen_tests) continue;
        run_program_with_output(l, folder, it, rules);
    }
    return found;
}

#scope_export

// A test that's ready to run.
Planned :: struct {
    name, what: string;
    number, files: string;    // its folder, in this run's and as a path
    mark: string;
    plan: Test_Plan;
    ended: Ended;
    told: bool;
}

run_tests :: (l: Library, folder: string, prefix: string, program: Program) {
    planned: [..] Planned;
    for t: program.tests {
        add_once(*tests_there, t.name);
        if !is_chosen(t.name, chosen_tests) continue;
        p: Planned;
        p.name = t.name;
        p.what = copy_string(tprint("test %.%", prefix, t.name));
        p.plan = read_notes(t.notes, THIS_SYSTEM);
        if !p.plan.problem.count && !p.plan.skip_reason.count {
            p.number, p.files, p.plan.problem = next_folder();
            p.mark = copy_string(tprint("%-%", this_process(), tests_run));
        }
        array_add(*planned, p);
    }
    problem := run_planned(folder, program.path, planned);
    for * planned {
        if it.plan.problem.count          fail(it.what, it.plan.problem);
        else if it.plan.skip_reason.count skip(it.what, it.plan.skip_reason);
        else if !it.told                  fail(it.what, unknown_end(problem));
        else                              judge(it);
    }
}

#if OS == .WINDOWS    THIS_SYSTEM :: "WINDOWS";
else #if OS == .MACOS THIS_SYSTEM :: "MACOS";
else                  THIS_SYSTEM :: "LINUX";

// Runs those that have a folder, and sets how each ended. `problem` says why the rest has nothing.
run_planned :: (folder: string, program: string, planned: [] Planned) -> problem: string {
    jobs: [..] Job;
    who: [..] *Planned;
    for slow: bool.[true, false] for * planned if it.number.count && !it.plan.problem.count && it.plan.slow == slow {
        job, problem := new_job(it.number, it.plan.timeout_s, program, it.name, it.mark, it.files, repository);
        if problem.count return problem;
        job.alone = it.plan.alone;
        array_add(*jobs, job);
        array_add(*who, it);
    }
    if !jobs.count return "";
    keep_results_so_far(tprint("running % tests of %", jobs.count, folder));
    results, told, problem := run_in_runner(copy_string(from_anywhere(folder)), jobs);
    for who if it_index < told.count { it.ended = results[it_index]; it.told = told[it_index]; }
    return problem;
}

// A job whose output goes to files in this run's folder, whose names begin with `name`.
new_job :: (name: string, timeout_s: int, command: ..string) -> Job, problem: string {
    job: Job;
    job.timeout_s = timeout_s;
    for kind: string.["stdout", "stderr"] {
        file := tprint("%-%.txt", name, kind);
        problem := write_file(this_run, file, "");
        if problem.count return job, problem;
        if kind == "stdout" job.output_file = path_of(this_run, file);
        else                job.error_file  = path_of(this_run, file);
    }
    array_add(*job.command, ..command);
    return job, "";
}

// Runs one program in `folder`, an absolute path, with a time limit that ends what it started too. `problem` is for how it ended not being known.
run_by_itself :: (name: string, folder: string, timeout_s: int, command: ..string, may_leave_nothing := false) -> Ended, problem: string {
    nothing: Ended;
    job, problem := new_job(name, timeout_s, ..command);
    if problem.count return nothing, problem;
    job.may_leave_nothing = may_leave_nothing;
    jobs: [..] Job;
    array_add(*jobs, job);
    results, told, why := run_in_runner(folder, jobs);
    if !told.count || !told[0] return nothing, why;
    return results[0], "";
}

runner: Program;
runner_tried: bool;
job_lists := 0;

// Into this run's folder, as compile_archive_tool.
compile_test_runner :: () {
    if runner_tried return;
    runner_tried = true;
    r: Compile_Request;
    r.label  = "test runner";
    r.files  = string.[copy_string(from_anywhere("build_new/test_runner.jai"))];
    r.run_in = copy_string(from_anywhere("build_new"));
    r.name   = "test_runner";
    runner = compile(r);
}

// `told` says which have a result, and `problem` why the others have none. Both are empty if nothing was run.
run_in_runner :: (folder: string, jobs: [] Job) -> results: [] Ended, told: [] bool, problem: string {
    results: [] Ended;
    told: [] bool;
    compile_test_runner();
    if !runner.ok return results, told, "the test runner didn't compile";
    job_lists += 1;
    list := tprint("jobs-%.txt", job_lists);
    problem := write_file(this_run, list, text_of_jobs(jobs));
    if problem.count return results, told, problem;

    ended, not_started := start_and_wait(folder, runner.path, path_of(this_run, list), tprint("%", tests_at_once));
    if not_started.count return results, told, not_started;
    results = NewArray(jobs.count, Ended);
    told = NewArray(jobs.count, bool);
    understood := read_ended(ended.output, results, told);
    if ended.error.count print("%\n", ended.error);
    return results, told, why_untold(ended, understood);
}

judge :: (p: *Planned) {
    if p.ended.note.count print("note  %: %\n", p.what, p.ended.note);
    verdict, text := verdict_of(p.plan, p.ended, p.mark);
    if verdict != .SKIP tests_that_ran += 1;
    if verdict == {
        case .PASS;
            if show_passed show_output(p.name, p.number, p.files, p.ended.output, p.ended.error);
            pass(p.what);
        case .SKIP; skip(p.what, text);
        case .FAIL;
            show_output(p.name, p.number, p.files, p.ended.output, p.ended.error);
            fail(p.what, text);
    }
}
