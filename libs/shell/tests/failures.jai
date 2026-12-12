// What happens when something goes wrong: every failure has to be an error, naming the stage, and none may be taken for the
// end of the data. And the details of running programs that the other files don't reach.
#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";
#import "Thread";
#import "Extensions/Testing";
#import "shell";
#import,dir "helper";

// Runs it and checks that it failed with this in its error, and not with success as its status.
fails_with :: (p: Shell_Pipeline, want: string, loc := #caller_location) -> Shell_Result {
    result, error := run(p);
    expect(contains(error, want), tprint("wanted \"%\" in \"%\"", want, error), loc = loc);
    expect(result.status != .EXITED || result.exit_code != 0, "the status says it went well", loc = loc);
    return result;
}

same_line :: (line: string) -> string { return line; }

a_full_disk_is_an_error :: (t: *Test) {
    // /dev/full takes no write. What a Jai stage writes has to get there as much as what a program does.
    p := to_pipeline(sort());
    p.stdin = from_text("hello\n");
    p.stdout = to_file("/dev/full");
    fails_with(p, "`sort` failed: can't write: No space left");
    p = cmd("echo", "hello") | map_lines(same_line);
    p.stdout = to_file("/dev/full");
    fails_with(p, "`map_lines` (stage 2 of 2) failed: can't write");
    // Also when it's only noticed while there's more to come, and the stage before dies for it.
    p = cmd("yes") | grep("y");
    p.stdout = append_to("/dev/full");
    fails_with(p, "`grep y` (stage 2 of 2) failed: can't write");
    // A program's own failure to write is its own to report.
    c := cmd("cat");
    c.stdin = from_text("hello\n");
    c.stdout = to_file("/dev/full");
    c.stderr = NULL_DEVICE;
    fails_with(c | sort(), "`cat` (stage 1 of 2) exited with code 1");
} @test @only(.LINUX) @timeout(60)

a_stage_that_cannot_read_fails :: (t: *Test) {
    // A folder opens for reading on Unix, and then can't be read.
    dir := scratch(t);
    p := to_pipeline(sort());
    p.stdin = from_file(dir);
    fails_with(p, ifx OS == .WINDOWS then "can't open" else "`sort` failed: can't read: Is a directory");
    p = head(1) | cmd("sort");
    p.stdin = from_file(dir);
    fails_with(p, ifx OS == .WINDOWS then "can't open" else "`head -n 1` (stage 1 of 2) failed: can't read");
} @test

what_a_stage_returns_is_reported :: (t: *Test) {
    child := build_child(t);
    complain :: (input: *Shell_Reader, output: *Shell_Writer, data: *void) -> string {
        while write(output, "z\n") && flush(output) {}
        return "my own words";
    }
    nothing: int;
    // Even if the reader has gone: it chose to call that an error.
    fails_with(stage(complain, *nothing, "complain") | cmd(child, "head", "2"), "`complain` (stage 1 of 2) failed: my own words");
    // The built-in ones don't.
    // (Given nothing to read: without it the first stage reads the tests' own stdin, which may never end.)
    short := map_lines(same_line) | head(1);
    short.stdin = NULL_DEVICE;
    text, error := output(short);
    expect_equal(error, "");
    free(text);
    p := map_lines(same_line) | cmd(child, "head", "2");
    big := talloc_string(2_000_000);
    memset(big.data, #char "\n", big.count);
    p.stdin = from_text(big);
    text, error = output(p);
    expect_equal(error, "");
    free(text);
} @test @timeout(60)

few_descriptors :: (t: *Test) {
    child := build_child(t);
    // With something on its stdin that must not be taken for a pipe's.
    c := cmd(child, "few-descriptors");
    c.stdin = from_text("not this\n");
    c.timeout_ms = 60_000;
    text, error := output(c);
    expect_equal(error, "");
    expect_equal(text, "true true");
    free(text);
} @test @only(.LINUX,.MACOS) @timeout(90)

standard_handles_closed_at_the_start :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    for string.["<&-", ">&-", "2>&-", "<&- >&-", "<&- >&- 2>&-"] {
        answers := inside(tprint("%/answers%", dir, it_index));
        c := cmd("sh", "-c", tprint("\"$0\" capture-three-ways \"$1\" %", it), child, answers);
        c.stdin = NULL_DEVICE;       // where it isn't closed, or it would be the tests' own, which may never end
        c.stdout = NULL_DEVICE;
        c.stderr = NULL_DEVICE;
        _, error := run(c);
        expect_equal(error, "");
        expect_equal(read_text(answers), "[[x]] []\n[text] []\n[to-out] [to-err] []\n[]\n[0 0] []\n[] []\n", it);
    }
} @test @only(.LINUX,.MACOS) @timeout(60)

#if OS != .WINDOWS {
    // With the types that the library and the compiler's POSIX give it.
    c_fcntl :: (fd: s32, command: s32, arguments: ..Any) -> s32 #foreign libc_for_failures "fcntl";
    libc_for_failures :: #system_library "libc";
}

descriptors_are_given_back :: (t: *Test) {
    #if OS != .WINDOWS {
        child := build_child(t);
        dir := scratch(t);
        open_ones :: () -> int { n := 0; for 0..255 if c_fcntl(cast(s32) it, 1) >= 0 n += 1; return n; }
        missing := tprint("%/no/such/file", dir);
        before := open_ones();
        for 1..5 {
            c := cmd(child, "cat");
            c.stdin = from_file(missing);
            r, e := capture(c);
            expect(contains(e, "can't open"), e);
            free_result(*r);
            p := to_pipeline(cmd(child, "cat"));
            p.stdin = from_text("x");
            p.stdout = to_file(missing);
            r, e = run(p);
            expect(contains(e, "can't open"), e);
            c = cmd(child, "cat");
            c.stdout = to_file(missing);
            c.stderr = CAPTURE;
            r, e = capture(cmd(child, "args", "x") | c | sort());
            expect(contains(e, "can't open"), e);
            free_result(*r);
            c = cmd("jai-shell-surely-no-such-program");
            c.stdin = from_text("x");
            r, e = capture(c | cmd(child, "cat"));
            expect(e != "");
            free_result(*r);
        }
        expect_equal(open_ones(), before);
        // And a program gets no more than its own three, though a later stage's files are open when it starts.
        usual, _ := output(cmd(child, "open-descriptors"));
        z := cmd(child, "open-descriptors");
        z.stdin = NULL_DEVICE;
        a := cmd(child, "cat");
        a.stdout = to_file(inside(tprint("%/a", dir)));
        a.stderr = append_to(inside(tprint("%/b", dir)));
        _, error := run(z | a);
        expect_equal(error, "");
        expect_equal(trim(read_text(tprint("%/a", dir))), trim(usual));   // whoever started the tests may have left some
        free(usual);
        // What a redirection makes isn't a program.
        expect(!succeeds(cmd("test", "-x", tprint("%/a", dir))));
    }
} @test @only(.LINUX,.MACOS)

nul_bytes_are_refused :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    check :: (c: Shell_Command, want: string, loc := #caller_location) {
        result, error := run(c);
        expect_equal(result.status, Shell_Status.NOT_STARTED, loc = loc);
        expect(contains(error, "NUL byte") && contains(error, want), error, loc = loc);
    }
    check(cmd(child, "args", "a\0b"), "argument 2");
    check(cmd(tprint("%\0x", child), "args"), "the program's name");
    c := cmd(child, "env", "A");
    set_env(*c, "A", "a\0b");
    check(c, "environment variable A");
    c = cmd(child, "env", "A");
    set_env(*c, "A\0B", "a");
    check(c, "environment variable A\\0B");
    c = cmd(child, "cwd");
    c.dir = tprint("%\0/x", dir);
    check(c, "folder");
    c = cmd(child, "cat");
    c.stdin = from_file(tprint("%\0.txt", #file));
    check(c, "redirection");
    p := to_pipeline(sort());
    p.stdout = to_file(tprint("%/out\0.txt", dir));
    fails_with(p, "redirection");
    // A name that would set another variable isn't one.
    c = cmd(child, "env", "A");
    set_env(*c, "A=B", "x");
    fails_with(to_pipeline(c), "can't be the name");
    // In text they're data like any other.
    c = cmd(child, "cat");
    c.stdin = from_text("a\0b");
    text, error := output(c);
    expect_equal(error, "");
    expect_equal(text, "a\0b");
    free(text);
} @test

exit_on_error_and_trace :: (t: *Test) {
    child := build_child(t);
    c := cmd(child, "exit-on-error");
    c.stderr = CAPTURE;
    result, error := capture(c);
    expect_equal(result.output, "asked: false\n");
    expect_equal(result.exit_code, 1);
    expect(begins_with(result.stderr, "shell: `") && contains(result.stderr, "exited with code 3"), result.stderr);
    free_result(*result);
    c = cmd(child, "trace");
    c.stderr = CAPTURE;
    result, error = capture(c);
    expect_equal(error, "");
    expect_equal(trim(result.output), "[a b]");
    expect(begins_with(result.stderr, "+ ") && ends_with(trim(result.stderr), " args 'a b' | map_lines"), result.stderr);
    free_result(*result);
} @test

die_echo_and_prompt :: (t: *Test) {
    child := build_child(t);
    c := cmd(child, "die", "5");
    c.stderr = CAPTURE;
    c.check = false;
    result, error := run(c);
    expect_equal(result.exit_code, 5);
    expect_equal(trim(result.stderr), "the reason");
    free_result(*result);
    result, error = capture(cmd(child, "echo"));
    text := replace(result.output, "\r", "",, temp);
    expect_equal(text, "one two  words  end\n\n");
    free_result(*result);
    // A line each, the last without its newline, and then the end.
    c = cmd(child, "prompt");
    c.stdin = from_text("first\r\nsecond");
    c.stderr = CAPTURE;
    result, error = capture(c);
    expect_equal(result.output, "[first] true\n[second] true\n[] false\n");
    expect_equal(result.stderr, "question 1? question 2? question 3? ");
    free_result(*result);
} @test

colours :: (t: *Test) {
    child := build_child(t);
    check :: (child: string, want: string, set: ..string, loc := #caller_location) {
        c := cmd(child, "colored");
        for string.["NO_COLOR", "FORCE_COLOR", "TERM"] unset_env(*c, it);
        for set { found, name, value := split_from_left(it, #char "="); set_env(*c, name, value); }
        c.stderr = NULL_DEVICE;
        text, error := output(c);
        expect_equal(error, "", loc = loc);
        expect_equal(text, want, loc = loc);
        free(text);
    }
    PLAIN :: "red|err|false";
    check(child, PLAIN);                              // not a terminal
    check(child, "\e[31mred\e[0m|\e[1merr\e[0m|false", "FORCE_COLOR=1");
    check(child, "\e[31mred\e[0m|\e[1merr\e[0m|false", "FORCE_COLOR=1", "TERM=dumb");
    check(child, PLAIN, "FORCE_COLOR=1", "NO_COLOR=1");
    check(child, PLAIN, "FORCE_COLOR=1", "NO_COLOR=");
    #if OS != .WINDOWS {
        if which("python3") {
            seen := in_terminal(t, "", 8, "/usr/bin/env", "-u", "NO_COLOR", "-u", "FORCE_COLOR", "TERM=xterm", child, "colored");
            expect(begins_with(seen, "\e[31mred\e[0m|\e[1merr\e[0m|true"), seen);
            seen = in_terminal(t, "", 8, "/usr/bin/env", "-u", "NO_COLOR", "-u", "FORCE_COLOR", "TERM=dumb", child, "colored");
            expect(begins_with(seen, "red|err|true"), seen);
        }
    }
} @test

signals_and_statuses :: (t: *Test) {
    child := build_child(t);
    marker := inside(tprint("%/ready", scratch(t)));
    // SIGPIPE is how a stage before the last ends when nobody reads on. In the last, it's a failure like any signal.
    result := fails_with(to_pipeline(cmd("sh", "-c", "kill -PIPE $$")), "killed by signal 13");
    expect_equal(result.signal, 13);
    _, error := run(cmd("sh", "-c", "kill -PIPE $$") | cmd("true"));
    expect_equal(error, "");
    // `check = false` accepts any exit code, and only that.
    c := cmd("sh", "-c", "kill -9 $$");
    c.check = false;
    fails_with(to_pipeline(c), "killed by signal 9");
    c = cmd("sleep", "20");
    c.check = false;
    c.timeout_ms = 100;
    result = fails_with(to_pipeline(c), "timed out after 100 ms");
    expect_equal(result.status, Shell_Status.TIMED_OUT);
    // What this program ignores or has blocked, its children don't.
    text: string;
    text, error = output(cmd(child, "signals-set-aside"));
    expect_equal(error, "");
    expect_equal(text, "SIGNALED 13\nSIGNALED 15");
    free(text);
    // close doesn't ask: a job that takes no notice of SIGTERM goes too.
    job: Shell_Job;
    job, error = start(cmd("sh", "-c", "trap '' TERM; : > \"$0\"; sleep 20; sleep 20", marker));
    expect_equal(error, "");
    began := current_time_monotonic();
    while !file_exists(marker) && to_milliseconds(current_time_monotonic() - began) < 10_000 sleep_milliseconds(5);
    began = current_time_monotonic();
    close(*job);
    expect(to_milliseconds(current_time_monotonic() - began) < 8000, "close waited for it");
} @test @only(.LINUX,.MACOS) @timeout(90)

the_last_failing_stage_decides :: (t: *Test) {
    child := build_child(t);
    result, error := run(cmd(child, "exit", "5") | cmd(child, "exit", "6") | cmd(child, "exit", "0"));
    expect_equal(result.exit_code, 6);
    expect(contains(error, "(stage 1 of 3) exited with code 5; ") && contains(error, "(stage 2 of 3) exited with code 6"), error);
    // And the first error, over several jobs.
    jobs: [3] Shell_Job;
    for *jobs { it.*, error = start(cmd(child, "exit", tprint("%", it_index))); expect_equal(error, ""); }
    expect(contains(wait_all(jobs), "exited with code 1"));
} @test

timeouts_of_jobs_and_stages :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    // The shortest counts, whichever stage has it.
    a, b := cmd(child, "sleep", "20000"), cmd(child, "sleep", "20000");
    a.timeout_ms = 60_000;
    b.timeout_ms = 200;
    fails_with(a | b, "timed out after 200 ms");
    // A stage that had ended by then isn't blamed.
    a = cmd(child, "exit", "0");
    b.timeout_ms = 1500;
    result, error := run(a | b);
    expect_equal(result.status, Shell_Status.TIMED_OUT);
    expect(!contains(error, "stage 1") && contains(error, "(stage 2 of 2) timed out after 1500 ms"), error);
    expect_equal(result.stages[0].status, Shell_Status.EXITED);
    // A job asked about is ended when its time is up, though nobody waits for it.
    job: Shell_Job;
    c := cmd(child, "sleep", "20000");
    c.timeout_ms = 200;
    began := current_time_monotonic();
    job, error = start(c);
    while is_running(*job) && to_milliseconds(current_time_monotonic() - began) < 10_000 sleep_milliseconds(5);
    expect(to_milliseconds(current_time_monotonic() - began) < 9000, "is_running took no notice of the timeout");
    result, error = wait(*job);
    expect_equal(result.status, Shell_Status.TIMED_OUT);
    expect(contains(error, "timed out after 200 ms"), error);
    #if OS != .WINDOWS {
        // Nor does it go on for as long as something outside its group holds what's being captured.
        c = cmd(child, "tree-with-a-job", inside(tprint("%/beat", dir)), "8000");
        c.timeout_ms = 500;
        job, error = start(c, capture_output = true);
        expect_equal(error, "");
        began = current_time_monotonic();
        while is_running(*job) && to_milliseconds(current_time_monotonic() - began) < 7000 sleep_milliseconds(5);
        expect(to_milliseconds(current_time_monotonic() - began) < 6000, "is_running waited for what had escaped");
        result, error = wait(*job);
        expect_equal(result.status, Shell_Status.TIMED_OUT);
        free_result(*result);
    }
} @test @timeout(90)

a_job_that_ended_in_time_did_not_time_out :: (t: *Test) {
    child := build_child(t);
    // However late anyone asks, and whoever asks first.
    for ask: bool.[true, false] {
        c := cmd(child, "args", "done");
        c.timeout_ms = 1000;
        p := to_pipeline(sort());
        p.stdin = from_text("b\na\n");
        p.timeout_ms = 1000;
        jobs: [3] Shell_Job;
        error: string;
        jobs[0], error = start(c, capture_output = true);
        expect_equal(error, "");
        jobs[1], error = start(p, capture_output = true);
        expect_equal(error, "");
        jobs[2], error = start(c | sort() | cmd(child, "cat"), capture_output = true);
        expect_equal(error, "");
        sleep_milliseconds(1600);
        for *jobs {
            if ask expect(!is_running(it), "it had ended long ago");
            result, wait_error := wait(it);
            expect_equal(wait_error, "");
            expect_equal(result.status, Shell_Status.EXITED);
            expect_equal(result.exit_code, 0);
            expect_equal(result.output, ifx it_index == 1 then "a\nb\n" else "[done]\n");
            free_result(*result);
        }
    }
    // If the timeout ended any of it, that's how it ended, whatever the last stage had done by itself.
    p := cmd(child, "sleep", "20000") | cmd(child, "exit", "3");
    p.timeout_ms = 700;
    result := fails_with(p, "(stage 1 of 2) timed out after 700 ms");
    expect_equal(result.status, Shell_Status.TIMED_OUT);
    expect_equal(result.stages[1].exit_code, 3);
} @test @timeout(60)

a_timeout_is_exact_and_says_what_held_it_up :: (t: *Test) {
    child := build_child(t);
    // The program ends at once, and the Jai stage 150 ms after the time is up. A machine that's just then too busy to look in between
    // can take that for a job that had ended, so it has a few tries.
    slow :: (line: string) -> string { sleep_milliseconds(650); return line; }
    result: Shell_Result;
    error: string;
    for 1..5 {
        p := cmd(child, "args", "x") | map_lines(slow);
        p.timeout_ms = 500;
        free_result(*result);
        result, error = capture(p);
        if result.status == .TIMED_OUT break;
    }
    expect_equal(result.status, Shell_Status.TIMED_OUT);
    expect(contains(error, "`map_lines` (stage 2 of 2) timed out after 500 ms: it hadn't finished"), error);
    expect(!contains(error, "stage 1"), error);
    expect_equal(result.stages[0].status, Shell_Status.EXITED);
    expect_equal(result.stages[1].status, Shell_Status.TIMED_OUT);
    free_result(*result);
    // And when all stages have ended, the one that left something behind is named.
    #if OS != .WINDOWS {
        a := cmd("sh", "-c", "sleep 20 > /dev/null & exit 0");
        a.stdin = NULL_DEVICE;
        a.stderr = CAPTURE;
        q := a | cmd(child, "count");
        q.timeout_ms = 500;
        result = fails_with(q, "timed out after 500 ms: `sh -c ");
        expect_equal(result.stages[1].status, Shell_Status.EXITED);
        free_result(*result);
    }
} @test @timeout(60)

// Once the time is up, a thread that has only to read what's there isn't a reason to call it a timeout. Asked of the procedure that
// decides it, since no test can choose such a moment.
what_is_only_catching_up :: (t: *Test) {
    child := build_child(t);
    text, error := output(cmd(child, "catching-up"));
    expect_equal(error, "");
    expect(!contains(text, "WRONG") && ends_with(text, "all asked"), text);
    free(text);
} @test

// ---- Whose processes are signalled, and who collects them ----

a_forked_process_leaves_its_parents_jobs_alone :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    beat := inside(tprint("%/beat", dir));
    c := cmd(child, "forked", beat);
    c.timeout_ms = 30_000;
    began := current_time_monotonic();
    text, error := output(c);
    expect_equal(error, "");
    expect_equal(text, "step 1: ended 15, the job is running true\nfalse false UNKNOWN [this job belongs to the process that this one was forked from]\nstep 2: ended 0, the job is running true\nstep 3: ended 15, the job is running true");
    free(text);
    // What it started itself would hold this program's pipe for 20 s.
    expect(to_milliseconds(current_time_monotonic() - began) < 12_000, "the forked process's own job didn't get its signal");
    size := size_of_file(beat);
    sleep_milliseconds(500);
    expect_equal(size_of_file(beat), size, "the forked process's own job went on");
} @test @only(.LINUX,.MACOS) @timeout(60)

what_somebody_else_collected :: (t: *Test) {
    child := build_child(t);
    c := cmd(child, "collected-elsewhere");
    c.timeout_ms = 15_000;
    text, error := output(c);
    expect_equal(error, "");
    // Ours before, and not after: no group either, and how it ended isn't known, whatever `check` says.
    expect_equal(text, "true false false 0 UNKNOWN [said]\ntrue false false 0 UNKNOWN [said]");
    free(text);
    // A stage that's started afterwards, as its named pipe had nobody at the other end, can't join the group, and gets one of its own.
    pipe := make_pipe(scratch(t), "pipe");
    c = cmd(child, "started-after-the-first-was-collected", pipe);
    c.timeout_ms = 15_000;
    text, error = output(c);
    expect_equal(error, "");
    expect_equal(text, "UNKNOWN EXITED [late\n]");
    free(text);
} @test @only(.LINUX,.MACOS) @timeout(60)

with_sigchld_ignored_nothing_is_started :: (t: *Test) {
    child := build_child(t);
    text, error := output(cmd(child, "sigchld"));
    expect_equal(error, "");
    expect_equal(text, "NOT_STARTED true\na b []\nNOT_STARTED true\na b []\nEXITED []");
    free(text);
} @test @only(.LINUX,.MACOS) @timeout(60)

pipes_do_not_leak_while_threads_make_them :: (t: *Test) {
    child := build_child(t);
    text, error := output(cmd(child, "pipes-and-starts"));
    expect_equal(error, "");
    expect_equal(text, "0 of 300");
    free(text);
} @test @only(.LINUX,.MACOS) @timeout(60)

// ---- Several threads ----

Killer :: struct { job: *Shell_Job; running: bool; second: string; }

a_job_is_killed_while_another_thread_waits :: (t: *Test) {
    child := build_child(t);
    killer :: (thread: *Thread) -> s64 {
        k := cast(*Killer) thread.data;
        sleep_milliseconds(300);
        k.running = is_running(k.job);
        _, error := wait(k.job);
        k.second = copy_string(error);
        kill(k.job, force = true);
        return 0;
    }
    for foreground: bool.[false, true] for captured: bool.[false, true] {
        c := cmd(child, "sleep", "20000");
        c.foreground = foreground;
        job, error := start(c, capture_output = captured);
        expect_equal(error, "");
        k := Killer.{job = *job};
        thread: Thread;
        thread_init(*thread, killer);
        thread.data = *k;
        thread_start(*thread);
        began := current_time_monotonic();
        result, wait_error := wait(*job);
        expect(to_milliseconds(current_time_monotonic() - began) < 10_000, "the kill did nothing");
        #if OS == .WINDOWS { expect_equal(result.exit_code, 1); } else { expect_equal(result.signal, 9); }
        free_result(*result);
        thread_is_done(*thread, -1);
        thread_deinit(*thread);
        expect(k.running, "it was running, and waited for");
        expect(contains(k.second, "another thread is waiting"), k.second);
        free(k.second);
        kill(*job);      // it's over, so nothing
        expect(!is_running(*job));
    }
} @test @timeout(120)

a_kill_comes_while_another_thread_only_reads :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    // The program has ended, and what it left behind, in a group of its own, holds the pipe for 9 s.
    beat := inside(tprint("%/beat", dir));
    job, error := start(cmd(child, "leave-behind-holding-stdout", beat, "9000", inside(tprint("%/pid", dir))), capture_output = true);
    expect_equal(error, "");
    wait_for_beat(beat);
    killer :: (thread: *Thread) -> s64 { sleep_milliseconds(500); kill(cast(*Shell_Job) thread.data); return 0; }
    thread: Thread;
    thread_init(*thread, killer);
    thread.data = *job;
    thread_start(*thread);
    began := current_time_monotonic();
    result, wait_error := wait(*job);
    free_result(*result);
    expect(to_milliseconds(current_time_monotonic() - began) < 5000, "the kill made no difference");
    thread_is_done(*thread, -1);
    thread_deinit(*thread);
} @test @timeout(60)

asking_does_not_change_what_others_see :: (t: *Test) {
    child := build_child(t);
    text, error := output(cmd(child, "asking-on-a-thread"));
    expect_equal(error, "");
    expect_equal(text, "true true");
    free(text);
    // `check` is about whether a failure is an error. Asking whether it succeeds is asking that.
    c := cmd(child, "exit", "3");
    c.check = false;
    expect(!succeeds(c), "a failure passed for a success");
    c.ok_exit_codes = .[3];
    expect(succeeds(c));
    c.argv[2] = "0";
    expect(succeeds(c), "0 is always a success");
} @test @timeout(60)

an_error_outlives_the_callers_temporary_storage :: (t: *Test) {
    child := build_child(t);
    text, error := output(cmd(child, "partly-started"));
    expect_equal(error, "");
    expect_equal(text, "`jai-shell-surely-no-such-program` (stage 2 of 2): no `jai-shell-surely-no-such-program` on PATH");
    free(text);
} @test

// ---- Pipes that somebody doesn't read, or writes nothing to ----

a_timeout_ends_a_stage_that_nobody_reads :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    // The second program has the first one's stdout, and doesn't read it.
    for string.["endless", "a word"] {
        said := inside(tprint("%/said%", dir, it_index));
        _, error := run(cmd(child, "stage-to-my-stdout", said, it) | cmd(child, "sleep", "5000"));
        expect_equal(error, "");
        expect_equal(read_text(said), "TIMED_OUT in time", it);
    }
} @test @timeout(60)

writing_nothing_is_not_the_end :: (t: *Test) {
    child := build_child(t);
    text, error := output(cmd(child, "nothing-in-between"));
    expect_equal(error, "");
    expect_equal(text, "one two");
    free(text);
    text, error = output(cmd(child, "nothing-in-between") | map_lines(same_line));
    expect_equal(error, "");
    expect_equal(text, "one two");
    free(text);
} @test

what_output_takes_off_the_end :: (t: *Test) {
    child := build_child(t);
    check :: (child: string, given: string, want: string, loc := #caller_location) {
        c := cmd(child, "cat");
        c.stdin = from_text(given);
        text, error := output(c);
        expect_equal(error, "", loc = loc);
        expect_equal(text, want, loc = loc);
        free(text);
    }
    check(child, "x\r", "x\r");         // as in a shell
    check(child, "x\n\n", "x");
    check(child, "x\r\n\r\n", "x");     // line ends of Windows are line ends
    check(child, "x\r\r\n", "x\r");
    check(child, "\n", "");
} @test

stderr_to_this_programs_stdout :: (t: *Test) {
    child := build_child(t);
    c := cmd(child, "both-to-my-stdout");
    c.stderr = CAPTURE;
    result, error := capture(c);
    expect_equal(error, "");
    expect_equal(result.output, "to-out\nto-err\n");
    expect_equal(result.stderr, "");
    free_result(*result);
} @test

utf_8_and_utf_16 :: (t: *Test) {
    child := build_child(t);
    text, error := output(cmd(child, "utf-8"));
    expect_equal(error, "");
    expect_equal(text, "all asked");
    free(text);
    #if OS == .WINDOWS {
        fails_with(to_pipeline(cmd(child, "args", "\xFF")), "isn't valid UTF-8");
        p := to_pipeline(sort());
        p.stdin = from_file("\xFF");
        fails_with(p, "isn't valid UTF-8");
        // 20,000 characters of three bytes each are within what Windows allows.
        long := talloc_string(60_000);
        for 0..19_999 memcpy(long.data + it * 3, "日".data, 3);
        text, error = output(cmd(child, "args", long));
        expect_equal(error, "");
        expect_equal(text.count, 60_002);
        free(text);
    }
} @test

// Asked of the procedure that decides it, and never tried.
nothing_but_a_job_is_signalled :: (t: *Test) {
    child := build_child(t);
    text, error := output(cmd(child, "what-may-be-signalled"));
    expect_equal(error, "");
    expect_equal(trim(text), "false false false false true true");
    free(text);
} @test @only(.LINUX,.MACOS)

what_is_known_of_a_named_pipe :: (t: *Test) {
    child := build_child(t);
    c := cmd(child, "who-has-a-named-pipe", make_pipe(scratch(t), "pipe"));
    c.timeout_ms = 20_000;
    text, error := output(c);
    expect_equal(error, "");
    expect(!contains(text, "WRONG") && ends_with(text, "all asked"), text);
    free(text);
} @test @only(.LINUX,.MACOS) @timeout(60)

// A program has the named pipe itself, so nothing is read on its behalf, and what it leaves is there for the next.
readers_of_a_named_pipe_in_turn :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    pipe := make_pipe(dir, "pipe");
    ready := inside(tprint("%/ready", dir));
    writer, error := start(cmd("sh", "-c", "exec 3<>\"$0\"; printf AAAAABBBBBCCCCC >&3; : > \"$1\"; sleep 30", pipe, ready));
    expect_equal(error, "");
    defer close(*writer);
    began := current_time_monotonic();
    while !file_exists(ready) && to_milliseconds(current_time_monotonic() - began) < 10_000 sleep_milliseconds(5);
    for string.["AAAAA", "BBBBB", "CCCCC"] {
        c := cmd(child, "head", "5");
        c.stdin = from_file(pipe);
        c.timeout_ms = 10_000;
        text, text_error := output(c);
        expect_equal(text_error, "");
        expect_equal(text, it);
        free(text);
    }
} @test @only(.LINUX,.MACOS) @timeout(60)

// The other end can come at any time, to a program or a Jai stage, and it gets a pipe that waits like any other.
named_pipes_whose_other_end_comes_late :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    pipe := make_pipe(dir, "pipe");
    stages := Shell_Pipeline.[to_pipeline(cmd(child, "cat")), to_pipeline(map_lines(same_line))];
    for p: stages {
        // As input: nobody for a while, then a writer that has nothing to say at first.
        q := p;
        q.stdin = from_file(pipe);
        q.timeout_ms = 20_000;
        job, error := start(q, capture_output = true);
        expect_equal(error, "");
        sleep_milliseconds(200);
        expect(is_running(*job), "it didn't wait for a writer");
        _, error = run(cmd("sh", "-c", "exec > \"$0\"; sleep 0.4; echo late", pipe));
        expect_equal(error, "");
        result, wait_error := wait(*job);
        expect_equal(wait_error, "");
        expect_equal(result.output, "late\n");
        free_result(*result);
        #if OS == .LINUX {
            // One that has come and gone between two looks, with nothing to say, was there all the same. (macOS can't tell.)
            job, error = start(q, capture_output = true);
            expect_equal(error, "");
            sleep_milliseconds(50);
            _, error = run(cmd("sh", "-c", ": > \"$0\"", pipe));
            expect_equal(error, "");
            result, wait_error = wait(*job);
            expect_equal(wait_error, "");
            expect_equal(result.output, "");
            free_result(*result);
        }
        // As output: nobody for a while, then a reader that takes nothing at first, so the pipe fills.
        big := talloc_string(1_000_000);
        memset(big.data, #char "x", big.count);
        big[big.count - 1] = #char "\n";
        q = p;
        q.stdin = from_text(big);
        q.stdout = to_file(pipe);
        q.timeout_ms = 20_000;
        job, error = start(q);
        expect_equal(error, "");
        sleep_milliseconds(200);
        expect(is_running(*job), "it didn't wait for a reader");
        text: string;
        text, error = output(cmd("sh", "-c", "(sleep 0.4; wc -c) < \"$0\"", pipe));
        expect_equal(error, "");
        expect_equal(trim(text), "1000000");
        free(text);
        result, wait_error = wait(*job);
        expect_equal(wait_error, "");
    }
} @test @only(.LINUX,.MACOS) @timeout(60)

// Someone who has it open for writing and says nothing is enough for the program to start, as in a shell.
a_silent_writer_to_a_named_pipe_is_one :: (t: *Test) {
    dir := scratch(t);
    pipe := make_pipe(dir, "pipe");
    started := inside(tprint("%/started", dir));
    c := cmd("sh", "-c", ": > \"$0\"; cat", started);
    c.stdin = from_file(pipe);
    job, error := start(c, capture_output = true);
    expect_equal(error, "");
    defer close(*job);
    sleep_milliseconds(200);
    expect(!file_exists(started), "it started with nobody at the other end");
    writer: Shell_Job;
    writer, error = start(cmd("sh", "-c", "exec > \"$0\"; sleep 30", pipe));
    expect_equal(error, "");
    defer close(*writer);
    began := current_time_monotonic();
    while !file_exists(started) && to_milliseconds(current_time_monotonic() - began) < 10_000 sleep_milliseconds(5);
    expect(file_exists(started), "it didn't start");
} @test @only(.LINUX,.MACOS) @timeout(60)

// One program both reads a named pipe and writes another, for someone who talks to it through them.
a_coprocess_on_named_pipes :: (t: *Test) {
    dir := scratch(t);
    to, from := make_pipe(dir, "to"), make_pipe(dir, "from");
    c := cmd("sh", "-c", "while read x; do echo \"<$x>\"; done");
    c.stdin = from_file(to);
    c.stdout = to_file(from);
    c.timeout_ms = 20_000;
    job, error := start(c);
    expect_equal(error, "");
    other := cmd("sh", "-c", "exec 3>\"$0\" 4<\"$1\"; for i in 1 2 3; do echo $i >&3; read y <&4; echo $y; done", to, from);
    other.timeout_ms = 20_000;
    text: string;
    text, error = output(other);
    expect_equal(error, "");
    expect_equal(text, "<1>\n<2>\n<3>");
    free(text);
    _, error = wait(*job);
    expect_equal(error, "");
} @test @only(.LINUX,.MACOS) @timeout(60)

// What's wrong with a command is told at once, not once someone has come to its named pipe.
a_missing_program_does_not_wait_for_a_named_pipe :: (t: *Test) {
    dir := scratch(t);
    pipe := make_pipe(dir, "pipe");
    for Shell_Redirect.[to_file(pipe), from_file(pipe)] {
        c := cmd("jai-shell-surely-no-such-program");
        if it.kind == .WRITE_FILE c.stdout = it; else c.stdin = it;
        c.timeout_ms = 10_000;
        result := fails_with(to_pipeline(c), "no `jai-shell-surely-no-such-program` on PATH");
        expect_equal(result.status, Shell_Status.NOT_STARTED);
        job, error := start(c);
        expect(contains(error, "no `jai-shell-surely-no-such-program` on PATH"), error);
        expect(!job.state, "there's a job with nothing in it");
        close(*job);
        // The folder it's to run in, too.
        c = cmd("cat");
        c.dir = tprint("%/missing", dir);
        if it.kind == .WRITE_FILE c.stdout = it; else c.stdin = it;
        c.timeout_ms = 10_000;
        fails_with(to_pipeline(c), "doesn't exist");
    }
} @test @only(.LINUX,.MACOS) @timeout(60)

waiting_for_a_named_pipe_can_be_ended :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    pipe := make_pipe(dir, "pipe");
    started := inside(tprint("%/started", dir));
    c := cmd("sh", "-c", ": > \"$0\"; cat", started);
    for Shell_Redirect.[to_file(pipe), from_file(pipe)] {
        why := ifx it.kind == .WRITE_FILE then tprint("it was waiting for someone to read the named pipe %", pipe) else tprint("it was waiting for someone to write to the named pipe %", pipe);
        stages := Shell_Pipeline.[to_pipeline(c), to_pipeline(map_lines(same_line))];
        for p: stages {
            q := p;
            q.stdin = NULL_DEVICE;
            if it.kind == .WRITE_FILE q.stdout = it; else q.stdin = it;
            // Nothing to wait for: closing one is at once, where a kill otherwise gives pipes a second. (The best of three, on a busy machine.)
            best := 1_000_000;
            for 1..3 {
                job, error := start(q);
                expect_equal(error, "");
                began := current_time_monotonic();
                close(*job);
                best = min(best, to_milliseconds(current_time_monotonic() - began));
            }
            expect(best < 700, tprint("closing it took % ms", best));
            // A kill is told from its having done well.
            job, error := start(q);
            expect_equal(error, "");
            sleep_milliseconds(20);
            kill(*job);
            result, wait_error := wait(*job);
            expect(contains(wait_error, why), wait_error);
            expect(result.exit_code != 0);
            // And so is a timeout.
            q.timeout_ms = 200;
            result = fails_with(q, why);
            expect_equal(result.status, Shell_Status.TIMED_OUT);
        }
    }
    // Nor does any of it start when someone comes after all.
    job, error := start(cmd("sh", "-c", "exec 3<>\"$0\"; sleep 0.3", pipe));
    expect_equal(error, "");
    wait(*job);
    expect(!file_exists(started), "a job that was ended started its program");
    // With two, the one that nobody has come to is named.
    other := make_pipe(dir, "other");
    d := cmd("cat");
    d.stdin = from_file(pipe);
    d.stdout = to_file(other);
    d.timeout_ms = 700;
    writer: Shell_Job;
    writer, error = start(cmd("sh", "-c", "exec 3<>\"$0\"; sleep 30", pipe));
    expect_equal(error, "");
    fails_with(to_pipeline(d), tprint("someone to read the named pipe %", other));
    close(*writer);
} @test @only(.LINUX,.MACOS) @timeout(60)

// If it's gone by the time someone could have come, that's an error, and no ordinary file takes its place.
a_named_pipe_that_is_removed :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    pipe := make_pipe(dir, "pipe");
    stages := Shell_Pipeline.[to_pipeline(cmd(child, "args", "x")), to_pipeline(map_lines(same_line))];
    for p: stages {
        q := p;
        q.stdin = NULL_DEVICE;
        q.stdout = to_file(pipe);
        q.timeout_ms = 10_000;
        job, error := start(q);
        expect_equal(error, "");
        moved := inside(tprint("%/moved", dir));
        _, error = run(cmd("mv", pipe, moved));
        expect_equal(error, "");
        result, wait_error := wait(*job);
        expect(contains(wait_error, "can't open") && contains(wait_error, "for writing"), wait_error);
        expect(result.exit_code != 0 || result.status != .EXITED);
        expect(!file_exists(pipe), "a file took the named pipe's place");
        _, error = run(cmd("mv", moved, pipe));
        expect_equal(error, "");
    }
} @test @only(.LINUX,.MACOS) @timeout(60)

named_pipes :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    pipe := make_pipe(dir, "pipe");
    error: string;
    quick :: (p: Shell_Pipeline) -> Shell_Pipeline { q := p; q.timeout_ms = 20_000; return q; }
    check :: (p: Shell_Pipeline, want: string, loc := #caller_location) {
        text, error := output(quick(p));
        expect_equal(error, "", loc = loc);
        expect_equal(text, want, loc = loc);
        free(text);
    }
    // Opening one waits for its other end, which here is a stage that hasn't started: first as input, then as output.
    reader := cmd("cat");
    reader.stdin = from_file(pipe);
    check(cmd("sh", "-c", "echo through > \"$0\"", pipe) | reader, "through");
    writer := cmd("echo", "through");
    for Shell_Redirect.[to_file(pipe), append_to(pipe)] {
        writer.stdout = it;
        check(writer | cmd("cat", pipe), "through");
    }
    // To and from Jai stages, and more than any pipe holds.
    big := talloc_string(3_000_000);
    memset(big.data, #char "x", big.count);
    p := to_pipeline(map_lines(same_line));
    p.stdin = from_text(big);
    p.stdout = to_file(pipe);
    job: Shell_Job;
    job, error = start(quick(p));
    expect_equal(error, "");
    q := tr("x", "y") | cmd(child, "count");
    q.stdin = from_file(pipe);
    check(q, "3000001 1");
    result, wait_error := wait(*job);
    expect_equal(wait_error, "");
    // With someone there already, the program writes to it itself, and can wait for room as ever.
    job, error = start(cmd("sh", "-c", "(sleep 0.5; wc -c) < \"$0\"", pipe), capture_output = true);
    expect_equal(error, "");
    sleep_milliseconds(300);
    c_out := cmd(child, "gen", "20000");
    c_out.stdout = to_file(pipe);
    check(to_pipeline(c_out), "");
    result, wait_error = wait(*job);
    expect_equal(trim(result.output), "1000000");
    free_result(*result);
    // Someone who keeps it open doesn't hold up a program that has read enough.
    job, error = start(cmd("sh", "-c", "exec > \"$0\"; echo one; echo two; sleep 15", pipe));
    expect_equal(error, "");
    first := cmd("head", "-n", "1");
    first.stdin = from_file(pipe);
    began := current_time_monotonic();
    check(to_pipeline(first), "one");
    expect(to_milliseconds(current_time_monotonic() - began) < 8000, "it waited for the other writer");
    close(*job);
    // One that nobody ever opens: starting comes back, and a timeout or a close ends it.
    ways := Shell_Redirect.[to_file(pipe), from_file(pipe)];
    for *ways {
        c := cmd(child, "cat");
        if it.kind == .WRITE_FILE { c = cmd(child, "args", "x"); c.stdout = it.*; }
        else c.stdin = it.*;
        began = current_time_monotonic();
        job, error = start(c);
        expect_equal(error, "");
        close(*job);
        c.timeout_ms = 300;
        result = fails_with(to_pipeline(c), "timed out after 300 ms");
        expect_equal(result.status, Shell_Status.TIMED_OUT);
        expect(to_milliseconds(current_time_monotonic() - began) < 12_000);
    }
    // It's still there and still a named pipe, and no ordinary file has taken its place.
    expect(succeeds(cmd("test", "-p", pipe)));
    // What can't be opened at all is refused before anything starts.
    c := cmd("sh", "-c", ": > \"$0\"", inside(tprint("%/started", dir)));
    c.stdin = from_file(tprint("%/missing", dir));
    fails_with(to_pipeline(c), "can't open");
    expect(!file_exists(tprint("%/started", dir)));
} @test @only(.LINUX,.MACOS) @timeout(120)

text_that_cannot_be_read :: (t: *Test) {
    child := build_child(t);
    // The write to the program's stdin fails, for an address with nothing at it. The program itself does well.
    c := cmd(child, "cat");
    c.stdin = from_text(string.{10, cast(*u8) 4096});
    result := fails_with(to_pipeline(c), "writing its input failed");
    expect_equal(result.exit_code, 1);
} @test

starting_nothing_is_an_error :: (t: *Test) {
    child := build_child(t);
    job, error := start(cmd("jai-shell-surely-no-such-program"));
    expect(contains(error, "no `jai-shell-surely-no-such-program` on PATH"), error);
    expect(!is_running(*job));
    result, wait_error := wait(*job);        // safe, with nothing to say
    expect_equal(wait_error, "");
    // In part, it's a job, and wait reports what's missing.
    job, error = start(cmd("jai-shell-surely-no-such-program") | cmd(child, "count"), capture_output = true);
    expect_equal(error, "");
    result, wait_error = wait(*job);
    expect_equal(result.output, "0 0\n");
    expect(contains(wait_error, "(stage 1 of 2): no `jai-shell"), wait_error);
    free_result(*result);
} @test

the_end_of_stderr_in_an_error :: (t: *Test) {
    child := build_child(t);
    c := cmd(child, "lines-to-stderr", "4");
    c.stderr = CAPTURE;
    result, error := run(c);
    expect(ends_with(error, "exited with code 4: line 2 | line 3 | line 4"), error);
    free_result(*result);
    // Also out of more than is kept for it.
    c = cmd(child, "lines-to-stderr", "1234");
    c.stderr = CAPTURE;
    result, error = run(c);
    expect(ends_with(error, ": line 1232 | line 1233 | line 1234"), error);
    expect(begins_with(result.stages[0].stderr_tail, "line "), result.stages[0].stderr_tail);
    for split_lines(result.stages[0].stderr_tail,, temp) expect(string_to_int(slice(it, 5, it.count - 5)) == 1234 - result_lines(result.stages[0].stderr_tail) + 1 + it_index, it);
    free_result(*result);
} @test

result_lines :: (text: string) -> int { return wc(text).lines; }

whose_stdin_and_which_path :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    // A command's own stdin wins over its pipeline's.
    c := cmd(child, "cat");
    c.stdin = from_text("its own");
    p := c | cmd(child, "cat");
    p.stdin = from_text("the pipeline's");
    text, error := output(p);
    expect_equal(error, "");
    expect_equal(text, "its own");
    free(text);
    // A job without one reads this program's, which here is a pipe and not a terminal.
    c = cmd(child, "job-reading-stdin");
    c.stdin = from_text("passed on");
    text, error = output(c);
    expect_equal(text, "passed on[]");
    free(text);
    // An empty environment is the child's: the program is found as ever, unless it has said there's no PATH.
    c = cmd(ifx OS == .WINDOWS then "cmd" else "sh", ifx OS == .WINDOWS then "/c" else "-c", "exit 0");
    c.clear_env = true;
    _, error = run(c);
    expect_equal(error, "");
    unset_env(*c, "PATH");
    fails_with(to_pipeline(c), "on PATH");
    // Nor is a folder a program by its path.
    expect_equal(which(dir), "");
    fails_with(to_pipeline(cmd(dir)), "doesn't exist or isn't executable");
    // A folder of the program's name isn't the program.
    make_folder(tprint("%/first/child.exe", dir));
    make_folder(tprint("%/first/child", dir));
    make_folder(tprint("%/second", dir));
    expect(copy_program(child, inside(tprint("%/second/child%", dir, ifx OS == .WINDOWS then ".exe" else ""))));
    c = cmd("child", "args", "found");
    set_env(*c, "PATH", tprint("%1/first%2%1/second", dir, ifx OS == .WINDOWS then ";" else ":"));
    text, error = output(c);
    expect_equal(error, "");
    expect_equal(text, "[found]");
    free(text);
    // Line endings of either kind come off the end.
    c = cmd(child, "cat");
    c.stdin = from_text("a\r\nb\r\n\r\n");
    text, error = output(c);
    expect_equal(text, "a\r\nb");
    free(text);
    // Each can go to the other, but not both.
    c = cmd(child, "both");
    c.stdout = TO_STDERR;
    c.stderr = TO_STDOUT;
    fails_with(to_pipeline(c), "can't each go to the other");
} @test
