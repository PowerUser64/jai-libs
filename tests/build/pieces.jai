// Checks what build_new/ reads and decides about tests: the first line of a program that is one, a test's notes, and what the build and its test runner tell each other:
//     jaic tests/build/pieces.jai
//
// It works at compile time, as the build does, and the compile fails if a check does. Nothing is started, stopped or written.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#load "../../build_new/text.jai";
#load "../../build_new/program_header.jai";
#load "../../build_new/test_notes.jai";
#load "../../build_new/test_jobs.jai";

#run {
    set_build_options_dc(.{do_output = false});
    headers();
    notes();
    job_texts();
    ended_texts();
    print("DONE pieces: % checks, % failed\n", checks, failures);
    if failures compiler_report("checks failed");
}

checks, failures: int;

check :: (ok: bool, what: string, args: ..Any) {
    checks += 1;
    if ok return;
    failures += 1;
    print("FAIL ");
    print(what, ..args);
    print("\n");
}

headers :: () {
    h := read_header("main :: () {}\n");
    check(!h.problem.count && !h.must_not_compile && h.timeout_s == 120, "no first line");
    h = read_header("// test: compile_fail(\"say \\\"x\\\" (or)\") timeout(7)\nrest");
    check(!h.problem.count && h.must_not_compile && h.says == "say \"x\" (or)" && h.timeout_s == 7, "a text with quotes and brackets: \"%\" %", h.says, h.problem);
    h = read_header("// test: compile_fail(\"(User, \"id, email\")) and `\"x\"`\")");
    check(!h.problem.count && h.says == "(User, \"id, email\")) and `\"x\"`", "quotes as they are: \"%\" %", h.says, h.problem);
    h = read_header("// test: skip_on(.WINDOWS, reason = \"no (library)\") skip_on(mode = .CHECK, reason = \"x\") warns(\"w\")");
    check(!h.problem.count && h.warns == "w" && (h.skip_reason.count > 0) == (OS == .WINDOWS), "skip_on: \"%\" %", h.skip_reason, h.problem);
    for string.["// test: compile_fail", "// test: compile_fail(", "// test: compile_fail()", "// test: compile_fail(\"\")", "// test: compile_fail(\"a\", \"b\")", "// test: compile_fail(x)", "// test: compile_fail(\"a",
                "// test: timeout(soon)", "// test: only(.LINUX)", "// test: skip_on(.MACOS)", "// test: timeout(5) nonsense"]
        check(read_header(it).problem.count > 0, "% isn't understood, so it's a problem", it);
}

notes :: () {
    plan :: (notes: ..string) -> Test_Plan { return read_notes(notes, "LINUX"); }
    n := plan();
    check(!n.problem.count && n.timeout_s == 120 && !n.alone && !n.slow && !n.must_fail && !n.skip_reason.count, "no notes: %", n);
    n = plan("serial", "timeout(7)", "slow", "native_only", "compile_time");
    check(!n.problem.count && n.timeout_s == 7 && n.alone && n.slow && !n.must_fail, "several: %", n);
    check(plan("timeout(0)").timeout_s == 0 && !plan("timeout(0)").problem.count, "no limit");
    n = plan("should_fail");
    check(!n.problem.count && n.must_fail && !n.expected_text.count, "a failure with any text: %", n);
    n = plan("should_fail(\"say (it), so\")");
    check(!n.problem.count && n.must_fail && n.expected_text == "say (it), so", "one with a text: %", n);

    for string.["only(.LINUX)", "only(.LINUX,.MACOS)", "only( .MACOS , .LINUX )"] check(!plan(it).problem.count && !plan(it).skip_reason.count, "@% runs on Linux: %", it, plan(it));
    for string.["only(.WINDOWS)", "only(.MACOS,.WINDOWS)"] check(!plan(it).problem.count && plan(it).skip_reason.count > 0, "@% is skipped there: %", it, plan(it));
    check(!read_notes(string.["only(.WINDOWS)"], "WINDOWS").skip_reason.count && read_notes(string.["only(.LINUX,.MACOS)"], "WINDOWS").skip_reason.count > 0, "and the other way round on Windows");
    for string.["only", "only()", "only(LINUX)", "only(.WASM)", "timeout", "timeout()", "timeout(-1)", "timeout(soon)", "serial(2)", "slow()", "frobnicate", "timeoutt(5)", "only(.LINUX"]
        check(plan(it).problem.count > 0, "@% isn't understood, so it's a problem", it);
    check(plan("serial", "nonsense", "timeout(5)").problem == "this build doesn't know its note @nonsense", "and it's named: %", plan("serial", "nonsense", "timeout(5)").problem);
}

job_texts :: () {
    list: [2] Job;
    list[0].timeout_s = 5;
    list[0].output_file = "/a b/1-stdout.txt";
    list[0].error_file = "/a b/1-stderr.txt";
    array_add(*list[0].command, "/p q/tests", "name", "", "with\na line");
    list[1].alone = true;
    array_add(*list[1].command, "/p");
    text := text_of_jobs(list);
    back, ok := jobs_of_text(text);
    check(ok && back.count == 2 && back[0].timeout_s == 5 && !back[0].alone && back[0].output_file == "/a b/1-stdout.txt" && back[0].error_file == "/a b/1-stderr.txt", "jobs come back: %", back);
    check(ok && back[0].command.count == 4 && back[0].command[2] == "" && back[0].command[3] == "with\na line" && back[1].alone && back[1].command.count == 1 && back[1].command[0] == "/p", "with their words: %", back);
    back, ok = jobs_of_text("");
    check(ok && back.count == 0, "none");
    second := text_of_jobs(array_view(list, 0, 1)).count;
    for 1..text.count-1 if it != second { _, whole := jobs_of_text(cut(text, 0, it)); check(!whole, "a text that ends after % bytes isn't whole", it); }
    for string.["maybe\05\0a\0b\01\0p\0", "alone\0-5\0a\0b\01\0p\0", "alone\05\0a\0b\00\0"] { _, good := jobs_of_text(it); check(!good, "a job that can't be"); }
}

ended_texts :: () {
    one, two: Ended;
    one.how = .EXITED;
    one.code = -1073741819;                                             // an access violation on Windows
    one.output = "ended 1 1 0 0 0 0 0\n\n\n\n";                          // what a test could print to look like a result
    one.error = "no line end";
    two.how = .SIGNALED;
    two.code = 9;
    two.timed_out = true;
    two.note = "a note";
    text := tprint("%1%2", text_of_ended(1, two), text_of_ended(0, one));   // in the order in which they end
    results: [3] Ended;
    told: [3] bool;
    check(read_ended(text, results, told) && told[0] && told[1] && !told[2], "two of three: %", told);
    check(results[0].how == .EXITED && results[0].code == one.code && !results[0].timed_out && results[0].output == one.output && results[0].error == one.error, "the first: %", results[0]);
    check(results[1].how == .SIGNALED && results[1].code == 9 && results[1].timed_out && results[1].note == "a note" && !results[1].output.count, "the second: %", results[1]);
    for string.["x", "ended 0 1 0 0 0 0\n\n\n\n", "ended 3 1 0 0 0 0 0\n\n\n\n", "ended 0 1 0 0 5 0 0\nabc\n\n\n", "ended 0 4 0 0 0 0 0\n\n\n\n", "ended 0 1 0 0 0 0 0\n\n\n\nended 0 1 0 0 0 0 0\n\n\n\n"] {
        results, told = .{}, .{};
        check(!read_ended(it, results, told), "this isn't a result: \"%\"", it);
    }
    results, told = .{}, .{};
    first := text_of_ended(1, two);
    check(!read_ended(cut(text, 0, first.count + 20), results, told) && told[1] && !told[0], "a runner that was stopped: what it had told counts");
}

main :: () {}
