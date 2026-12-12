// Question: does the new build's test runner work in a compiled program here? Several threads each start tests with posix_spawn, each in a process group of its own, wait with waitid without
// reaping (WNOWAIT), and end a test's group at its time limit and after its end. The files are the build's own, unchanged, from ci/build-switch at 091b089:
//     helpers/test_runner/text.jai          helpers/test_runner/test_jobs.jai     helpers/test_runner/signals.jai
//     helpers/test_runner/test_process.jai  helpers/test_runner/test_threads.jai
//
// What's signalled: only processes that this program started itself, by the ID that starting them gave, and their groups. signal_target decides that, in signals.jai. First this probe tries the
// decision on IDs that mayn't be signalled, and starts nothing if one is let through. The tests are this program again, and what they leave behind ends by itself within 5 seconds.
#import "Basic";
#import "File";
#import "File_Utilities";
#load "helpers/test_runner/text.jai";
#load "helpers/test_runner/test_jobs.jai";
#load "helpers/test_runner/test_process.jai";
#load "helpers/test_runner/test_threads.jai";

ID :: "test_runner_process";

Kind :: struct {
    name: string;
    count: int;
    timeout_s: int;
    alone: bool;
}
KINDS :: Kind.[
    .{"pass", 8, 10, false},
    .{"fail", 4, 10, false},
    .{"abort", 2, 10, false},     // ends itself by a signal
    .{"crash", 2, 10, false},     // how that ends is the compiler's own business
    .{"big", 4, 10, false},       // more than a pipe holds, on both outputs
    .{"long", 3, 1, false},       // past its time limit
    .{"leaves", 3, 10, false},    // ends at once, and leaves a shell in its group
    .{"moves", 3, 1, false},      // moves to this program's group, and then goes past its time limit
    .{"pass", 2, 10, true},
];
BIG :: 300_000;

kinds:   [..] string;
jobs:    [..] Job;
results: [..] Ended;
took:    [..] float64;

main :: () {
    #if OS == .WINDOWS {
        print("INFO %: not this platform, skipped on %\n", ID, OS);
    } else {
        words := get_command_line_arguments();
        if words.count == 4 && words[1] == "child" { be_a_test(words[2], words[3]); return; }
        print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
        wrong := what_the_decision_lets_through();
        if wrong.count { print("FAIL %: nothing was started or signalled: the decision about process IDs is wrong here: %\n", ID, wrong); return; }
        if !begins(words[0], "/") { print("FAIL %: nothing was started: this program doesn't know its own full path\n", ID); return; }

        dir := scratch_dir();
        n := 1;
        while file_exists(tprint("%/try_%", dir, n)) n += 1;
        files := tprint("%/try_%", dir, n);
        make_directory_if_it_does_not_exist(files);
        for kind: KINDS for 1..kind.count {
            job: Job;
            number := jobs.count;
            job.alone = kind.alone;
            job.timeout_s = kind.timeout_s;
            job.output_file = tprint("%/%.out", files, number);
            job.error_file = tprint("%/%.err", files, number);
            write_entire_file(job.output_file, "");
            write_entire_file(job.error_file, "");
            array_add(*job.command, words[0], "child", kind.name, tprint("%/%.late", files, number));
            array_add(*jobs, job);
            array_add(*kinds, kind.name);
        }
        array_resize(*results, jobs.count);
        array_resize(*took, jobs.count);
        start := seconds_since_init();
        run_jobs(jobs, 8, (number: int) {
            before := seconds_since_init();
            results[number] = run_test_program(jobs[number]);
            took[number] = seconds_since_init() - before;
        });
        all_took := seconds_since_init() - start;
        sleep_milliseconds(5000);  // a test that still ran, or what one left, would have written its file by now

        bad := 0;
        lines: [..] string;
        for results {
            problem := problem_with(kinds[it_index], it, took[it_index], file_exists(jobs[it_index].command[3]));
            if !problem.count continue;
            bad += 1;
            array_add(*lines, tprint("% %: %", kinds[it_index], it_index, problem));
        }
        // One after another they'd take at least the 6 seconds of those that reach their limit.
        at_once := all_took < 5;
        print("% %: % of % tests ended as they should, from 8 threads in % ms\n", ifx bad == 0 && at_once then "PASS" else "FAIL", ID, jobs.count - bad, jobs.count, cast(int) (all_took * 1000));
        for lines print("INFO %: %\n", ID, it);
        for results if kinds[it_index] == "crash" { print("INFO %: a crash ended by %, code %, with % bytes on its standard error\n", ID, it.how, it.code, it.error.count); break; }
    }
}

#if OS != .WINDOWS {

problem_with :: (kind: string, e: Ended, seconds: float64, late: bool) -> string {
    said := tprint("%, code %, timed out %, % and % bytes, after % ms, note \"%\"", e.how, e.code, e.timed_out, e.output.count, e.error.count, cast(int) (seconds * 1000), e.note);
    ok := false;
    if kind == {
        case "pass";   ok = e.how == .EXITED && e.code == 0 && !e.timed_out && e.output == "fine\n" && e.error == "";
        case "fail";   ok = e.how == .EXITED && e.code == 3 && !e.timed_out && e.output == "" && e.error == "wrong\n";
        case "abort";  ok = e.how == .SIGNALED && e.code == 6 && !e.timed_out;
        case "crash";  ok = !e.timed_out && e.how != .NOT_STARTED && !(e.how == .EXITED && e.code == 0);
        case "big";    ok = e.how == .EXITED && e.code == 0 && e.output.count == BIG && e.error.count == BIG;
        case "long";   ok = e.how == .SIGNALED && e.code == 9 && e.timed_out && seconds < 3;
        case "leaves"; ok = e.how == .EXITED && e.code == 0 && !e.timed_out && e.output == "left\n" && seconds < 3;
        case "moves";  ok = e.how == .SIGNALED && e.code == 9 && e.timed_out && e.output == "moved\n" && seconds < 3;
    }
    if ok && late        return tprint("it ended as it should, and something of it went on afterwards (%)", said);
    if ok && e.note.count return said;
    if ok return "";
    return said;
}

// What the tests do. Each ends by itself, whatever the runner does.
be_a_test :: (kind: string, late: string) {
    if kind == {
        case "pass";   print("fine\n");
        case "fail";   print("wrong\n", to_standard_error = true); exit(3);
        case "abort";  test_abort();
        case "crash";  p: *int; p.* = 1;
        case "big";
            b: String_Builder;
            for 1..BIG/10 append(*b, "123456789\n");
            text := builder_to_string(*b);
            write_string(text);
            write_string(text, to_standard_error = true);
        case "long";
            sleep_milliseconds(4000);
            write_entire_file(late, "late");
        case "leaves";
            test_system(temp_c_string(tprint("(sleep 4; echo late > '%') > /dev/null 2>&1 &", late)));
            print("left\n");
        case "moves";
            group := test_getpgid(test_getppid());
            if test_setpgid(0, group) == 0 && test_getpgid(0) == group print("moved\n");
            sleep_milliseconds(4000);
            write_entire_file(late, "late");
        case; exit(9);
    }
}

// The table of ci/build-switch's tests/build/signals.jai. It signals nothing.
what_the_decision_lets_through :: () -> string {
    own := Own_Ids.{process = 1000, parent = 900, group = 800, parent_group = 700};
    for leads: bool.[true, false] {
        for int.[0, 1, -1, -2, -1000, -5000, 1000, 900, 800, 700, LARGEST_ID + 1, 0x7fff_ffff, 0x8000_0000, 0xffff_ffff, 0x1_0000_0000, 0x1_0000_0001, 0x1_0000_1388, -0xffff_ffff, 0x7fff_ffff_ffff_ffff] {
            target, why := signal_target(.{it, leads, false}, own);
            if target != 0 || !why.count return tprint("% isn't refused", it);
        }
        for int.[2, 699, 701, 5000, LARGEST_ID] {
            wanted := it;
            if leads wanted = -it;
            target, why := signal_target(.{it, leads, false}, own);
            if target != wanted || why.count return tprint("% gives %", it, target);
            target, why = signal_target(.{it, leads, true}, own);
            if target != 0 || !why.count return tprint("% isn't refused once it's reaped", it);
        }
        for Own_Ids.[.{0, 900, 800, 700}, .{-1, 900, 800, 700}, .{1000, -1, 800, 700}, .{1000, 900, -1, 700}, .{1000, 900, 800, -1}] {
            target, why := signal_target(.{5000, leads, false}, it);
            if target != 0 || !why.count return "an ID isn't refused when the program's own aren't known";
        }
    }
    nothing: Started;
    target, why := signal_target(nothing, own);
    if target != 0 || !why.count return "nothing was started, and that isn't refused";
    mine := own_ids();
    if mine.process < 2 || mine.process != test_getpid() || mine.parent < 0 || mine.group < 1 || mine.parent_group < 0 return "the program doesn't know its own IDs";
    for int.[mine.process, mine.parent, mine.group, mine.parent_group] {
        target, why = signal_target(.{it, true, false}, mine);
        if target != 0 || !why.count return "one of the program's own IDs isn't refused";
    }
    for int.[mine.process, mine.parent, 1] if it > 0 && state_of(it) != .NOT_OURS return "a process that isn't the program's child is taken for one";
    return "";
}

libc_for_the_tests :: #system_library "libc";
test_abort   :: () #foreign libc_for_the_tests "abort";
test_system  :: (command: *u8) -> s32 #foreign libc_for_the_tests "system";
test_getpid  :: () -> s32 #foreign libc_for_the_tests "getpid";
test_getppid :: () -> s32 #foreign libc_for_the_tests "getppid";
test_getpgid :: (process: s32) -> s32 #foreign libc_for_the_tests "getpgid";
test_setpgid :: (process: s32, group: s32) -> s32 #foreign libc_for_the_tests "setpgid";

}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

scratch_dir :: () -> string {
    out := tprint("%.out", here());
    make_directory_if_it_does_not_exist(out);
    dir := tprint("%/%", out, ID);
    make_directory_if_it_does_not_exist(dir);
    return dir;
}
