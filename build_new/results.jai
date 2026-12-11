// Saying what happened. Each result is one line, printed and kept in .build/results/<command>-<library>.txt:
//
//     PASS <what>
//     FAIL <what>: <why>
//     SKIP <what>: <why>          a test that said so itself, as when a model isn't here
//     LATER <what>: <why>         something the old build does, and this one can't yet. It counts as neither passed nor failed
//     DONE <command> <library>: <counts>
//
// The compiler exits with an error when anything failed. But its exit code can't be trusted to say that everything was done: if compile-time
// code in a library calls exit(0), the compiler itself ends there, with exit code 0. So the file starts as one line, UNFINISHED, and
// is only replaced at the very end. A caller that must be sure, such as CI, checks that the file's last line starts with DONE.
//
// Nothing here calls exit. Failing is the last thing a run does, with compiler_report.

results: [..] string;
results_path: string;
passed, failed, skipped, later: int;
later_uncounted: bool;
started: float64;

UNFINISHED :: "UNFINISHED: this run hasn't ended yet, or was stopped before it could say how it went\n";

begin_results :: (command: string, library: string) -> problem: string {
    started = seconds_since_init();
    folder := from_anywhere(".build/results");
    results_path = copy_string(tprint("%/%-%.txt", folder, command, library));
    if !make_folder(folder) return tprint("can't make the folder %", folder);
    // An old result must not be there to be taken for this run's.
    if !write_entire_file(results_path, UNFINISHED) return tprint("can't write %", results_path);
    return "";
}

pass  :: (what: string)              { passed += 1;  add_result("PASS %1", what, ""); }
fail  :: (what: string, why: string) { failed += 1;  add_result("FAIL %1: %2", what, why); }
skip  :: (what: string, why: string) { skipped += 1; add_result("SKIP %1: %2", what, why); }
// `count` is how many things the one line stands for, or 0 when that isn't known.
not_yet :: (what: string, why: string, count := 1) {
    later += count;
    if !count later_uncounted = true;
    add_result("LATER %1: %2", what, why);
}

// Prints the summary, replaces the results file, and makes the compiler exit with an error if anything failed.
finish_results :: (command: string, library: string) {
    uncounted := ifx later_uncounted then ", and others that aren't counted" else "";
    done := tprint("DONE % %: % passed, % failed, % skipped, % not possible here yet%", command, library, passed, failed, skipped, later, uncounted);
    b: String_Builder;
    for results print_to_builder(*b, "%\n", it);
    print_to_builder(*b, "%\n", done);
    text := builder_to_string(*b);
    written := write_entire_file(results_path, text);
    there, read := read_entire_file(results_path);
    if failed {
        print("\n% failed:\n", failed);
        for results if begins(it, "FAIL ") print("  %\n", it);
    }
    print("\n% (% s). Results: %\n", done, formatFloat(seconds_since_init() - started, trailing_width = 1), results_path);
    if !written || !read || there != text compiler_report(tprint("couldn't write %", results_path));
    else if failed compiler_report(tprint("% failed. See the lines that start with FAIL", failed));
}

#scope_file

add_result :: (format: string, what: string, why: string) {
    line := copy_string(one_line(ifx why.count then tprint(format, what, why) else tprint(format, what)));
    array_add(*results, line);
    print("%\n", line);
}
