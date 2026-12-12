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

// Several run at once, as many as there are processors, or as `jobs=<n>` says. Each has its own process, folder, process group and mark. They're started by test_runner.jai, a small program that the build
// compiles for that: a thread for each test that runs, as #run on the official compiler isn't known to be able to look at several programs (probes run_parallel and thread_run_command).
// Results are told in name order, so that two runs say the same, and only when all in a folder have ended.

// Tests that start a compiler themselves, so they can't run in a build that mustn't: library, test, why.
STARTS_A_COMPILER :: string.[
    "faust", "compile_time_use_says_why_it_cannot_work",    "it starts the compiler, to see programs rejected",
    "faust", "plain_imports_leave_the_generic_names_alone", "it starts the compiler, to see programs accepted",
    "faust", "a_missing_archive_says_what_to_run",          "it starts the compiler, to see a program rejected",
];

test_library :: (l: Library) {
    what := tprint("tests of %", l.name);
    if archive_missing(l) { fail(what, tprint("its archive isn't here. %", how_to_get_archive(l))); return; }
    found := 0;
    for folders_with_tests(l) found += test_folder(l, it);
    if !found fail(what, "no tests were found");
    test_doc_examples(l);
}

// The library's folder, and those of modules inside it that have tests of their own, such as bindings/sqlite/orm.
folders_with_tests :: (l: Library) -> [..] string {
    folders: [..] string;
    array_add(*folders, l.folder);
    for folders_in(from_anywhere(l.folder)) {
        inside := tprint("%/%", l.folder, it);
        if file_exists(from_anywhere(tprint("%/module.jai", inside))) && file_exists(from_anywhere(tprint("%/tests", inside))) array_add(*folders, copy_string(inside));
    }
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
test_folder :: (l: Library, folder: string) -> int {
    what := tprint("tests of %", folder);
    prefix := ifx folder == l.folder then l.name else tprint("%/%", l.name, file_name_of(folder));
    files := test_files_in(folder);
    others := files.must_not_compile.count + files.must_warn.count;
    if others print("note  % programs in %/tests are for `rejections`\n", others, folder);
    rules := rules_for_library(l, tests = true);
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
        p: Planned;
        p.name = t.name;
        p.what = copy_string(tprint("test %.%", prefix, t.name));
        p.plan = read_notes(t.notes, THIS_SYSTEM);
        if !p.plan.problem.count && !p.plan.skip_reason.count && !starts_a_compiler(l, t).count {
            p.number, p.files, p.plan.problem = next_folder();
            p.mark = copy_string(tprint("%-%", this_process(), tests_run));
        }
        array_add(*planned, p);
    }
    problem := run_planned(folder, program.path, planned);
    for * planned {
        later := starts_a_compiler(l, program.tests[it_index]);
        if it.plan.problem.count          fail(it.what, it.plan.problem);
        else if it.plan.skip_reason.count skip(it.what, it.plan.skip_reason);
        else if later.count               not_yet(it.what, later, 1);
        else if !it.told                  fail(it.what, tprint("how it ended isn't known: %", problem));
        else                              judge(it);
    }
}

#if OS == .WINDOWS    THIS_SYSTEM :: "WINDOWS";
else #if OS == .MACOS THIS_SYSTEM :: "MACOS";
else                  THIS_SYSTEM :: "LINUX";

// Why a test can't run in a build that mustn't start a compiler, or "".
starts_a_compiler :: (l: Library, t: Found_Test) -> string {
    i := 0;
    while i + 2 < STARTS_A_COMPILER.count {
        if STARTS_A_COMPILER[i] == l.name && STARTS_A_COMPILER[i+1] == t.name return STARTS_A_COMPILER[i+2];
        i += 3;
    }
    return "";
}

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
run_by_itself :: (name: string, folder: string, timeout_s: int, command: ..string) -> Ended, problem: string {
    nothing: Ended;
    job, problem := new_job(name, timeout_s, ..command);
    if problem.count return nothing, problem;
    jobs: [..] Job;
    array_add(*jobs, job);
    results, told, why := run_in_runner(folder, jobs);
    if !told.count || !told[0] return nothing, why;
    return results[0], "";
}

runner: Program;
runner_tried: bool;
job_lists := 0;

// `told` says which have a result, and `problem` why the others have none. Both are empty if nothing was run.
run_in_runner :: (folder: string, jobs: [] Job) -> results: [] Ended, told: [] bool, problem: string {
    results: [] Ended;
    told: [] bool;
    if !runner_tried {
        runner_tried = true;
        r: Compile_Request;
        r.label  = "test runner";
        r.files  = string.[copy_string(from_anywhere("build_new/test_runner.jai"))];
        r.run_in = copy_string(from_anywhere("build_new"));
        r.name   = "test_runner";
        runner = compile(r);
    }
    if !runner.ok return results, told, "the test runner didn't compile";
    job_lists += 1;
    list := tprint("jobs-%.txt", job_lists);
    problem := write_file(this_run, list, text_of_jobs(jobs));
    if problem.count return results, told, problem;

    result, output, error := run_command(runner.path, path_of(this_run, list), tprint("%", tests_at_once), working_directory = folder, capture_and_return_output = true);
    results = NewArray(jobs.count, Ended);
    told = NewArray(jobs.count, bool);
    understood := read_ended(output, results, told);
    if error.count print("%\n", error);
    return results, told, why_untold(ended_of(result), understood);
}

ended_of :: (result: Process_Result) -> Ended {
    ended: Ended;
    if result.type == .FAILED_TO_LAUNCH return ended;
    ended.how  = ifx result.type == .EXITED then .EXITED else .SIGNALED;
    ended.code = ifx result.type == .EXITED then result.exit_code else result.signal;
    return ended;
}

judge :: (p: *Planned) {
    ended := p.ended;
    if ended.note.count print("note  %: %\n", p.what, ended.note);
    outcome, text := read_outcome(ended.output, p.mark);
    exited_well := ended.how == .EXITED && ended.code == 0;

    why := "";
    if ended.timed_out why = tprint("timed out after % s", p.plan.timeout_s);
    else if outcome == "fail" why = text;
    else if ended.how == .NOT_STARTED why = "its program couldn't be started";
    else if ended.how == .SIGNALED    why = tprint("ended by signal % without a result", ended.code);
    else if !exited_well              why = tprint("ended with exit code % %", exit_code_text(ended.code), ifx outcome.count then "after its result" else "without a result");
    else if !outcome.count            why = "its program ended early, with exit code 0 and without a result";

    expected := p.plan.expected_text;
    if p.plan.must_fail && !ended.timed_out && ended.how != .NOT_STARTED && why.count && (outcome == "fail" || !exited_well) {
        if !expected.count || holds(ended.error, expected) || failure_says(ended.output, p.mark, expected) { pass(p.what); return; }
        why = tprint("it failed, as it should, but without saying \"%\": %", expected, why);
    } else if p.plan.must_fail && !why.count && outcome != "skip" why = "it should fail, and didn't";

    if !why.count {
        if outcome == "skip" skip(p.what, text);
        else                 pass(p.what);
        return;
    }
    show_output(p.name, p.number, p.files, ended.output, ended.error);
    fail(p.what, why);
}

// Whether one of the test's failures has `text` in its message. What the test prints itself has no mark, so it doesn't count.
failure_says :: (output: string, mark: string, text: string) -> bool {
    start := tprint("@@test % check failed at ", mark);
    for lines_of(output) if begins(it, start) {
        place_and_message := from(it, start.count);
        colon := find(place_and_message, ": ");    // after the file's name, line and column
        if colon >= 0 && holds(from(place_and_message, colon + 2), text) return true;
    }
    return false;
}

// The last result line with this run's mark: "pass", "skip" or "fail", and what comes after it.
read_outcome :: (output: string, mark: string) -> outcome: string, text: string {
    start := tprint("@@test % ", mark);
    found := "";
    for lines_of(output) if begins(it, start) && !begins(it, tprint("%check failed at", start)) found = trimmed(from(it, start.count));
    space := find_byte(found, #char " ");
    if space < 0 return found, "";
    outcome := cut(found, 0, space);
    text := trimmed(from(found, space + 1));
    if outcome == "fail" {
        // "<count> <the first failure>"
        space = find_byte(text, #char " ");
        if space > 0 {
            count := cut(text, 0, space);
            text = trimmed(from(text, space + 1));
            if count != "1" text = tprint("% (the first of % failed checks)", text, count);
        }
    }
    return outcome, text;
}
