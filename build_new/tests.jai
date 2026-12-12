// `test`: all of a library's tests/*.jai go into one program, as with `jacket test`, and the compiler says which procedures are noted @test. Then
// the program runs once for each test, so a crash, an exit or a hang ends that one only.
//
//     a test is     a procedure at file level, noted @test after its body, that takes nothing or a *Test (testing/jai_libs_testing)
//     it runs in    a process of its own, in the library's folder, with a temporary folder of its own (temp_dir) that's new and empty
//     @timeout(n)   it's killed after n seconds, with what it started, and fails; 0 is never. 120 without the note. What it started is stopped when it passes
//                   too. A process that makes a session of its own gets away
//     @serial       nothing else runs at the same time: true of every test here, as they run one after another
//     @slow         it takes long: only a remark here
//     @native_only  it isn't for an interpreter: only a remark here, where every test is compiled
//     @should_fail("text")   it must fail, with that text in a failure's message or on standard error, where a crash says why. Without text, any failure will do
//     @compile_time the compiler runs it, while it compiles the tests, and the program reports what it said
//
// Any other note is a failure, so that nothing is ignored by mistake. A test that leaks memory fails too.
//
// A program with an expected output is a test as well: a file in tests/, or in a folder below it, with a .stdout, .stderr or .exit beside it. It's built by
// itself and run, and what it printed is compared. Those that must not compile are for `rejections`. What only the old build's `jacket test` does is listed as LATER.

// One at a time, for now. In parallel it would be `test <library> jobs=4`, and everything a test has is its own already: its process, its folder, its process group and its
// mark. What's missing is a way to look at several programs without waiting for one, which nobody has tried in #run on the official compiler. If it works (probe run_parallel), run_test is
// split in two: one part starts a test with create_process, and the other ends it, as it does now. A loop between them keeps up to `jobs` going, reads what they print, and stops those that
// are out of time. If it doesn't, a small compiled program does the same with a thread for each test, as the archive tool does what's too slow here (probe thread_run_command).
// Either way @slow tests start first, @serial ones run last and alone, and results are told in name order, so that two runs say the same.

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
    not_yet(tprint("examples in the doc comments of %", l.name), "only `jacket test` compiles and runs those", 0);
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
        else for program.tests run_test(l, folder, tprint("test %.%", prefix, it.name), program.path, it);
        found += program.tests.count + program.same_names.count;
    }
    for files.with_output {
        found += 1;
        run_program_with_output(l, folder, it, rules);
    }
    return found;
}

run_test :: (l: Library, folder: string, what: string, program: string, t: Found_Test) {
    timeout_s := DEFAULT_TIMEOUT_S;
    must_fail := false;
    expected_text := "";
    for t.notes {
        if it == "slow" || it == "serial" || it == "native_only" || it == "compile_time" continue;
        if it == "should_fail" { must_fail = true; continue; }
        if begins(it, "should_fail(") && ends(it, ")") {
            must_fail = true;
            expected_text = cut(it, 12, it.count - 13);
            if expected_text.count >= 2 && expected_text[0] == #char "\"" && ends(expected_text, "\"") expected_text = cut(expected_text, 1, expected_text.count - 2);
            continue;
        }
        if begins(it, "timeout(") && ends(it, ")") {
            timeout_s = whole_number(cut(it, 8, it.count - 9));
            if timeout_s >= 0 continue;
        }
        fail(what, tprint("this build doesn't know its note @%", it));
        return;
    }
    i := 0;
    while i + 2 < STARTS_A_COMPILER.count {
        if STARTS_A_COMPILER[i] == l.name && STARTS_A_COMPILER[i+1] == t.name { not_yet(what, STARTS_A_COMPILER[i+2], 1); return; }
        i += 3;
    }

    number, files, problem := next_folder();
    if problem.count { fail(what, tprint("can't make its temporary folder: %", problem)); return; }
    process_file := tprint("%-process", files);
    mark := tprint("%-%", this_process(), tests_run);
    result, output, error, timed_out := run_command(program, t.name, mark, files, repository, process_file,
        working_directory = from_anywhere(folder), capture_and_return_output = true,
        timeout_ms = ifx timeout_s then timeout_s * 1000 else -1);
    // What it left running goes too, before anything else is compiled, run or deleted: see owned.jai.
    stop_group(process_file);
    outcome, text := read_outcome(output, mark);
    exited_well := result.type == .EXITED && result.exit_code == 0;

    why := "";
    if timed_out {
        if exited_well why = tprint("it ended, but something it started still held its output after % s", timeout_s);
        else           why = tprint("timed out after % s", timeout_s);
    } else if outcome == "fail" why = text;
    else if result.type == .FAILED_TO_LAUNCH why = "its program couldn't be started";
    else if result.type != .EXITED           why = tprint("ended by signal % without a result", result.signal);
    else if !exited_well                     why = tprint("ended with exit code % %", exit_code_text(result.exit_code), ifx outcome.count then "after its result" else "without a result");
    else if !outcome.count                   why = "its program ended early, with exit code 0 and without a result";

    if must_fail && !timed_out && result.type != .FAILED_TO_LAUNCH && why.count && (outcome == "fail" || !exited_well) {
        if !expected_text.count || holds(error, expected_text) || failure_says(output, mark, expected_text) { pass(what); return; }
        why = tprint("it failed, as it should, but without saying \"%\": %", expected_text, why);
    } else if must_fail && !why.count && outcome != "skip" why = "it should fail, and didn't";

    if !why.count {
        if outcome == "skip" skip(what, text);
        else                 pass(what);
        return;
    }
    show_output(t.name, number, files, output, error);
    fail(what, why);
}

// Windows' are addresses of a kind, such as c0000005, so they're shown in hexadecimal when large.
exit_code_text :: (code: s32) -> string {
    if code >= 0 && code < 1000 return tprint("%", code);
    return tprint("0x%", formatInt(cast,no_check(u32) code, base = 16));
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
