// Checks what happens when the test runner is cut off, or loses its parent.
//     jaic tests/build/runner.jai -exe <program>, and then <program> <a new or empty folder>
//
// The program plays every part itself: it starts itself as the runner, and the runner starts it as the tests. It starts nothing else but a shell, and sends no signal: the runner that's cut off ends itself,
// and the one without a parent was started by a shell that has ended.
#import "Basic";
#import "File";
#import "File_Utilities";
#load "../../build_new/text.jai";
#load "../../build_new/test_jobs.jai";
#load "../../build_new/signals.jai";
#load "../../build_new/test_process.jai";
#load "../../build_new/test_threads.jai";
#load "../../build_new/watch_parent.jai";
#import "Process";
#if OS != .WINDOWS Posix :: #import "POSIX";

checks, failures: int;

check :: (ok: bool, what: string, args: ..Any) {
    checks += 1;
    if ok return;
    failures += 1;
    print("FAIL ");
    print(what, ..args);
    print("\n");
}

// ---- As the runner ----

jobs: [..] Job;
telling: Mutex;
way: string;
told_by_this := 0;

runner :: (file: string) {
    text := read_entire_file(file);
    jobs = jobs_of_text(text);
    end_with_the_parent();
    init(*telling);
    if way == "ends at once" exit(0);
    run_jobs(jobs, 1, (number: int) {
        ended := text_of_ended(number, run_test_program(jobs[number]));
        lock(*telling);
        told_by_this += 1;
        if told_by_this == 3 {
            if way == "ends with 0" exit(0);
            if way == "ends with 5" exit(5);
            if way == "crashes"     { nowhere: *int; nowhere.* = 1; }
            if way == "ends in the middle of a result" { part := ended; part.count -= 3; write_string(part); exit(0); }
        }
        write_string(ended);
        unlock(*telling);
    });
}

// ---- As the one that starts it ----

JOBS :: 6;

main :: () {
    words := get_command_line_arguments();
    if words.count == 2 && words[1] == "test"  { print("ran\n"); return; }
    #if OS == .LINUX if words.count == 2 && words[1] == "core limit" { print("%\n", core_limit()); return; }
    if words.count == 2 && words[1] == "waits" { sleep_milliseconds(15_000); return; }
    if words.count == 4 && words[1] == "runner" { way = words[2]; runner(words[3]); return; }
    if words.count != 2 { print("usage: <program> <a new or empty folder>\n"); exit(2); }
    folder := words[1];
    make_directory_if_it_does_not_exist(folder);
    this := get_absolute_path(words[0]);

    cut_off(this, folder, "goes to its end",                  passed = JOBS, code = 0);
    cut_off(this, folder, "ends at once",                     passed = 0,    code = 0);
    cut_off(this, folder, "ends with 0",                      passed = 2,    code = 0);
    cut_off(this, folder, "ends with 5",                      passed = 2,    code = 5);
    cut_off(this, folder, "ends in the middle of a result",   passed = 2,    code = 0);
    cut_off(this, folder, "crashes",                          passed = 2,    code = -1);
    #if OS != .WINDOWS without_a_parent(this, folder);
    #if OS != .WINDOWS not_programs(folder);
    #if OS == .LINUX   without_core_dumps(this, folder);
    print("DONE runner: % checks, % failed\n", checks, failures);
    if failures exit(1);
}

job_file :: (this: string, folder: string, what: string, count: int) -> string {
    list: [..] Job;
    for 1..count {
        job: Job;
        job.timeout_s = 10;
        job.output_file = sprint("%/%-out", folder, it);
        job.error_file  = sprint("%/%-err", folder, it);
        write_entire_file(job.output_file, "");
        write_entire_file(job.error_file, "");
        array_add(*job.command, this, what);
        array_add(*list, job);
    }
    file := sprint("%/jobs", folder);
    write_entire_file(file, text_of_jobs(list));
    return file;
}

// `code` is the runner's exit code, or -1 for any that isn't 0.
cut_off :: (this: string, folder: string, how: string, passed: int, code: int) {
    result, output := run_command(this, "runner", how, job_file(this, folder, "test", JOBS), capture_and_return_output = true);
    results: [JOBS] Ended;
    told: [JOBS] bool;
    understood := read_ended(output, results, told);
    right := 0;
    for told if it && results[it_index].how == .EXITED && results[it_index].code == 0 && trimmed(results[it_index].output) == "ran" right += 1;
    any := 0;
    for told if it any += 1;
    check(right == passed && any == passed, "a runner that %: % results came and % are right, not %", how, any, right, passed);
    as_wanted := result.type == .EXITED && result.exit_code == code;
    if code < 0 as_wanted = result.type != .EXITED || result.exit_code != 0;
    check(as_wanted, "a runner that %: it ended so: %", how, result);
    check(understood == (how != "ends in the middle of a result"), "a runner that %: what it printed is whole: %", how, understood);

    ended: Ended;
    ended.how  = ifx result.type == .EXITED then .EXITED else .SIGNALED;
    ended.code = ifx result.type == .EXITED then result.exit_code else result.signal;
    why := why_untold(ended, understood);
    says := "didn't say";
    if how == "ends with 5"                    says = "exit code 5";
    if how == "crashes"                        says = "the test runner";
    if how == "ends in the middle of a result" says = "isn't understood";
    check(holds(why, says), "a runner that %: the others' reason is \"%\"", how, why);
}

#if OS != .WINDOWS {
    without_a_parent :: (this: string, folder: string) {
        file := job_file(this, folder, "waits", 1);
        // The shell has the runner in the background, says its ID and ends.
        _, output := run_command("/bin/sh", "-c", "\"$0\" runner \"goes to its end\" \"$1\" > /dev/null 2>&1 < /dev/null & echo $!; sleep 1", this, file, capture_and_return_output = true);
        id := whole_number(trimmed(output));
        check(id > 1, "the shell says which process it started: \"%\"", output);
        if id < 2 return;
        start := seconds_since_init();
        while process_is_there(id) && seconds_since_init() - start < 8 sleep_milliseconds(50);
        took := seconds_since_init() - start;
        check(took < 3, "a runner whose parent has ended ends too, and not after its test's time limit: it took % s", took);
    }
}

#if OS != .WINDOWS {
    // A file that's marked as a program and isn't one can't be started. On macOS a shell would run it if posix_spawnp were asked, and end with 0 for an empty one. Linux has never done that here, so only a Mac
    // shows whether this would be noticed.
    not_programs :: (folder: string) {
        for string.["", "echo hello\n"] {
            path := sprint("%/%/not a program %", get_working_directory(), folder, it_index);
            if begins(folder, "/") path = sprint("%/not a program %", folder, it_index);
            write_entire_file(path, it);
            check(Posix.chmod(temp_c_string(path), 0x1ed) == 0, "% is marked as a program", path);     // 0755
            job: Job;
            job.timeout_s = 10;
            job.output_file = sprint("%-out", path);
            job.error_file  = sprint("%-err", path);
            write_entire_file(job.output_file, "");
            write_entire_file(job.error_file, "");
            array_add(*job.command, path);
            ended := run_test_program(job);
            check(ended.how == .NOT_STARTED && !ended.output.count, "a file with \"%\" in it isn't started: %", it, ended);
        }
        // But a name is still looked for.
        job: Job;
        job.timeout_s = 10;
        job.output_file = sprint("%/name-out", folder);
        job.error_file  = sprint("%/name-err", folder);
        write_entire_file(job.output_file, "");
        write_entire_file(job.error_file, "");
        array_add(*job.command, "true");
        ended := run_test_program(job);
        check(ended.how == .EXITED && !ended.code, "a name without a slash is found in PATH: %", ended);
    }
}

#if OS == .LINUX {
    libc_for_limits :: #system_library "libc";
    c_getrlimit_here :: (what: s32, limits: *u64) -> s32 #foreign libc_for_limits "getrlimit";
    c_setrlimit_here :: (what: s32, limits: *u64) -> s32 #foreign libc_for_limits "setrlimit";
    CORE :: 4;

    core_limit :: () -> s64 {
        limits: [2] u64;
        c_getrlimit_here(CORE, limits.data);
        return cast,no_check(s64) limits[0];
    }

    without_core_dumps :: (this: string, folder: string) {
        // Whoever started this may have set the limit to 1 already, as a sandbox does. Then it would prove nothing, so it's another first.
        limits: [2] u64;
        c_getrlimit_here(CORE, limits.data);
        if limits[1] < 2 { print("note  core dumps can't be allowed here, so whether the runner forbids them wasn't tried\n"); return; }
        limits[0] = 2;
        check(c_setrlimit_here(CORE, limits.data) == 0 && core_limit() == 2, "a limit that isn't the runner's: %", core_limit());
        _, output := run_command(this, "runner", "goes to its end", job_file(this, folder, "core limit", 1), capture_and_return_output = true);
        results: [1] Ended;
        told: [1] bool;
        read_ended(output, results, told);
        check(told[0] && trimmed(results[0].output) == "1", "what the runner starts has a core limit of 1: \"%\"", results[0].output);
        check(core_limit() == 2, "and nothing else has: %", core_limit());
    }
}
