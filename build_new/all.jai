// `all`: what the old build did when it was given no command. One run for every library, or for those named, in steps:
//
//     libs                        the archives of all of them, and of what they need, as `libs` with the same names and words
//     test <library>              then for each library in turn: its tests, the examples in its doc comments and the programs in its README
//     test <library> in=<example> the tests of each of its example folders that has a tests/ folder
//     examples <library>          its examples
//     integration, demo           every library together, when none was named
//
// Each step is what a run of its own with that command would be. It has the same results file, .build/results/<command>-<library>.txt, takes the same lock of its library's .build and
// lets go of it after, and gets a folder of its own for its programs, which is cleared if it passed. What an earlier run left in a library's .build is cleared by its first step, and not
// by the later ones, which would take the files of a step that failed. So a run of one library that's going on makes that step fail, and the others go
// on. A step that fails doesn't stop the next. The run's own file, all-all.txt, or all-several.txt or all-<library> when they were named, has a line for each step: PASS or FAIL, its
// counts and its file. The compiler exits with an error when a step failed. All the while `all` holds the lock of the repository's .build, as `libs` of several libraries does.
//
// Memory: Jacket keeps what every program took to compile until the run ends (docs/BUILD_PLAN.md has numbers), so this needs much more than a run of one library. On Linux, what
// the compiler holds is printed after each step.

All_Step :: struct {
    command: string;
    library: *Library;     // null for those of every library
    example: *Library;     // an example folder, for its tests
}

// Returns how many steps failed.
run_all :: (these: [] Library, named: bool, options: Provide_Options) -> failed_steps: int {
    steps: [..] All_Step;
    array_add(*steps, .{command = "libs"});
    for * these {
        array_add(*steps, .{command = "test", library = it});
        for * example: it.example_folders if file_exists(from_anywhere(tprint("%/tests", example.folder)))
            array_add(*steps, .{command = "test", library = it, example = example});
        array_add(*steps, .{command = "examples", library = it});
    }
    if !named {
        array_add(*steps, .{command = "integration"});
        array_add(*steps, .{command = "demo"});
    }
    print("% steps\n", steps.count);

    // Compiled here, into this run's own folder, and not into a step's, which goes away.
    compile_archive_tool();
    compile_test_runner();

    all_file, all_path, all_started := results_file, results_path, started;
    outer_run := this_run;
    outer_lock := run_lock;
    lines, whys: [..] string;
    oks: [..] bool;
    visited: [..] string;   // libraries that a step has been in
    for step: steps {
        name := step_results_name(step, these, named);
        what := copy_string(tprint("% %", step.command, name));
        print("\n==== step % of %: % ====\n", it_index + 1, steps.count, what);
        forget_results();
        tests_there.count = 0;
        tests_that_ran = 0;
        l: Library;
        if step.library l = step.library.*;
        first_there := !step.library || !has(visited, l.name);
        if step.library add_once(*visited, l.name);
        problem, took_lock := begin_run(ifx step.library then l else Library.{}, repository_locked = true, clear_earlier = first_there);
        if !problem.count problem = begin_results(step.command, name);
        why := problem;
        counts := "";
        if !problem.count {
            if step.command == {
                case "libs";        for these provide_archive(it, options);
                case "test";        if step.example test_example_folder(l, step.example.*, options); else test_library(l, options);
                case "examples";    build_examples(l, options);
                case "integration"; #through;
                case "demo";        build_combined(step.command);
            }
            end_run(keep = step.command == "demo");
            why = finish_results(step.command, name);
            counts = tprint("% passed, % failed, % skipped", passed, failed, skipped);
            if later counts = tprint("%, % not possible here yet", counts, later);
            counts = tprint("%: .build/results/%", counts, results_file);
        }
        if took_lock unlock(run_lock);
        this_run = outer_run;
        run_lock = outer_lock;
        results_file = all_file;
        results_path = all_path;
        started = all_started;
        array_add(*lines, copy_string(ifx counts.count then tprint("%: %", what, counts) else what));
        array_add(*whys, copy_string(why));
        array_add(*oks, !why.count);
        memory := memory_held();
        if memory.count print("memory  after %: %\n", what, memory);
        keep_all_so_far(lines, oks, whys);
    }

    forget_results();
    for lines {
        if oks[it_index] pass(it);
        else             fail(it, whys[it_index]);
    }
    more_for_done = ". Each is a step, with a results file of its own";
    return failed;
}

#scope_file

step_results_name :: (s: All_Step, these: [] Library, named: bool) -> string {
    if s.example return tprint("%-in-%", s.library.name, s.example.name);
    if s.library return s.library.name;
    if s.command == "libs" && named return ifx these.count == 1 then these[0].name else "several";
    return "all";
}

// all's own file, while it goes on. The results are written when it ends: until then the lines for the steps are only here.
keep_all_so_far :: (lines: [] string, oks: [] bool, whys: [] string) {
    b: String_Builder;
    for lines {
        if oks[it_index] print_to_builder(*b, "PASS %\n", it);
        else             print_to_builder(*b, "FAIL %: %\n", it, one_line(whys[it_index]));
    }
    print_to_builder(*b, "%\n", UNFINISHED);
    problem := write_file(owned("", .RESULTS), results_file, builder_to_string(*b));
    if problem.count print("note  %\n", problem);
}

// What this process holds now, and at most, where the system says: "3.1 GB, at most 4.2 GB".
memory_held :: () -> string {
    #if OS != .LINUX return "";
    else {
        text := read_unsized_file("/proc/self/status");
        now, most: string;
        for lines_of(text) {
            if begins(it, "VmRSS:") now = gigabytes(from(it, 6));
            if begins(it, "VmHWM:") most = gigabytes(from(it, 6));
        }
        if !now.count || !most.count return "";
        return tprint("%, at most %", now, most);
    }
}

gigabytes :: (kilobytes: string) -> string {
    text := trimmed(kilobytes);
    if ends(text, "kB") text = trimmed(cut(text, 0, text.count - 2));
    n := whole_number(text);
    if n < 0 return "";
    return tprint("% GB", formatFloat(n / (1024.0 * 1024.0), trailing_width = 1));
}
