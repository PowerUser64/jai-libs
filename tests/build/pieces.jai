// Checks what build_new/ reads and decides about tests: the first line of a program that is one, a test's notes, the examples in doc comments and README programs, and what the build and its test
// runner tell each other:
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
#load "../../build_new/test_verdict.jai";
#load "../../build_new/doc_examples.jai";
#load "../../build_new/readme_blocks.jai";

#run {
    set_build_options_dc(.{do_output = false});
    headers();
    notes();
    job_texts();
    ended_texts();
    examples();
    readmes();
    verdicts();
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
    T :: string.["round_trip", "a_round_trip_of_zeros", "bindings/x/tests/mutants/no_tag.jai"];
    chosen :: (texts: ..string) -> string { names: [..] string; for T if is_chosen(it, texts) array_add(*names, it); return joined(names, " "); }
    check(chosen() == joined(T, " ") && chosen("zeros") == T[1] && chosen("round_trip") == tprint("% %", T[0], T[1]) && chosen("no_tag", "zeros") == tprint("% %", T[1], T[2]) && chosen("nothing") == "", "tests chosen by a part of their names");
    check(nothing_chosen_ran(string.["a"], 0).count > 0 && !nothing_chosen_ran(string.["a"], 1).count && !nothing_chosen_ran(string.[], 0).count, "chosen tests that were all skipped are a problem");
    check(only_chosen(string.[]) == "" && only_chosen(string.["a", "b c"]) == ", only those with a or b c in their names", "the last line says that only some were asked for: %", only_chosen(string.["a", "b c"]));
    check(joined(texts_without_a_test(string.["zeros", "gone", "no_tag", "x y"], T), ",") == "gone,x y" && !texts_without_a_test(string.[], T).count, "a text that finds none");
    check(plan("serial", "nonsense", "timeout(5)").problem == "this build doesn't know its note @nonsense", "and it's named: %", plan("serial", "nonsense", "timeout(5)").problem);
}

job_texts :: () {
    list: [2] Job;
    list[0].timeout_s = 5;
    list[0].output_file = "/a b/1-stdout.txt";
    list[0].error_file = "/a b/1-stderr.txt";
    array_add(*list[0].command, "/p q/tests", "name", "", "with\na line");
    list[1].alone = true;
    list[1].may_leave_nothing = true;
    array_add(*list[1].command, "/p");
    text := text_of_jobs(list);
    back, ok := jobs_of_text(text);
    check(ok && back.count == 2 && back[0].timeout_s == 5 && !back[0].alone && back[0].output_file == "/a b/1-stdout.txt" && back[0].error_file == "/a b/1-stderr.txt", "jobs come back: %", back);
    check(ok && back[0].command.count == 4 && back[0].command[2] == "" && back[0].command[3] == "with\na line" && back[1].alone && back[1].may_leave_nothing && !back[0].may_leave_nothing && back[1].command.count == 1 && back[1].command[0] == "/p", "with their words: %", back);
    back, ok = jobs_of_text("");
    check(ok && back.count == 0, "none");
    second := text_of_jobs(array_view(list, 0, 1)).count;
    for 1..text.count-1 if it != second { _, whole := jobs_of_text(cut(text, 0, it)); check(!whole, "a text that ends after % bytes isn't whole", it); }
    for string.["maybe\0leaves nothing\05\0a\0b\01\0p\0", "alone\0maybe\05\0a\0b\01\0p\0", "alone\0leaves nothing\0-5\0a\0b\01\0p\0", "alone\0leaves nothing\05\0a\0b\00\0"] { _, good := jobs_of_text(it); check(!good, "a job that can't be"); }
}

ended_texts :: () {
    one, two: Ended;
    one.how = .EXITED;
    one.code = -1073741819;                                             // an access violation on Windows
    one.output = "ended 1 1 0 0 0 0 0 0\n\n\n\n";                          // what a test could print to look like a result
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
    for string.["x", "ended 0 1 0 0 0 0 0\n\n\n\n", "ended 3 1 0 0 0 0 0 0\n\n\n\n", "ended 0 1 0 0 0 5 0 0\nabc\n\n\n", "ended 0 4 0 0 0 0 0 0\n\n\n\n", "ended 0 1 0 0 2 0 0 0\n\n\n\n",
                "ended 0 1 0 0 0 0 0 0\n\n\n\nended 0 1 0 0 0 0 0 0\n\n\n\n"] {
        results, told = .{}, .{};
        check(!read_ended(it, results, told), "this isn't a result: \"%\"", it);
    }
    for string.["", "ok  a\n", "integration test: \n", "integration test: 5 of 9 checks FAILED, 0 skipped\n", "x integration test: 5 checks passed\n", "demo: 5 checks passed\n", "integration test: many checks passed\n",
                "integration test: 5 checks passed\nintegration test: 1 of 5 checks FAILED, 0 skipped\n"]
        check(checks_passed(it, "integration test") == -1, "\"%\" doesn't say that it got to its end", it);
    check(checks_passed("ok  a\nintegration test: 114 checks passed, 4 skipped\r\nmore\n", "integration test") == 114 && checks_passed("demo: 0 checks passed, 1 skipped", "demo") == 0, "what they say at the end");
    good: Ended;
    good.how = .EXITED;
    nothing: Ended;
    check(how_it_failed(good, 120) == "" && how_it_failed(nothing, 120) == "it was built, and couldn't be started" && how_it_failed(one, 120) == "it ended with exit code 0xc0000005", "how a program failed: %", how_it_failed(one, 120));
    check(how_it_failed(two, 120) == "it was stopped after 120 s, with what it had started", "one that's out of time: %", how_it_failed(two, 120));
    good.timed_out = true;
    check(holds(how_it_failed(good, 120), "still held its output"), "out of time, though it ended well: %", how_it_failed(good, 120));
    good.timed_out = false;
    good.left_running = true;
    check(holds(how_it_failed(good, 120), "was still running"), "one that leaves something running: %", how_it_failed(good, 120));
    group, running := group_in_stat("77 (a (b) c) S 5 70 70 0 -1");
    check(group == 70 && running, "a process's group: % %", group, running);
    for string.["77 (x) Z 5 70 70", "77 (x) X 5 70 70", "77 (x) S 5", "", "77"] { group, running = group_in_stat(it); check(!running, "\"%\" isn't a running process", it); }
    two.timed_out = false;
    check(how_it_failed(two, 120) == "it was ended by signal 9", "one that was ended by a signal");
    gone: Ended;
    gone.how = .LOST;
    check(how_it_failed(gone, 120) == "how it ended was lost", "one whose end is lost has failed: %", how_it_failed(gone, 120));

    results, told = .{}, .{};
    first := text_of_ended(1, two);
    check(!read_ended(cut(text, 0, first.count + 20), results, told) && told[1] && !told[0], "a runner that was stopped: what it had told counts");
}

EXAMPLES :: #string END
// A module.
//
// ```jai
// a := one();
//
//     indented := 2;
// ```
//
// ```
// not Jai
// ```
#import "Basic";

// ```jai,no_run
// b();
// ```
// ```c
// int c;
// ```
// ```jai, ignore
// d();
// ```
f :: () { x := "// ```jai"; }
    // ```jai
    //     not at the start of a line
    // ```
// ```jai,frobnicate
// e();
// ```
// ```jai
// cut off
g :: () {}
// ```jai
// never ends
END

examples :: () {
    all := doc_examples_in(EXAMPLES);
    lines: [..] int;
    for all array_add(*lines, it.line);
    wanted := int.[3, 14, 20, 24, 27, 30, 33];
    same := lines.count == wanted.count;
    if same for wanted if lines[it_index] != it same = false;
    check(same, "where the examples are: %", lines);
    if !same return;
    check(all[0].code.count == 3 && all[0].code[0] == "a := one();" && all[0].code[1] == "" && all[0].code[2] == "    indented := 2;" && !all[0].options.count && !all[0].problem.count, "the first: %", all[0]);
    check(all[1].options.count == 1 && all[1].options[0] == "no_run" && all[2].options[0] == "ignore" && !all[1].problem.count && !all[2].problem.count, "what comes after jai");
    check(all[3].code.count == 1 && all[3].code[0] == "    not at the start of a line" && !all[3].problem.count, "an indented comment: %", all[3]);
    check(holds(all[4].problem, "`frobnicate`") && holds(all[5].problem, "its comment ends") && holds(all[6].problem, "the file ends"), "what's wrong with the others: %, %, %", all[4].problem, all[5].problem, all[6].problem);

    // Each of these is taken, with `x();` as its code. `jacket test` takes them too.
    for string.["// ```jai\n// x();\n// ```\n", "//```jai\n//x();\n//```\n", "//   ```jai\n//   x();\n//   ```\n", "/// ```jai\n/// x();\n/// ```\n", "// ``` jai\n// x();\n// ```\n", "    // ```jai\n    // x();\n    // ```\n", "\t// ```jai\r\n\t// x();\r\n\t// ```\r\n"] {
        e := doc_examples_in(it);
        check(e.count == 1 && !e[0].problem.count && e[0].code.count == 1 && e[0].code[0] == "x();" && !e[0].options.count, "\"%\": %", it, e);
    }
    for string.["// ```jai no_run\n// x();\n// ```", "// ```jai,no_run\n// x();\n// ```", "// ```jai , no_run\n// x();\n// ```"] {
        e := doc_examples_in(it);
        check(e.count == 1 && !e[0].problem.count && e[0].options.count == 1 && e[0].options[0] == "no_run", "\"%\": %", it, e);
    }
    // And each of these has a problem, and its line.
    for string.["\n// ````jai\n// x();\n// ````\n", "\n/*\n```jai\nx();\n```\n*/\n", "\n// ```Jai\n// x();\n// ```\n", "\n// ```jai no_run frobnicate\n// x();\n// ```\n"] {
        e := doc_examples_in(it);
        check(e.count == 1 && e[0].problem.count > 0 && e[0].line == (ifx begins(it, "\n/*") then 3 else 2), "\"%\" is told: %", it, e);
    }
    // What's shown inside a longer fence isn't an example, nor are other languages.
    for string.["// ````text\n// ```jai\n// x();\n// ```\n// ````\n", "// ```c\n// x();\n// ```\n", "// ```\n// x();\n// ```\n", "// ```jaiscript\n// x();\n// ```\n", "x := 1;   // ```jai\n// y\n// ```\n// z\n"]
        check(!doc_examples_in(it).count, "\"%\" is none: %", it, doc_examples_in(it));
    check(doc_examples_in("").count == 0 && doc_examples_in("// ```jai\r\n// x();\r\n// ```\r\n")[0].code[0] == "x();", "no text, and Windows' line ends");

    // Each line stays where it was, so that the compiler's messages name it.
    e: Doc_Example;
    e.line = 4;
    for string.["#import \"Math\";  // why", "x := sqrt(4.0);", "assert(x == 2);"] array_add(*e.code, it);
    text := lines_of(text_of_doc_example(e, "lib/part"));
    check(text[0] == "" && text[1] == "" && text[2] == "" && text[4] == "" && text[5] == "x := sqrt(4.0);" && text[6] == "assert(x == 2);" && text[7] == "}" && text[8] == "#import \"Math\";  // why", "a body: %", text);
    check(holds(text[3], "#import \"Basic\"; #import \"lib/part\";") && ends(text[3], "jai_libs_example :: (t: *Jai_Libs_Testing.Test) {"), "what comes before it: %", text[3]);
    e.code.count = 0;
    for string.["#import \"lib/part\";", "main :: () {", "    f();", "}"] array_add(*e.code, it);
    text = lines_of(text_of_doc_example(e, "lib/part"));
    check(holds(text[3], "#import \"Basic\";") && !holds(text[3], "lib/part") && text[4] == e.code[0] && text[5] == "main :: () {" && text[7] == "}" && holds(text[8], "{ main(); }"), "one with a main, which imports the library itself: %", text);

    program := text_of_doc_program(string.["a.jai", "", "c.jai"], bool.[true, true, false]);
    check(holds(program, "Doc_0 :: #import,file \"a.jai\";") && holds(program, "if name == \"0\" Jai_Libs_Testing.testing_example(Doc_0.jai_libs_example);") && !holds(program, "Doc_1"), "the program with them: %", program);
    check(holds(program, "if name == \"not run\" Doc_2.jai_libs_example(null);") && !holds(program, "name == \"2\""), "one that's only type-checked is named in it, and never run: %", program);
}

Verdict_Case :: struct { note: string; how: string; code: s32; output, error: string; wanted: Verdict; says: string; }   // `how` is exited, signalled, not started, lost or timed out

SAID_PASS :: "printed\n@@test 7-1 pass\n";
SAID_FAIL :: "@@test 7-1 check failed at t.jai:3:4: too large\n@@test 7-1 fail 1 too large\n";

VERDICT_CASES :: Verdict_Case.[
    .{"", "exited",       0, SAID_PASS, "", .PASS, ""},
    .{"", "exited",       0, "@@test 7-1 skip no model\n", "", .SKIP, "no model"},
    .{"", "exited",       1, SAID_FAIL, "", .FAIL, "too large"},
    .{"", "exited",       0, SAID_FAIL, "", .FAIL, "too large"},
    .{"", "exited",       0, "@@test 8-1 pass\n", "", .FAIL, "ended early"},             // another run's mark
    .{"", "exited",       0, "", "",        .FAIL, "ended early"},
    .{"", "exited",       3, SAID_PASS, "", .FAIL, "exit code 3 after its result"},
    .{"", "signalled",   11, "", "",        .FAIL, "ended by signal 11"},
    .{"", "timed out",    9, SAID_PASS, "", .FAIL, "timed out after 120 s"},
    .{"", "not started",  0, "", "",        .FAIL, "couldn't be started"},
    .{"", "lost",         0, SAID_PASS, "", .FAIL, "how it ended isn't known"},
    .{"should_fail", "exited",      1, SAID_FAIL, "", .PASS, ""},
    .{"should_fail", "signalled",  11, "", "",        .PASS, ""},
    .{"should_fail", "exited",      0, SAID_PASS, "", .FAIL, "it should fail, and didn't"},
    .{"should_fail", "exited",      0, "", "",        .FAIL, "ended early"},
    .{"should_fail", "timed out",   9, "", "",        .FAIL, "timed out"},
    .{"should_fail", "not started", 0, "", "",        .FAIL, "couldn't be started"},
    .{"should_fail", "lost",        0, "", "",        .FAIL, "how it ended isn't known"},   // which counted as a crash once, and passed
    .{"should_fail(\"large\")", "exited",    1, SAID_FAIL, "", .PASS, ""},
    .{"should_fail(\"small\")", "exited",    1, SAID_FAIL, "", .FAIL, "without saying \"small\""},
    .{"should_fail(\"small\")", "signalled", 6, "small\n", "", .FAIL, "without saying"},    // it only printed it
    .{"should_fail(\"small\")", "signalled", 6, "", "too small\n", .PASS, ""},
    .{"should_fail(\"small\")", "lost",      0, "", "too small\n", .FAIL, "isn't known"},
];

// A README: a program, a part, one that's only built, one in a numbered step, one of another language with a ```jai shown inside, a ```jai in a line of text, and the rest.
README :: #string END
# A library

```jai
#import "Basic";
#import "zstd";

main :: () {
    print("x\n");
}
```

```jai,ignore
x := compress("a");
```

```jai,no_run
main :: () {}
```

1. Save it:

   ```jai
   main :: () {
       if true {
     }
   }
   ```

````md
```jai
main :: () { exit(9); }
```
````

Write ```jai`, as here.

~~~jai
main :: () {}
~~~

```sh
jaic x.jai
```

```jai
x := 1;  // no main
mainly :: () {}
```

```Jai
main :: () {}
```

```jai, no_run frobnicate
main :: () {}
```

```jai
main :: () {}
END

readmes :: () {
    all := readme_blocks_in(README);
    lines: [..] int;
    for all array_add(*lines, it.line);
    wanted := int.[3, 12, 16, 22, 37, 45, 50, 54, 58];
    same := lines.count == wanted.count;
    if same for wanted if lines[it_index] != it same = false;
    check(same, "where the README's blocks are: %", lines);
    if !same return;
    check(all[0].code.count == 6 && all[0].code[0] == "#import \"Basic\";" && all[0].code[4] == "    print(\"x\\n\");" && all[0].has_main && !all[0].options.count && !all[0].problem.count, "the first: %", all[0]);
    check(readme_way(all[0]) == .RUN, "a program is run");
    check(all[1].options.count == 1 && all[1].options[0] == "ignore" && !all[1].has_main && readme_way(all[1]) == .SKIP, "a part of one: %", all[1]);
    check(all[2].options.count == 1 && all[2].options[0] == "no_run" && readme_way(all[2]) == .BUILD, "one that's only built: %", all[2]);
    // In a numbered step: the three spaces of its fence go, and no more.
    check(all[3].code.count == 4 && all[3].code[0] == "main :: () {" && all[3].code[1] == "    if true {" && all[3].code[2] == "  }" && all[3].has_main && readme_way(all[3]) == .RUN, "indented in a list: %", all[3]);
    check(all[4].has_main && !all[4].problem.count && readme_way(all[4]) == .RUN, "one with tildes: %", all[4]);
    way, why := readme_way(all[5]);
    check(!all[5].has_main && way == .SKIP && holds(why, "no `main`"), "plain ```jai without a main is a part, with a word: % %", way, why);
    way, why = readme_way(all[6]);
    check(way == .WRONG && holds(why, "\"Jai\""), "the language as Jai: %", why);
    way, why = readme_way(all[7]);
    check(way == .WRONG && holds(why, "`frobnicate`"), "a word it doesn't know: %", why);
    way, why = readme_way(all[8]);
    check(way == .WRONG && holds(why, "the file ends"), "one that isn't closed: %", why);

    // Taken, with `x();` as its code.
    for string.["```jai\nx();\n```\n", "~~~jai\nx();\n~~~\n", "  ```jai\n  x();\n  ```", "```jai\r\nx();\r\n```\r\n", "```` jai\nx();\n````\n", "```jai\nx();\n`````\n", "- a\n\n      ```jai\n      x();\n      ```\n"] {
        b := readme_blocks_in(it);
        check(b.count == 1 && !b[0].problem.count && b[0].code.count == 1 && b[0].code[0] == "x();", "\"%\": %", it, b);
    }
    // None, as they're other languages or aren't fences, or what's inside a longer fence.
    for string.["```\nx();\n```\n", "```c\nx();\n```\n", "```jaiscript\nx();\n```\n", "````\n```jai\nx();\n```\n````\n", "~~~\n```jai\nx();\n```\n~~~\n", "a ```jai\nx();\n", "``jai\nx();\n``\n", "```jai`\nx();\n"]
        check(!readme_blocks_in(it).count, "\"%\" is none: %", it, readme_blocks_in(it));
    // A closing fence of the other kind, or shorter, doesn't end one.
    b := readme_blocks_in("````jai\nmain :: () {}\n```\n~~~~\n````\n");
    check(b.count == 1 && b[0].code.count == 3 && !b[0].problem.count, "a shorter fence inside: %", b);

    // What it imports, of this repository's libraries.
    is_ours :: (name: string) -> bool { return name == "zstd" || name == "sqlite" || name == "tiny"; }
    code :: (lines: ..string) -> Readme_Block { b: Readme_Block; for lines array_add(*b.code, it); return b; }
    names := readme_imports(code("#import \"Basic\";", "#import \"zstd\";", "Orm :: #import \"sqlite/orm\";", "#import \"zstd\";", "// #import \"tiny\";", "#import,file \"tiny.jai\";", "x :: 1; #import \"tiny\"(A = 1);"), is_ours);
    check(names.count == 3 && names[0] == "zstd" && names[1] == "sqlite" && names[2] == "tiny", "the libraries it imports, in their order and each once: %", names);
    check(!readme_imports(code("#import \"Basic\";", "main :: () {}"), is_ours).count, "none of ours");
}

verdicts :: () {
    for VERDICT_CASES {
        e: Ended;
        e.code = it.code;
        e.output = it.output;
        e.error = it.error;
        e.timed_out = it.how == "timed out";
        if it.how == { case "exited"; e.how = .EXITED; case "signalled"; e.how = .SIGNALED; case "timed out"; e.how = .SIGNALED; case "not started"; e.how = .NOT_STARTED; case "lost"; e.how = .LOST; }
        notes: [..] string;
        if it.note.count array_add(*notes, it.note);
        verdict, text := verdict_of(read_notes(notes, "LINUX"), e, "7-1");
        check(verdict == it.wanted && holds(text, it.says), "case %, @% and %: % \"%\"", it_index, it.note, it.how, verdict, text);
    }
    check(unknown_end("the test runner didn't say") == "how it ended isn't known: the test runner didn't say", "one that the runner never told of");
    lost: Ended;
    lost.how = .LOST;
    list: [1] Ended;
    told: [1] bool;
    check(read_ended(text_of_ended(0, lost), list, told) && told[0] && list[0].how == .LOST, "one that's lost comes back from the runner as that");
    for bool.[true, false] check(why_untold(lost, it) == "how the test runner ended was lost", "a runner that's lost itself: %", why_untold(lost, it));
}

main :: () {}
