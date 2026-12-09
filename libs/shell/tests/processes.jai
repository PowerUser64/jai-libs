// The process layer on every platform, against a real child process (helper/child.jai, built here with jaic): exit
// codes, pipes, large data, redirection, the environment, the working directory, timeouts and kills. Where Windows
// and Unix really differ, each has its own assertion, and libs/shell/README.md says so.
#import "Basic";
#import "String";
#import "File";
#import "Extensions/Testing";
#import "shell";

// Builds the child inside this test's temporary folder (a third of a second), and gives its path.
build_child :: (t: *Test, name := "child") -> string {
    dir := copy_string(temp_dir(t),, temp);
    source := tprint("%helper/child.jai", #filepath);
    #if OS == .WINDOWS exe := tprint("%/%.exe", dir, name);
    else exe := tprint("%/%", dir, name);
    if !which("jaic") {
        expect(false, "these tests build their child process with jaic, which must be on PATH");
        return exe;
    }
    c := cmd("jaic", source, "-exe", exe);
    _, error := run(c);
    expect_equal(error, "");
    return exe;
}

exit_codes :: (t: *Test) {
    child := build_child(t);
    for code: int.[0, 1, 3, 42, 255] {
        c := cmd(child, "exit", tprint("%", code));
        c.check = false;
        result, error := run(c);
        expect_equal(error, "");
        expect_equal(result.status, Shell_Status.EXITED);
        expect_equal(result.exit_code, code);
    }
    // Unix keeps the low 8 bits of an exit code; Windows keeps all 32.
    c := cmd(child, "exit", "300");
    c.check = false;
    result, error := run(c);
    #if OS == .WINDOWS expect_equal(result.exit_code, 300);
    else expect_equal(result.exit_code, 44);
    // A failure is an error value that names the command, the code and the end of stderr.
    _, error = run(cmd(child, "fail-noisily", "9"));
    expect(contains(error, "exited with code 9"), error);
    expect(contains(error, "fail-noisily"), error);
    expect(contains(error, "first line | second line"), error);
    expect(succeeds(cmd(child, "exit", "0")));
    expect(!succeeds(cmd(child, "exit", "1")));
} @test

arguments_arrive_exactly :: (t: *Test) {
    child := build_child(t);
    // Each is what quoting tends to get wrong: spaces, quotes, backslashes before quotes and at the end, shell syntax
    // of every platform, line breaks, and text outside ASCII.
    tricky := string.[
        "plain", "a b", "", " ", "\"", "a\"b", "\"quoted\"", "\\", "a\\", "a b\\", "a\\\\b c\\\\", "\\\"", "a\\\"b c",
        "%PATH%", "$HOME", "*", "?", "^&|<>()", "; rm -rf /", "'single'", "tab\there", "new\nline", "--flag=x y",
        "é ✓ 日本語",
    ];
    c := cmd(child, "args");
    add_args(*c, ..tricky);
    text, error := output(c);
    defer free(text);
    expect_equal(error, "");
    builder: String_Builder;
    builder.allocator = temp;
    for tricky print_to_builder(*builder, "[%]\n", it);
    expect_equal(text, trim_right(builder_to_string(*builder,, temp), "\n"));
} @test

pipes_carry_every_byte :: (t: *Test) {
    child := build_child(t);
    // 50 MiB, more than any pipe buffer, through three processes and a Jai stage: no deadlock and every byte.
    same :: (line: string) -> string { return line; }
    p := cmd(child, "gen", "1048576") | cmd(child, "cat") | map_lines(same) | cmd(child, "cat") | cmd(child, "count");
    text, error := output(p);
    defer free(text);
    expect_equal(error, "");
    expect_equal(text, "52428800 1048576");
} @test @timeout(120)

capture_is_exact :: (t: *Test) {
    child := build_child(t);
    result, error := capture(cmd(child, "gen", "200000"));
    defer free_result(*result);
    expect_equal(error, "");
    expect_equal(result.output.count, 10_000_000);
    expect_equal(result.exit_code, 0);
    // No translation of line endings in either direction.
    c := cmd(child, "cat");
    c.stdin = from_text("a\nb\r\n\n");
    copy_result, copy_error := capture(c);
    defer free_result(*copy_result);
    expect_equal(copy_error, "");
    expect_equal(copy_result.output, "a\nb\r\n\n");
} @test

standard_input :: (t: *Test) {
    child := build_child(t);
    dir := copy_string(temp_dir(t),, temp);
    big := talloc_string(3_000_000);
    for 0..big.count-1 big[it] = cast(u8) (#char "a" + it % 26);
    c := cmd(child, "count");
    c.stdin = from_text(big);
    text, error := output(c);
    expect_equal(error, "");
    expect_equal(text, "3000000 0");
    free(text);

    path := tprint("%/in é.txt", dir);
    expect_equal(write_file(path, "b\na\nc\n"), "");
    c = cmd(child, "count");
    c.stdin = from_file(path);
    text, error = output(c);
    expect_equal(text, "6 3");
    free(text);

    c = cmd(child, "count");
    c.stdin = NULL_DEVICE;
    text, error = output(c);
    expect_equal(text, "0 0");
    free(text);

    c = cmd(child, "count");
    c.stdin = from_file(tprint("%/missing", dir));
    _, error = run(c);
    expect(contains(error, "can't open"), error);

    // A pipeline's own stdin goes to its first stage, whether a process or a Jai stage.
    p := cmd(child, "cat") | cmd(child, "count");
    p.stdin = from_text("x\ny\n");
    text, error = output(p);
    expect_equal(error, "");
    expect_equal(text, "4 2");
    free(text);
    q := head(1) | cmd(child, "count");
    q.stdin = from_text("x\ny\n");
    text, error = output(q);
    expect_equal(error, "");
    expect_equal(text, "2 1");
    free(text);

    // A Jai stage with no stdin set reads this program's own, as a process would.
    c = cmd(child, "stdin-through-a-filter");
    c.stdin = from_text("quiet\nwords\n");
    text, error = output(c);
    expect_equal(error, "");
    expect_equal(text, "QUIET\nWORDS");
    free(text);
} @test

redirection :: (t: *Test) {
    child := build_child(t);
    dir := copy_string(temp_dir(t),, temp);
    path := tprint("%/out é.txt", dir);
    read :: (path: string, loc := #caller_location) -> string {
        text, ok := read_entire_file(path,, temp);
        expect(ok, tprint("can't read %", path), loc = loc);
        return text;
    }

    // > creates, >> appends, and > truncates again. The second open is what a bad file mode breaks.
    c := cmd(child, "args", "first");
    c.stdout = to_file(path);
    _, error := run(c);
    expect_equal(error, "");
    expect_equal(read(path), "[first]\n");
    c = cmd(child, "args", "second");
    c.stdout = append_to(path);
    _, error = run(c);
    expect_equal(error, "");
    expect_equal(read(path), "[first]\n[second]\n");
    c = cmd(child, "args", "third");
    c.stdout = to_file(path);
    _, error = run(c);
    expect_equal(error, "");
    expect_equal(read(path), "[third]\n");

    // stderr to a file, apart from stdout; the output is captured and the file holds the rest.
    err_path := tprint("%/err.txt", dir);
    c = cmd(child, "both");
    c.stderr = to_file(err_path);
    text: string;
    text, error = output(c);
    expect_equal(error, "");
    expect_equal(text, "to-out");
    free(text);
    expect_equal(read(err_path), "to-err\n");
    c = cmd(child, "both");
    c.stderr = append_to(err_path);
    c.stdout = NULL_DEVICE;
    _, error = run(c);
    expect_equal(error, "");
    expect_equal(read(err_path), "to-err\nto-err\n");

    // 2>&1 and 1>&2.
    c = cmd(child, "both");
    c.stderr = TO_STDOUT;
    text, error = output(c);
    expect_equal(error, "");
    expect_equal(text, "to-out\nto-err");
    free(text);
    c = cmd(child, "both");
    c.stdout = TO_STDERR;
    c.stderr = NULL_DEVICE;
    text, error = output(c);
    expect_equal(error, "");
    expect_equal(text, "");
    free(text);

    // A command's own redirection wins over the pipe: the next stage sees nothing.
    a := cmd(child, "args", "elsewhere");
    a.stdout = to_file(tprint("%/own.txt", dir));
    text, error = output(a | cmd(child, "count"));
    expect_equal(error, "");
    expect_equal(text, "0 0");
    free(text);
    expect_equal(read(tprint("%/own.txt", dir)), "[elsewhere]\n");

    // A pipeline's stdout at its end, and tee as a stage.
    tee_path := tprint("%/tee.txt", dir);
    pipeline_path := tprint("%/pipeline.txt", dir);
    p := cmd(child, "gen", "2") | tee(tee_path) | cmd(child, "count");
    p.stdout = to_file(pipeline_path);
    _, error = run(p);
    expect_equal(error, "");
    expect_equal(read(pipeline_path), "100 2\n");
    expect_equal(read(tee_path).count, 100);

    // A file made by a redirect can be rewritten by this program and removed, so no handle is left open.
    expect_equal(write_file(path, "again"), "");
    expect_equal(rm(path), "");
    expect(!exists(path));

    // Failing to open is an error naming the path, not a crash.
    c = cmd(child, "args", "x");
    c.stdout = to_file(tprint("%/no/such/folder/f", dir));
    _, error = run(c);
    expect(contains(error, "can't open"), error);
} @test

environment :: (t: *Test) {
    child := build_child(t);
    c := cmd(child, "env", "JAI_SHELL_A", "JAI_SHELL_B");
    set_env(*c, "JAI_SHELL_A", "a b;c é");
    text, error := output(c);
    expect_equal(error, "");
    expect_equal(text, "JAI_SHELL_A=a b;c é\nJAI_SHELL_B=<unset>");
    free(text);
    expect(!has_env("JAI_SHELL_A"));   // this command's only

    // Inherited, overridden and removed.
    {
        push_env("JAI_SHELL_A", "from parent");
        push_env("JAI_SHELL_B", "also");
        c = cmd(child, "env", "JAI_SHELL_A", "JAI_SHELL_B");
        text, error = output(c);
        expect_equal(text, "JAI_SHELL_A=from parent\nJAI_SHELL_B=also");
        free(text);
        c = cmd(child, "env", "JAI_SHELL_A", "JAI_SHELL_B");
        set_env(*c, "JAI_SHELL_A", "from command");
        unset_env(*c, "JAI_SHELL_B");
        text, error = output(c);
        expect_equal(text, "JAI_SHELL_A=from command\nJAI_SHELL_B=<unset>");
        free(text);
    }
    expect(!has_env("JAI_SHELL_A"));

    // Names: case-insensitive on Windows, so the second replaces the first, and distinct elsewhere.
    c = cmd(child, "env", "JAI_SHELL_C", "jai_shell_c");
    set_env(*c, "JAI_SHELL_C", "upper");
    set_env(*c, "jai_shell_c", "lower");
    text, error = output(c);
    #if OS == .WINDOWS expect_equal(text, "JAI_SHELL_C=lower\njai_shell_c=lower");
    else expect_equal(text, "JAI_SHELL_C=upper\njai_shell_c=lower");
    free(text);

    // clear_env: exactly what was set.
    c = cmd(child, "env-all");
    c.clear_env = true;
    set_env(*c, "ONLY", "1");
    text, error = output(c);
    expect_equal(error, "");
    expect_equal(text, "ONLY=1");
    free(text);
    c = cmd(child, "env-all");
    c.clear_env = true;
    text, error = output(c);
    expect_equal(error, "");
    expect_equal(text, "");
    free(text);

    // In this program too: an empty value is still set, and unset removes it.
    set_env("JAI_SHELL_EMPTY", "");
    expect(has_env("JAI_SHELL_EMPTY"));
    expect_equal(env("JAI_SHELL_EMPTY"), "");
    c = cmd(child, "env", "JAI_SHELL_EMPTY");
    text, error = output(c);
    expect_equal(text, "JAI_SHELL_EMPTY=");
    free(text);
    unset_env("JAI_SHELL_EMPTY");
    expect(!has_env("JAI_SHELL_EMPTY"));
} @test

working_directory :: (t: *Test) {
    child := build_child(t);
    dir := copy_string(temp_dir(t),, temp);
    inner := tprint("%/in ner é", dir);
    expect_equal(mkdir(inner), "");
    c := cmd(child, "cwd");
    c.dir = inner;
    text, error := output(c);
    expect_equal(error, "");
    got, got_error := realpath(text);
    want, want_error := realpath(inner);
    expect_equal(got_error, "");
    expect_equal(want_error, "");
    expect_equal(got, want);
    free(text);
    c = cmd(child, "cwd");
    c.dir = tprint("%/missing", dir);
    _, error = run(c);
    expect(contains(error, "doesn't exist"), error);
    // push_dir reaches the child, and comes back.
    before := copy_string(shell_cwd(),, temp);
    {
        push_dir(inner);
        text, error = output(cmd(child, "cwd"));
        got, got_error = realpath(text);
        expect_equal(got, want);
        free(text);
    }
    expect_equal(shell_cwd(), before);
} @test

finding_programs :: (t: *Test) {
    child := build_child(t);
    dir := shell_dirname(child);
    missing := tprint("%/missing", dir);
    // By name on the command's own PATH, with no extension written, also on Windows.
    c := cmd("child", "args", "found");
    set_env(*c, "PATH", dir);
    text, error := output(c);
    expect_equal(error, "");
    expect_equal(text, "[found]");
    free(text);
    // The current folder is never searched, even where a program of that name sits, Windows included.
    {
        push_dir(dir);
        c = cmd("child", "args", "found");
        set_env(*c, "PATH", missing);
        result: Shell_Result;
        result, error = run(c);
        expect_equal(result.status, Shell_Status.NOT_STARTED);
        expect(contains(error, "no `child` on PATH"), error);
    }
    // A path with a separator is used as it is; on Windows the extension may be left out.
    #if OS == .WINDOWS {
        c = cmd(slice(child, 0, child.count - 4), "args", "no extension");
        text, error = output(c);
        expect_equal(error, "");
        expect_equal(text, "[no extension]");
        free(text);
        text, error = output(cmd(to_backslashes(child), "args", "backslashes"));
        expect_equal(error, "");
        expect_equal(text, "[backslashes]");
        free(text);
        expect(ends_with(to_lower_copy(which("cmd"),, temp), "cmd.exe"));
    } else {
        // Without the execute bit it isn't a program.
        plain := tprint("%/plain", dir);
        write_file(plain, "#!/bin/sh\n");
        _, error = run(cmd(plain));
        expect(contains(error, "isn't executable"), error);
    }
    _, error = run(cmd(missing));
    expect(contains(error, "doesn't exist"), error);
} @test

pipefail :: (t: *Test) {
    child := build_child(t);
    // Every stage's status counts, and the last failing one gives the code.
    result, error := capture(cmd(child, "exit", "5") | cmd(child, "cat") | cmd(child, "count"));
    expect_equal(result.exit_code, 5);
    expect_equal(result.output, "0 0\n");
    free_result(*result);
    expect(contains(error, "(stage 1 of 3) exited with code 5"), error);
    result, error = run(cmd(child, "exit", "5") | cmd(child, "exit", "6"));
    expect_equal(result.exit_code, 6);
    // One that can't start fails the pipeline, and the rest still end.
    no_output := cmd(child, "count");
    no_output.stdout = NULL_DEVICE;
    result, error = run(cmd("jai-shell-surely-no-such-program") | no_output);
    expect_equal(result.status, Shell_Status.NOT_STARTED);
    expect(contains(error, "no `jai-shell-surely-no-such-program` on PATH"), error);
    // check = false on a stage, and ok_exit_codes.
    a := cmd(child, "exit", "5");
    a.check = false;
    result, error = run(a | no_output);
    expect_equal(error, "");
    a = cmd(child, "exit", "5");
    a.ok_exit_codes = .[5];
    result, error = run(a | no_output);
    expect_equal(error, "");
} @test

reader_goes_away :: (t: *Test) {
    child := build_child(t);
    // A writer whose reader stopped must end, not hang. On Linux and macOS it dies of SIGPIPE, which is success for a
    // stage before the last. Windows has no SIGPIPE: the write fails, and the program decides (here it exits 7), which
    // counts as a failure, while the output that did arrive is kept.
    text, error := output(cmd(child, "yes") | cmd(child, "head", "4"));
    expect_equal(text, "y\ny");
    free(text);
    #if OS == .WINDOWS expect(contains(error, "(stage 1 of 2) exited with code 7"), error);
    else expect_equal(error, "");
    // The same with a Jai stage as the reader that stops.
    text, error = output(cmd(child, "yes") | head(3));
    expect_equal(text, "y\ny\ny");
    free(text);
    #if OS == .WINDOWS expect(contains(error, "(stage 1 of 2) exited with code 7"), error);
    else expect_equal(error, "");
    // A Jai stage as the writer just stops, on every platform.
    produce :: (input: *Shell_Reader, output: *Shell_Writer, data: *void) -> string {
        while write(output, "z\n") {}
        return "";
    }
    nothing: int;
    text, error = output(stage(produce, *nothing, "produce") | cmd(child, "head", "4"));
    expect_equal(error, "");
    expect_equal(text, "z\nz");
    free(text);
    // So does the thread writing a large from_text to a child that never reads it. Neither may kill this program.
    big := talloc_string(3_000_000);
    memset(big.data, #char "x", big.count);
    c := cmd(child, "exit", "0");
    c.stdin = from_text(big);
    _, error = run(c);
    expect_equal(error, "");
} @test @timeout(60)

timeouts :: (t: *Test) {
    child := build_child(t);
    c := cmd(child, "sleep", "60000");
    c.timeout_ms = 200;
    began := current_time_monotonic();
    result, error := run(c);
    expect_equal(result.status, Shell_Status.TIMED_OUT);
    expect(contains(error, "timed out after 200 ms"), error);
    expect(to_milliseconds(current_time_monotonic() - began) < 20000);
    // A pipeline's timeout ends every stage, also one blocked on the pipe.
    p := cmd(child, "sleep", "60000") | cmd(child, "cat");
    p.timeout_ms = 200;
    began = current_time_monotonic();
    result, error = run(p);
    expect_equal(result.status, Shell_Status.TIMED_OUT);
    expect(to_milliseconds(current_time_monotonic() - began) < 20000);
    // One that ends in time is untouched.
    c = cmd(child, "args", "fast");
    c.timeout_ms = 60000;
    text: string;
    text, error = output(c);
    expect_equal(error, "");
    expect_equal(text, "[fast]");
    free(text);
} @test @timeout(60)

jobs :: (t: *Test) {
    child := build_child(t);
    job, error := start(cmd(child, "sleep", "60000"));
    expect_equal(error, "");
    expect(is_running(*job));
    kill(*job);
    result, wait_error := wait(*job);
    // On Linux and macOS a killed process reports its signal. Windows has none: TerminateProcess gives it exit code 1.
    #if OS == .WINDOWS {
        expect_equal(result.status, Shell_Status.EXITED);
        expect_equal(result.exit_code, 1);
        expect(contains(wait_error, "exited with code 1"), wait_error);
    } else {
        expect_equal(result.status, Shell_Status.SIGNALED);
        expect_equal(result.signal, 15);
        expect(contains(wait_error, "killed by signal 15"), wait_error);
    }
    job, error = start(cmd(child, "sleep", "60000"));
    kill(*job, force = true);
    result, wait_error = wait(*job);
    #if OS == .WINDOWS expect_equal(result.exit_code, 1);
    else expect_equal(result.signal, 9);

    // Captured output comes back through wait, and a job that ended is no longer running.
    job, error = start(cmd(child, "args", "kept"), capture_output = true);
    expect_equal(error, "");
    while is_running(*job) sleep_milliseconds(5);
    result, wait_error = wait(*job);
    expect_equal(wait_error, "");
    expect_equal(result.output, "[kept]\n");
    free_result(*result);

    // Several at once, each with its own pipes and code; wait_all reports the first error.
    many: [8] Shell_Job;
    for *many {
        it.*, error = start(cmd(child, "exit", tprint("%", it_index)));
        expect_equal(error, "");
    }
    for *many {
        r, e := wait(it);
        expect_equal(r.exit_code, it_index);
        expect_equal(e != "", it_index != 0);
    }
    two: [2] Shell_Job;
    two[0], error = start(cmd(child, "exit", "0"));
    two[1], error = start(cmd(child, "exit", "6"));
    expect(contains(wait_all(two), "exited with code 6"));
    // close kills, waits and releases, and is safe twice.
    job, error = start(cmd(child, "sleep", "60000"));
    close(*job);
    close(*job);
    expect(!is_running(*job));
} @test @timeout(60)

pipes_do_not_leak_into_other_children :: (t: *Test) {
    child := build_child(t);
    // A process started while a pipe is open mustn't inherit its ends: a sleeper holding a write end would keep the
    // reader below from ever seeing the end of its input, and holding a read end would keep the writer from failing.
    c := cmd(child, "count");
    c.stdin = from_text("x\n");
    waiter, error := start(c, capture_output = true);
    expect_equal(error, "");
    sleepers: [4] Shell_Job;
    for *sleepers it.*, error = start(cmd(child, "sleep", "60000"));
    defer for *sleepers close(it);
    began := current_time_monotonic();
    result, wait_error := wait(*waiter);
    expect_equal(wait_error, "");
    expect_equal(result.output, "2 1\n");
    free_result(*result);
    text: string;
    text, error = output(cmd(child, "gen", "3") | cmd(child, "count"));
    expect_equal(error, "");
    expect_equal(text, "150 3");
    free(text);
    expect(to_milliseconds(current_time_monotonic() - began) < 30000);
    expect(is_running(*sleepers[0]));
} @test @timeout(60)

system_shell_syntax :: (t: *Test) {
    // The script is the shell's own, on each platform: its quotes, its variables, its pipes.
    text, error := output(system_shell("echo one| sort"));
    expect_equal(error, "");
    expect_equal(trim(text), "one");
    free(text);
    #if OS == .WINDOWS {
        // cmd.exe's echo prints quotes as they are, and they keep `&` from being syntax.
        text, error = output(system_shell("echo \"a & b\"& echo \\tail\\"));
        expect_equal(error, "");
        l := split_lines(text);
        expect_equal(l.count, 2);
        if l.count == 2 { expect_equal(trim(l[0]), "\"a & b\""); expect_equal(trim(l[1]), "\\tail\\"); }
        free_lines(*l);
    } else {
        text, error = output(system_shell("echo \"a & b\"; echo 'tail'"));
        expect_equal(error, "");
        expect_equal(text, "a & b\ntail");
    }
    free(text);
    c := system_shell("exit 12");
    result, run_error := run(c);
    expect_equal(result.exit_code, 12);
    expect(contains(run_error, "exited with code 12"), run_error);
} @test

windows_programs :: (t: *Test) {
    // Programs every Windows has, found on PATH with PATHEXT and run with real pipes.
    c := cmd("sort");
    c.stdin = from_text("pear\napple\nfig\n");
    l, error := lines(c);
    expect_equal(error, "");
    expect_equal(l, string.["apple", "fig", "pear"]);
    free_lines(*l);
    c = cmd("findstr", "/b", "p");
    c.stdin = from_text("pear\napple\nplum\n");
    l, error = lines(c);
    expect_equal(error, "");
    expect_equal(l, string.["pear", "plum"]);
    free_lines(*l);
    // findstr exits 1 when nothing matches.
    c = cmd("findstr", "zzz");
    c.stdin = from_text("pear\n");
    result, run_error := run(c);
    expect_equal(result.exit_code, 1);
    expect(contains(run_error, "exited with code 1"), run_error);
    // Through a pipe between two of them.
    a := cmd("findstr", "e");
    a.stdin = from_text("pear\napple\nkiwi\n");
    l, error = lines(a | cmd("sort", "/r"));
    expect_equal(error, "");
    expect_equal(l, string.["pear", "apple"]);
    free_lines(*l);
    // cmd.exe by name, given its command through the C runtime's quoting.
    result, run_error = run(cmd("cmd", "/d", "/c", "exit 4"));
    expect_equal(result.exit_code, 4);
} @test @only(.WINDOWS)

windows_batch_files :: (t: *Test) {
    dir := copy_string(temp_dir(t),, temp);
    batch := tprint("%/show args.cmd", dir);
    expect_equal(write_file(batch, "@echo off\r\necho %1 %2 %3\r\nexit /b 9\r\n"), "");
    // Run through cmd.exe, spaces and cmd's syntax staying inside the arguments, and the exit code coming back. %1
    // keeps the quotes, without which the batch file's own echo line would read `&` as syntax.
    c := cmd(batch, "a b", "x&y", "(z)^");
    c.check = false;
    result, error := capture(c);
    expect_equal(error, "");
    expect_equal(result.exit_code, 9);
    expect_equal(trim(result.output), "\"a b\" \"x&y\" \"(z)^\"");
    free_result(*result);
    // Found on PATH with PATHEXT too.
    c = cmd("show args", "byname");
    c.check = false;
    set_env(*c, "PATH", dir);
    text: string;
    text, error = output(c);
    expect_equal(error, "");
    expect(begins_with(text, "byname"), text);
    free(text);
    // What cmd.exe would read as syntax is refused, and never reaches the batch file.
    for string.["100%", "%PATH%", "say \"hi\"", "two\nlines"] {
        result, error = run(cmd(batch, it));
        expect_equal(result.status, Shell_Status.NOT_STARTED);
        expect(contains(error, "batch file"), error);
    }
} @test @only(.WINDOWS)

#if OS == .WINDOWS {
    to_backslashes :: (s: string) -> string { return replace(s, "/", "\\",, temp); }
}
