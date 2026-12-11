// Checks how build_new/ reads the first line of a program that is a test:  jaic tests/build/pieces.jai
//
// It works at compile time, as the build does, and the compile fails if a check does. Nothing is started, stopped or written.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#load "../../build_new/text.jai";
#load "../../build_new/program_header.jai";

#run {
    set_build_options_dc(.{do_output = false});
    headers();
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

main :: () {}
