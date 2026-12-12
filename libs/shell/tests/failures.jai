// What happens when something goes wrong: every failure has to be an error, naming the stage, and none may be taken for the
// end of the data. And the details of running programs that the other files don't reach.
#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";
#import "Extensions/Testing";
#import "shell";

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
    text, error := output(map_lines(same_line) | head(1));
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
        c.stdout = NULL_DEVICE;
        c.stderr = NULL_DEVICE;
        _, error := run(c);
        expect_equal(error, "");
        got := read_text(answers);
        // Its own stdin is the tests', which may hold anything, unless it's closed: then there's nothing to count.
        want := "[[x]] []\n[text] []\n[to-out] [to-err] []\n[]\n";
        if begins_with(it, "<") want = tprint("%[0 0] []\n[] []\n", want);
        else if got.count > want.count got.count = want.count;
        expect_equal(got, want, it);
    }
} @test @only(.LINUX,.MACOS) @timeout(60)

#if OS != .WINDOWS {
    c_fcntl :: (fd: s32, command: s32) -> s32 #foreign libc_for_failures "fcntl";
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

named_pipes :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    pipe := inside(tprint("%/pipe", dir));
    _, error := run(cmd("mkfifo", pipe));
    expect_equal(error, "");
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
    for *Shell_Redirect.[to_file(pipe), from_file(pipe)] {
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
