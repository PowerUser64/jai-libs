// Checks of small decisions in build_new/ that a whole run reaches too rarely, or not safely:  jaic tests/build/pieces.jai
//
// It works at compile time, as the build does, and the compile fails if a check does. Nothing is started, stopped or written.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#load "../../build_new/text.jai";
#load "../../build_new/disk.jai";
#load "../../build_new/program_header.jai";
#load "../../build_new/packages.jai";
#load "../../build_new/libraries.jai";

#run {
    set_build_options_dc(.{do_output = false});
    groups();
    headers();
    paths();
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

// A signal to the wrong group would reach this build, or every process that the user has.
groups :: () {
    for string.["", "0", "1", "-1", "-5", " ", "x", "12 13", "12x", "1e3", "99999999999", "2147483648", "000", "001", "777"] check(group_to_stop(it, 777) == 0, "\"%\" names no group to stop: %", it, group_to_stop(it, 777));
    check(group_to_stop("4321\n", 777) == 4321, "what a test writes");
    check(group_to_stop("2", 777) == 2 && group_to_stop("2147483647", 777) == 2147483647, "the smallest and the largest");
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

paths :: () {
    for string.["a", "a/b.txt", "a/..b", "a..b/c", "."] check(is_safe_path(it), "% is safe", it);
    for string.["", "/a", "..", "a/..", "../a", "a/../b", "C:/a", "a\\b", "-x", "a*", "a?b", "a[b", "a\nb"] check(!is_safe_path(it), "\"%\" isn't safe", it);
}

main :: () {}
