// Saying what happened. Each result is one line, printed and kept in .build/results/<command>-<library>.txt:
//
//     PASS <what>
//     FAIL <what>: <why>
//     SKIP <what>: <why>          a test that said so itself, as when a model isn't here
//     LATER <what>: <why>         something the old build does, and this one can't yet. It counts as neither passed nor failed
//     REJECTED <what>             `rejections` only: a program that didn't compile, as it must not. Whether it was for the right reason is for
//                                 check_rejections to say: see rejections.jai
//     UNCOMPARED <what>           `generate` only: a raw module that came out and compiles, on a platform where its text isn't compared with git's
//     DONE <command> <library>: <counts>
//
// The compiler exits with an error when anything failed. But its exit code can't be trusted to say that everything was done: if compile-time
// code in a library calls exit(0), both compilers end there, with exit code 0. So until the very end the file's last line starts with UNFINISHED. A
// caller that must be sure, such as CI, checks that it starts with DONE.
//
// The official compiler also loses what was printed and is still in a buffer when compile-time code calls exit. So the file is written again at each
// result and before each compile: it then says what came before, and what was being compiled.
//
// Nothing here calls exit, for that reason. Failing is the last thing a run does, with compiler_report, which keeps what was printed.

results: [..] string;
results_path: string;      // for messages
results_file: string;      // its name in .build/results
passed, failed, skipped, later, rejected, uncompared: int;
later_uncounted: bool;
more_for_done: string;     // what the last line says after the counts
started: float64;

UNFINISHED :: "UNFINISHED: this run hasn't ended yet, or was stopped before it could say how it went";

begin_results :: (command: string, library: string) -> problem: string {
    started = seconds_since_init();
    place := owned("", .RESULTS);
    problem := make_place(place, new = false);
    if problem.count return problem;
    results_file = copy_string(tprint("%-%.txt", command, library));
    results_path = path_of(place, results_file);
    // An old result must not be there to be taken for this run's.
    return keep_results_so_far("");
}

// Writes the results there are, and that they aren't all. `doing` is what's being done now, or "".
keep_results_so_far :: (doing: string) -> problem: string {
    if !results_file.count return "";
    b: String_Builder;
    for results print_to_builder(*b, "%\n", it);
    if doing.count print_to_builder(*b, "%. It was %\n", UNFINISHED, doing);
    else           print_to_builder(*b, "%\n", UNFINISHED);
    return write_file(owned("", .RESULTS), results_file, builder_to_string(*b));
}

pass  :: (what: string)              { passed += 1;  add_result("PASS %1", what, ""); }
fail  :: (what: string, why: string) { failed += 1;  add_result("FAIL %1: %2", what, why); }
skip  :: (what: string, why: string) { skipped += 1; add_result("SKIP %1: %2", what, why); }
reject :: (what: string)             { rejected += 1; add_result("REJECTED %1", what, ""); }
not_compared :: (what: string)       { uncompared += 1; add_result("UNCOMPARED %1", what, ""); }
// `count` is how many things the one line stands for, or 0 when that isn't known.
not_yet :: (what: string, why: string, count := 1) {
    later += count;
    if !count later_uncounted = true;
    add_result("LATER %1: %2", what, why);
}

// Prints the summary and replaces the results file. Returns why the compiler should exit with an error, for the last thing that the run does, or "".
finish_results :: (command: string, library: string) -> error: string {
    uncounted := ifx later_uncounted then ", and others that aren't counted" else "";
    not_compiled := ifx command == "rejections" then tprint(", % rejected for reasons still to be checked", rejected) else "";
    done := tprint("DONE % %: % passed, % failed, % skipped, % not possible here yet%", command, library, passed, failed, skipped, later, uncounted);
    done = tprint("%1%2", done, not_compiled);
    if uncompared done = tprint("%1, % tried and not compared", done, uncompared);
    done = tprint("%1%2", done, more_for_done);
    b: String_Builder;
    for results print_to_builder(*b, "%\n", it);
    print_to_builder(*b, "%\n", done);
    text := builder_to_string(*b);
    problem := write_file(owned("", .RESULTS), results_file, text);
    there, read := read_entire_file(results_path);
    if failed {
        print("\n% failed:\n", failed);
        for results if begins(it, "FAIL ") print("  %\n", it);
    }
    print("\n% (% s). Results: %\n", done, formatFloat(seconds_since_init() - started, trailing_width = 1), results_path);
    if problem.count || !read || there != text return tprint("couldn't write %", results_path);
    if failed return tprint("% failed. See the lines that start with FAIL", failed);
    return "";
}

// A fresh start for the next step of `all`, which has results of its own, as a run of its own would.
forget_results :: () {
    results.count = 0;   // the lines stay where they are, as copies of them are kept
    passed = 0; failed = 0; skipped = 0; later = 0; rejected = 0; uncompared = 0;
    later_uncounted = false;
    more_for_done = "";
}

#scope_file

add_result :: (format: string, what: string, why: string) {
    line := copy_string(one_line(ifx why.count then tprint(format, what, why) else tprint(format, what)));
    array_add(*results, line);
    print("%\n", line);
    keep_results_so_far("");
}
