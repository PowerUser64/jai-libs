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
    dir := scratch(t);
    source := tprint("%helper/child.jai", #filepath);
    #if OS == .WINDOWS exe := tprint("%/%.exe", dir, name);
    else exe := tprint("%/%", dir, name);
    if !which("jaic") {
        expect(false, "these tests build their child process with jaic, which must be on PATH");
        return exe;
    }
    c := cmd("jaic", source, "-exe", exe);
    _, error := run(c);
    if error { print("%\n", error, to_standard_error = true); exit(70); }   // a test without it would only wait for what can't come
    return exe;
}

a_crash_is_reported_as_one :: (t: *Test) {
    child := build_child(t);
    // A signal where there are signals, and on Windows an exception's status, which isn't an exit code a program chose.
    c := cmd(child, "crash");
    c.stderr = CAPTURE;
    result, error := run(c);
    free_result(*result);
    #if OS == .WINDOWS {
        expect(contains(to_lower_copy(error,, temp), "crashed with status 0xc0000005"), error);
    } else {
        expect(contains(error, "killed by signal 11"), error);
    }
} @test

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
    // A failure is an error value that names the command and the code, and the end of its stderr if that was captured.
    noisy := cmd(child, "fail-noisily", "9");
    noisy.stderr = CAPTURE;
    noisy_result: Shell_Result;
    noisy_result, error = run(noisy);
    free_result(*noisy_result);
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
        "%PATH%", "$HOME", "*", "?", "^&|<>()", "; echo injected", "'single'", "tab\there", "new\nline", "--flag=x y",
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
    dir := scratch(t);
    big := talloc_string(3_000_000);
    for 0..big.count-1 big[it] = cast(u8) (#char "a" + it % 26);
    c := cmd(child, "count");
    c.stdin = from_text(big);
    text, error := output(c);
    expect_equal(error, "");
    expect_equal(text, "3000000 0");
    free(text);

    path := tprint("%/in é.txt", dir);
    write_text(path, "b\na\nc\n");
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
    dir := scratch(t);
    path := tprint("%/out é.txt", dir);
    read :: (path: string, loc := #caller_location) -> string {
        text, ok := read_entire_file(path,, temp);
        expect(ok, tprint("can't read %", path), loc = loc);
        return text;
    }

    // > creates, >> appends, and > truncates again. The second open is what a bad file mode breaks.
    c := cmd(child, "args", "first");
    c.stdout = to_file(inside(path));
    _, error := run(c);
    expect_equal(error, "");
    expect_equal(read(path), "[first]\n");
    c = cmd(child, "args", "second");
    c.stdout = append_to(inside(path));
    _, error = run(c);
    expect_equal(error, "");
    expect_equal(read(path), "[first]\n[second]\n");
    c = cmd(child, "args", "third");
    c.stdout = to_file(inside(path));
    _, error = run(c);
    expect_equal(error, "");
    expect_equal(read(path), "[third]\n");

    // stderr to a file, apart from stdout; the output is captured and the file holds the rest.
    err_path := tprint("%/err.txt", dir);
    c = cmd(child, "both");
    c.stderr = to_file(inside(err_path));
    text: string;
    text, error = output(c);
    expect_equal(error, "");
    expect_equal(text, "to-out");
    free(text);
    expect_equal(read(err_path), "to-err\n");
    c = cmd(child, "both");
    c.stderr = append_to(inside(err_path));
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
    a.stdout = to_file(inside(tprint("%/own.txt", dir)));
    text, error = output(a | cmd(child, "count"));
    expect_equal(error, "");
    expect_equal(text, "0 0");
    free(text);
    expect_equal(read(tprint("%/own.txt", dir)), "[elsewhere]\n");

    // A pipeline's stdout at its end, and a `tee` as a program would write one.
    tee_path := tprint("%/tee.txt", dir);
    pipeline_path := tprint("%/pipeline.txt", dir);
    both_ways :: (input: *Shell_Reader, output: *Shell_Writer, file: *File) -> string {
        while true {
            chunk, ok := read_chunk(input);
            if !ok return "";
            file_write(file, chunk);
            write(output, chunk);
        }
        return "";
    }
    tee_file, opened := file_open(inside(tee_path), for_writing = true);
    expect(opened);
    p := cmd(child, "gen", "2") | stage(both_ways, *tee_file, "tee") | cmd(child, "count");
    p.stdout = to_file(inside(pipeline_path));
    _, error = run(p);
    file_close(*tee_file);
    expect_equal(error, "");
    expect_equal(read(pipeline_path), "100 2\n");
    expect_equal(read(tee_path).count, 100);

    // A file made by a redirect can be rewritten by this program and removed, so no handle is left open.
    write_text(path, "again");
    expect(file_delete(inside(path)));
    expect(!file_exists(path));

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
    expect_equal(variable("JAI_SHELL_A"), "");   // this command's only

    // Inherited, overridden and removed.
    {
        set_variable("JAI_SHELL_A", "from parent");
        set_variable("JAI_SHELL_B", "also");
        defer { unset_variable("JAI_SHELL_A"); unset_variable("JAI_SHELL_B"); }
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

    // An empty value is still set.
    c = cmd(child, "env", "JAI_SHELL_EMPTY");
    set_env(*c, "JAI_SHELL_EMPTY", "");
    text, error = output(c);
    expect_equal(text, "JAI_SHELL_EMPTY=");
    free(text);
} @test

// Whether `folder`, however it's spelled, is the one `write_text(tprint("%/mark", ...))` marked.
is_marked :: (folder: string) -> bool { return folder != "" && file_exists(tprint("%/mark", folder)); }

working_directory :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    inner := tprint("%/in ner é", dir);
    make_folder(inner);
    write_text(tprint("%/mark", inner), "");
    before := get_working_directory(,, temp);
    c := cmd(child, "cwd");
    c.dir = inner;
    text, error := output(c);
    expect_equal(error, "");
    expect(is_marked(text), text);
    free(text);
    expect_equal(get_working_directory(,, temp), before);   // the child's only
    c = cmd(child, "cwd");
    c.dir = tprint("%/missing", dir);
    _, error = run(c);
    expect(contains(error, "doesn't exist"), error);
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
        before := get_working_directory(,, temp);
        expect(set_working_directory(dir));
        defer set_working_directory(before);
        expect(file_exists(shell_basename(child)), "the test isn't in the program's folder");
        c = cmd("child", "args", "found");
        set_env(*c, "PATH", missing);
        result: Shell_Result;
        result, error = run(c);
        expect_equal(result.status, Shell_Status.NOT_STARTED);
        expect(contains(error, "no `child` on PATH"), error);
    }
    // The first folder on PATH wins, and an empty entry isn't the current folder.
    second := tprint("%/second", dir);
    make_folder(second);
    #if OS == .WINDOWS decoy := tprint("%/child.exe", second); else decoy := tprint("%/child", second);
    expect(copy_program(child, inside(decoy)));
    for string.[dir, second] {
        c = cmd("child", "program");
        #if OS == .WINDOWS path := tprint(";%;%", it, dir); else path := tprint(":%:%", it, dir);
        set_env(*c, "PATH", path);
        text, error = output(c);
        expect_equal(error, "");
        expect_equal(contains(text, "second"), it == second, text);
        free(text);
    }
    expect_equal(which("child"), "");                 // not on this program's own
    expect(which("jaic") != "");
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
        write_text(plain, "#!/bin/sh\n");
        _, error = run(cmd(plain));
        expect(contains(error, "isn't executable"), error);
    }
    _, error = run(cmd(missing));
    expect(contains(error, "doesn't exist"), error);
} @test

a_program_by_its_path_needs_no_extension :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    for string.["child.bin", "no extension", "v1.2"] {
        copy := inside(tprint("%/%", dir, it));
        expect(copy_program(child, copy));
        text, error := output(cmd(copy, "args", "a b", "\"x\""));
        expect_equal(error, "");
        expect_equal(text, "[a b]\n[\"x\"]");
        free(text);
    }
    // A file that isn't a program is an error at once, not a window or a wait.
    notes := tprint("%/notes.txt", dir);
    write_text(notes, "just text\n");
    c := cmd(notes);
    c.timeout_ms = 20_000;
    result, error := run(c);
    expect_equal(result.status, Shell_Status.NOT_STARTED);
    #if OS == .WINDOWS expect(contains(error, "not a valid Windows program"), error);
    else expect(contains(error, "isn't executable"), error);
    _, error = run(cmd(dir));
    expect(error != "", "a folder was run");
} @test @timeout(60)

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
    // A Jai stage that stopped reading is known to have left, so that's a success on Windows too. Through a process in
    // between as well, which is what its own failed write ended.
    text, error = output(cmd(child, "yes") | head(3));
    expect_equal(text, "y\ny\ny");
    free(text);
    expect_equal(error, "");
    text, error = output(cmd(child, "yes") | cmd(child, "cat") | head(3));
    expect_equal(text, "y\ny\ny");
    free(text);
    expect_equal(error, "");
    // A failure with the reader still there is a failure: this writer ends before the stage has read to the end.
    text, error = output(cmd(child, "exit", "5") | head(3));
    expect(contains(error, "(stage 1 of 2) exited with code 5"), error);
    free(text);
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

    // With no pipes to watch, is_running goes by the process alone, and leaves its exit code for wait to report.
    quiet := cmd(child, "fail-noisily", "6");
    quiet.stderr = NULL_DEVICE;
    job, error = start(quiet);
    expect_equal(error, "");
    while is_running(*job) sleep_milliseconds(5);
    result, wait_error = wait(*job);
    expect_equal(result.exit_code, 6);
    still := cmd(child, "sleep", "60000");
    still.stderr = NULL_DEVICE;
    job, error = start(still);
    expect_equal(error, "");
    expect(is_running(*job));
    close(*job);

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

// Whether a heartbeat file from the child's `beat` command is growing, and how to wait for one to start.
wait_for_beat :: (path: string) {
    began := current_time_monotonic();
    while size_of_file(path) == 0 && to_milliseconds(current_time_monotonic() - began) < 30000 sleep_milliseconds(10);
    expect(size_of_file(path) > 0, tprint("% never started beating", path));
}

is_beating :: (path: string) -> bool {
    before := size_of_file(path);
    sleep_milliseconds(500);
    return size_of_file(path) != before;
}

kill_reaches_the_whole_tree :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    for force: bool.[false, true] {
        beat := tprint("%/beat%", dir, force);
        job, error := start(cmd(child, "tree", beat, "30000"));
        expect_equal(error, "");
        wait_for_beat(beat);
        began := current_time_monotonic();
        kill(*job, force);
        result, wait_error := wait(*job);
        // The grandchild held the pipes open, so this took as long as it lived until the kill reached it too.
        expect(to_milliseconds(current_time_monotonic() - began) < 10000);
        expect(!is_beating(beat), "the grandchild survived the kill");
        #if OS == .WINDOWS expect_equal(result.exit_code, 1);
        else expect_equal(result.signal, ifx force then 9 else 15);
    }
    // Closing a job does the same.
    beat := tprint("%/closed", dir);
    job, error := start(cmd(child, "tree", beat, "30000"));
    expect_equal(error, "");
    wait_for_beat(beat);
    began := current_time_monotonic();
    close(*job);
    expect(to_milliseconds(current_time_monotonic() - began) < 10000, "the grandchild survived close, holding its pipes");
    expect(!is_beating(beat), "the grandchild survived close");
    // Every stage of a pipeline is in it.
    beat = tprint("%/stage1", dir);
    other := tprint("%/stage2", dir);
    job, error = start(cmd(child, "tree", beat, "30000") | cmd(child, "tree", other, "30000"));
    expect_equal(error, "");
    wait_for_beat(beat);
    wait_for_beat(other);
    began = current_time_monotonic();
    kill(*job);
    wait(*job);
    expect(to_milliseconds(current_time_monotonic() - began) < 10000, "a grandchild survived, holding its pipes");
    expect(!is_beating(beat), "stage 1's grandchild survived");
    expect(!is_beating(other), "stage 2's grandchild survived");
} @test @timeout(120)

timeout_reaches_the_whole_tree :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    beat := tprint("%/beat", dir);
    c := cmd(child, "tree", beat, "30000");
    c.timeout_ms = 1500;
    began := current_time_monotonic();
    result, error := run(c);
    took := to_milliseconds(current_time_monotonic() - began);
    expect_equal(result.status, Shell_Status.TIMED_OUT);
    expect(contains(error, "timed out after 1500 ms"), error);
    expect(took >= 1500 && took < 10000, tprint("took % ms", took));
    expect(!is_beating(beat), "the grandchild survived the timeout");
    // Capturing as well: what it wrote before stays, and the pipe doesn't hold it up.
    beat = tprint("%/captured", dir);
    c = cmd(child, "tree", beat, "30000");
    c.timeout_ms = 1500;
    began = current_time_monotonic();
    capture_result, capture_error := capture(c);
    expect_equal(capture_result.status, Shell_Status.TIMED_OUT);
    free_result(*capture_result);
    expect(contains(capture_error, "timed out"), capture_error);
    expect(to_milliseconds(current_time_monotonic() - began) < 10000);
    expect(!is_beating(beat), "the grandchild survived the timeout");
} @test @timeout(120)

what_a_process_leaves_behind_does_not_hold_it_up :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    // A daemon's starter ends at once, with the daemon holding this program's real stderr, as in a shell.
    beat := tprint("%/beat", dir);
    began := current_time_monotonic();
    _, error := run(cmd(child, "leave-behind", beat, "5000"));
    expect_equal(error, "");
    expect(to_milliseconds(current_time_monotonic() - began) < 3000);
    wait_for_beat(beat);
    expect(is_beating(beat), "what was left behind should be left alone");
    // A job is over by the same measure.
    beat = tprint("%/job", dir);
    job: Shell_Job;
    job, error = start(cmd(child, "leave-behind", beat, "5000"));
    expect_equal(error, "");
    wait_for_beat(beat);
    began = current_time_monotonic();
    while is_running(*job) && to_milliseconds(current_time_monotonic() - began) < 3000 sleep_milliseconds(5);
    expect(!is_running(*job), "the job's only process has ended");
    wait(*job);
    expect(to_milliseconds(current_time_monotonic() - began) < 3000);
    // And it goes on living, writing to stderr long after: nothing here closed that under it.
    mark := tprint("%/alive", dir);
    began = current_time_monotonic();
    _, error = run(cmd(child, "daemon-writing-to-stderr", mark, "1500"));
    expect_equal(error, "");
    expect(to_milliseconds(current_time_monotonic() - began) < 1400);
    expect(!file_exists(mark));
    while !file_exists(mark) && to_milliseconds(current_time_monotonic() - began) < 20000 sleep_milliseconds(20);
    expect(file_exists(mark), "writing to stderr ended what was left behind");
} @test @timeout(60)

captures_are_read_to_their_end :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    // What a daemon writes after its starter has ended is part of the capture, however late, as with Python's
    // capture_output, and that's waited for.
    mark := tprint("%/alive", dir);
    c := cmd(child, "daemon-writing-to-stderr", mark, "1500");
    c.stderr = CAPTURE;
    began := current_time_monotonic();
    result, error := run(c);
    expect_equal(error, "");
    expect_equal(result.stderr, "early\nlate\n");
    free_result(*result);
    expect(to_milliseconds(current_time_monotonic() - began) >= 1400);
    expect(file_exists(mark));
    // A job isn't over before that either.
    mark = tprint("%/alive2", dir);
    c = cmd(child, "daemon-writing-to-stderr", mark, "1000");
    c.stderr = CAPTURE;
    job: Shell_Job;
    job, error = start(c);
    expect_equal(error, "");
    sleep_milliseconds(300);
    expect(is_running(*job), "its stderr is still open");
    result, error = wait(*job);
    expect_equal(result.stderr, "early\nlate\n");
    free_result(*result);
    // A timeout is the way out, even from something in a group of its own, which then goes on by itself.
    beat := tprint("%/beat", dir);
    d := cmd(child, "leave-behind-holding-stdout", beat, "5000", tprint("%/pid", dir));
    d.timeout_ms = 1000;
    began = current_time_monotonic();
    captured: Shell_Result;
    captured, error = capture(d);
    free_result(*captured);
    expect(contains(error, "timed out"), error);
    expect(to_milliseconds(current_time_monotonic() - began) < 4000);
} @test @timeout(60)

a_timeout_while_draining_kills_what_holds_the_pipe :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    // The program itself has ended, something in its group holds what's being captured, and the timeout comes then.
    beat := tprint("%/beat", dir);
    #if OS == .WINDOWS {
        c := cmd("cmd", "/d", "/c", tprint("start /b \"\" \"%\" beat \"%\" 30000", to_backslashes(child), to_backslashes(beat)));
        c.script = false;
    } else {
        c := cmd("sh", "-c", "\"$0\" beat \"$1\" 30000 & exit 0", child, beat);
    }
    c.timeout_ms = 1000;
    result, error := capture(c);
    free_result(*result);
    expect(contains(error, "timed out"), error);
    expect(!is_beating(beat), "it's still running");
} @test @timeout(60)

what_comes_after_a_kill_is_kept :: (t: *Test) {
    // A process given a moment to clean up keeps its output: a kill isn't the end of the pipes until the grace is over.
    #if OS != .WINDOWS {
        c := cmd("sh", "-c", "(trap 'sleep 0.4; echo goodbye; exit 0' TERM; while :; do sleep 0.05; done) & trap 'exit 0' TERM; echo READY; wait");
        job, error := start(c, capture_output = true);
        expect_equal(error, "");
        sleep_milliseconds(400);
        kill(*job);
        result, wait_error := wait(*job);
        expect_equal(wait_error, "");
        expect_equal(result.output, "READY\ngoodbye\n");
        free_result(*result);
    }
} @test @only(.LINUX,.MACOS)

big_text_for_a_child_that_never_reads_is_not_a_hang :: (t: *Test) {
    child := build_child(t);
    beat := tprint("%/beat", scratch(t));
    // What it leaves behind holds the read end, so the writing thread would block with a pipe that never drains.
    big := talloc_string(3_000_000);
    memset(big.data, #char "x", big.count);
    c := cmd(child, "tree-with-a-job", beat, "6000", "", child, "keep stdin");
    c.stdin = from_text(big);
    job, error := start(c);
    expect_equal(error, "");
    wait_for_beat(beat);
    began := current_time_monotonic();
    kill(*job, force = true);
    wait(*job);
    expect(to_milliseconds(current_time_monotonic() - began) < 4000);
} @test @timeout(60)

stderr_captured :: (t: *Test) {
    child := build_child(t);
    // Kept and not shown, for a command being probed: the output, the exit code, the whole of stderr and the error text.
    c := cmd(child, "both");
    c.stderr = CAPTURE;
    result, error := capture(c);
    expect_equal(error, "");
    expect_equal(result.output, "to-out\n");
    expect_equal(result.stderr, "to-err\n");
    free_result(*result);
    c = cmd(child, "fail-noisily", "9");
    c.stderr = CAPTURE;
    result, error = run(c);
    expect_equal(result.exit_code, 9);
    expect_equal(result.stderr, "first line\nsecond line\n");
    expect(contains(error, "first line | second line"), error);
    free_result(*result);
    // Every byte, past what's kept for error messages, and past any pipe buffer.
    c = cmd(child, "big-stderr", "400000");
    c.stderr = CAPTURE;
    result, error = run(c);
    expect_equal(error, "");
    expect_equal(result.stderr.count, 400000);
    free_result(*result);
    // Each capturing stage in order; the others show theirs as before, and none gets mixed in.
    // (Its stdout goes elsewhere: the next stage doesn't read, so a write there could kill it by SIGPIPE before it reached its stderr.)
    a := cmd(child, "both");
    a.stderr = CAPTURE;
    a.stdout = NULL_DEVICE;
    b := cmd(child, "fail-noisily", "0");
    b.stderr = CAPTURE;
    result, error = capture(a | b);
    expect_equal(error, "");
    expect_equal(result.stderr, "to-err\nfirst line\nsecond line\n");
    free_result(*result);
    // The convenience forms give the same error text, with nothing leaked or shown.
    c = cmd(child, "fail-noisily", "3");
    c.stderr = CAPTURE;
    text: string;
    text, error = output(c);
    expect(contains(error, "second line"), error);
    free(text);
    expect(!succeeds(c));
    // Not shown is the point, and it's only so with CAPTURE: seen from outside, by a program's own parent.
    for mode: string.["captured", "shown"] {
        c = cmd(child, "stderr-of-a-child", mode);
        c.stderr = CAPTURE;
        result, error = run(c);
        expect_equal(error, "");
        expect_equal(result.stderr, ifx mode == "shown" then "first line\nsecond line\n" else "");
        free_result(*result);
    }
    // It's for stderr only.
    c = cmd(child, "both");
    c.stdout = CAPTURE;
    _, error = run(c);
    expect(contains(error, "can't be used for standard output"), error);
} @test

a_real_git_repository :: (t: *Test) {
    // A release script's day, against the real tool, on every platform: a commit message with everything in it, a
    // tag, and the start of a big file.
    dir := scratch(t);
    if !which("git") { skip(t, "git isn't installed"); return; }
    repo := tprint("%/my project é", dir);
    make_folder(repo);
    git :: (repo: string, args: ..string, loc := #caller_location) -> string {
        c := cmd("git");
        add_args(*c, ..args);
        c.dir = repo;
        // Never another repository, such as the one this test's folder is in, whatever went wrong before.
        set_env(*c, "GIT_DIR", inside(tprint("%/.git", repo)));
        set_env(*c, "GIT_WORK_TREE", inside(repo));
        // Nor anyone's settings: they can hold hooks, and signing, which asks for a passphrase in a window.
        for string.["HOME", "XDG_CONFIG_HOME"] set_env(*c, it, shell_dirname(repo));
        set_env(*c, "GIT_CONFIG_NOSYSTEM", "1");
        for string.["GIT_AUTHOR_NAME", "GIT_COMMITTER_NAME", "GIT_AUTHOR_EMAIL", "GIT_COMMITTER_EMAIL"] set_env(*c, it, "a b@example.com");
        c.stderr = CAPTURE;
        text, error := output(c);
        expect_equal(error, "", loc = loc);
        defer free(text);
        return copy_string(text,, temp);
    }
    git(repo, "init", "-q");
    // Longer than a pipe holds, so the writer below meets a reader that's gone.
    big: String_Builder;
    for 1..50000 print_to_builder(*big, "line %\n", it);
    big_text := builder_to_string(*big);
    defer free(big_text);
    write_text(tprint("%/big.txt", repo), big_text);
    git(repo, "add", "-A");
    message := "release: 1.2.3 \"quoted\" & $HOME %PATH% ; * \\";
    git(repo, "commit", "-q", "-m", message);
    expect_equal(git(repo, "log", "-1", "--format=%s"), message);
    git(repo, "tag", "-a", "v1.2.3", "-m", message);
    expect_equal(git(repo, "tag", "-l", "v*"), "v1.2.3");
    // A reader that stops early isn't the writer's failure, on any platform.
    c := cmd("git", "show", "HEAD:big.txt");
    c.dir = repo;
    set_env(*c, "GIT_DIR", tprint("%/.git", repo));
    set_env(*c, "HOME", dir);
    set_env(*c, "XDG_CONFIG_HOME", dir);
    set_env(*c, "GIT_CONFIG_NOSYSTEM", "1");
    c.stderr = CAPTURE;
    first, error := output(c | head(1));
    expect_equal(error, "");
    expect_equal(first, "line 1");
    free(first);
} @test @timeout(120)

a_kill_is_not_held_up_by_what_escaped_it :: (t: *Test) {
    child := build_child(t);
    beat := tprint("%/beat", scratch(t));
    // The child's own background job is outside this job's process group on Unix, and has the pipe being captured.
    job, error := start(cmd(child, "tree-with-a-job", beat, "6000"), capture_output = true);
    expect_equal(error, "");
    wait_for_beat(beat);
    began := current_time_monotonic();
    kill(*job, force = true);
    result, wait_error := wait(*job);
    free_result(*result);
    expect(to_milliseconds(current_time_monotonic() - began) < 4000);
    #if OS == .WINDOWS expect(!is_beating(beat), "an inner job object dies with the outer one");
    else expect(is_beating(beat), "a group of its own isn't reached, which is what such a group is for");
} @test @timeout(60)

a_timeout_ends_a_jai_stage_reading_stdin :: (t: *Test) {
    child := build_child(t);
    // The first stage keeps the second's stdin open, and the second's own Jai stage reads it with a timeout.
    began := current_time_monotonic();
    c := cmd(child, "sleep", "4000");
    text, error := output(c | cmd(child, "timeout-reading-stdin", "200"));
    defer free(text);
    expect_equal(error, "");
    expect_equal(text, "TIMED_OUT in time");
} @test @timeout(60)

#if OS != .WINDOWS {
    c_getpgrp :: () -> s32 #foreign libc "getpgrp";
    c_kill :: (pid: s32, signal: s32) -> s32 #foreign libc "kill";
    libc :: #system_library "libc";

    in_terminal :: (t: *Test, typed: string, allowed_seconds: int, program: ..string) -> string {
        script := tprint("%helper/in_terminal.py", #filepath);
        c := cmd("python3", script, typed, tprint("%", allowed_seconds));
        add_args(*c, ..program);
        text, error := output(c);
        expect_equal(error, "");
        result := copy_string(text,, temp);
        free(text);
        return result;
    }

    stderr_is_this_programs_own :: (t: *Test) {
        child := build_child(t);
        // Against bash's own: the reader doesn't start for a second, and everything still gets there, with no error.
        for runner: string.["\"$0\" big-stderr 190000", "\"$0\" run-big-stderr 190000"] {
            c := cmd("bash", "-c", tprint("% 2>&1 >/dev/null | (sleep 1; wc -c)", runner), child);
            text, error := output(c);
            expect_equal(error, "");
            expect_equal(trim(text), "190000");
            free(text);
        }
        // A program left behind writes to it long after, and lives. The same text in bash leaves the same marks.
        dir := scratch(t);
        script := tprint("(sleep 0.8; echo late >&2; echo ok >'%/mark') &", dir);
        _, error := run(cmd("sh", "-c", script));
        expect_equal(error, "");
        sleep_milliseconds(1500);
        expect(file_exists(tprint("%/mark", dir)), "the daemon died where bash's would not");
    } @test @timeout(60)

    late_stderr_against_python :: (t: *Test) {
        if !which("python3") { skip(t, "no python3 here"); return; }
        script := "(sleep 0.6; echo late >&2) & echo early >&2";
        // What Python's capture_output finds is the answer.
        c := cmd("python3", "-c", "import subprocess, sys; sys.stdout.write(subprocess.run(['sh', '-c', sys.argv[1]], capture_output=True, text=True).stderr)", script);
        want, want_error := output(c);
        expect_equal(want_error, "");
        expect_equal(want, "early\nlate");
        defer free(want);
        ours := cmd("sh", "-c", script);
        ours.stderr = CAPTURE;
        result, error := run(ours);
        expect_equal(error, "");
        expect_equal(trim(result.stderr), want);
        free_result(*result);
    } @test

    signal_handlers_are_left_alone :: (t: *Test) {
        child := build_child(t);
        text, error := output(cmd(child, "handlers-left-alone"));
        defer free(text);
        expect_equal(error, "");
        expect_equal(text, "int true true hup true term true");
    } @test

    with_a_handler_of_io_ctrl_c_reaches_the_job :: (t: *Test) {
        child := build_child(t);
        if !which("python3") { skip(t, "no python3 here"); return; }
        for mode: string.["timeout", "wait", "stopped", "draining"] {
            // A real terminal, and a real Ctrl-C. A stopped process only acts on it once woken, which this also does.
            text := in_terminal(t, "\\x03", 15, child, "catch-and-wait", mode);
            // While reading a pipe, with its program gone, it's what holds the pipe that gets it, and this ends well.
            if mode == "draining" expect(contains(text, "EXITED 0 true in time"), text);
            else expect(contains(text, "SIGNALED 2 true in time"), text);
            expect(contains(text, "afterwards []"), text);
            expect(contains(text, "status: exit 0"), text);
        }
    } @test @timeout(60)

    a_job_and_the_terminal :: (t: *Test) {
        child := build_child(t);
        if !which("python3") || !which("bash") { skip(t, "no python3 or bash here"); return; }
        // A shell's answer: with job control off, `command &` reads nothing and doesn't stop.
        oracle := in_terminal(t, "", 8, "/bin/sh", "-c", "(read x; echo got=[$x]) & wait; echo READY");
        expect(contains(oracle, "got=[]"), oracle);
        for mode: string.["job", "timeout"] {
            text := in_terminal(t, "typed\\n", 8, child, "read-the-terminal", mode);
            expect(contains(text, "got=[]"), text);
            expect(contains(text, "status: exit 0"), text);
        }
        // Keeping it in this program's group, it has the terminal.
        text := in_terminal(t, "typed\\n", 8, child, "read-the-terminal", "foreground");
        expect(contains(text, "got=[typed]"), text);
        // What changes the terminal gets stopped by the system. That's reported, rather than waited for.
        text = in_terminal(t, "", 8, child, "change-the-terminal");
        expect(contains(text, "NEEDS_TERMINAL true"), text);
        expect(contains(text, "status: exit 0"), text);
        // The job's status says so, whichever stage it was. The system stops the whole group, so both are named, and the
        // one that did it can't be picked out.
        text = in_terminal(t, "", 8, child, "second-stage-needs-terminal");
        expect(contains(text, "NEEDS_TERMINAL NEEDS_TERMINAL"), text);
        expect(contains(text, "stty -echo"), text);
        expect(contains(text, "status: exit 0"), text);
        text = in_terminal(t, "", 8, child, "one-stage-stopped");
        expect(contains(text, "NEEDS_TERMINAL NEEDS_TERMINAL"), text);
        // And since it's the whole group, a process further down is seen by its parent stopping too.
        text = in_terminal(t, "", 10, child, "grandchild-needs-terminal");
        expect(contains(text, "NEEDS_TERMINAL"), text);
        expect(contains(text, "status: exit 0"), text);
        // A SIGTTOU sent by hand, on a terminal, can't be told from the real thing, which the README says.
        // With no terminal at all it can: there it's a plain stop, which a timeout ends.
        c := cmd("python3", "-c", "import os, sys; os.setsid(); os.execv(sys.argv[1], sys.argv[1:])", child, "stopped-by-hand");
        by_hand, by_hand_error := output(c);
        expect_equal(by_hand_error, "");
        expect_equal(by_hand, "TIMED_OUT");
        free(by_hand);
    } @test @timeout(60)

    a_group_number_stays_taken_until_the_end :: (t: *Test) {
        child := build_child(t);
        dir := scratch(t);
        // While wait reads a pipe something else holds, the job's first process has ended, and if it had been collected
        // its number could go to a stranger, whom a kill or Ctrl-C would then hit. So it's still a zombie: `ps` says so.
        pid_file := tprint("%/pid", dir);
        beat := tprint("%/beat", dir);
        job, error := start(cmd(child, "leave-behind-holding-stdout", beat, "2500", pid_file), capture_output = true);
        expect_equal(error, "");
        wait_for_beat(beat);
        watcher := cmd("sh", "-c", "sleep 0.8; ps -o stat= -p \"$(cat \"$0\")\"", pid_file);
        watch_job: Shell_Job;
        watch_job, error = start(watcher, capture_output = true);
        expect_equal(error, "");
        result, wait_error := wait(*job);
        expect_equal(wait_error, "");
        free_result(*result);
        seen, seen_error := wait(*watch_job);
        expect_equal(seen_error, "");
        expect(begins_with(trim(seen.output), "Z"), seen.output);
        free_result(*seen);
    } @test @timeout(60)

    a_finished_job_is_forgotten :: (t: *Test) {
        child := build_child(t);
        dir := scratch(t);
        // After more finished jobs than there are places to remember groups, a new one still gets its signal.
        beat := tprint("%/beat", dir);
        pid_file := tprint("%/pid", dir);
        job, error := start(cmd(child, "many-jobs-then-a-tree", beat, "30000", pid_file));
        expect_equal(error, "");
        wait_for_beat(beat);
        pid := read_pid(pid_file);
        _, kill_error := run(cmd("sh", "-c", tprint("kill -TERM %", pid)));
        expect_equal(kill_error, "");
        wait(*job);
        expect(!is_beating(beat), "a job's group wasn't remembered");
    } @test @timeout(120)

    stopped_processes_are_woken_to_be_killed :: (t: *Test) {
        child := build_child(t);
        dir := scratch(t);
        // A timeout ends a stopped job as well.
        stopped := cmd("sh", "-c", "kill -STOP $$");
        stopped.timeout_ms = 500;
        ended, ended_error := run(stopped);
        expect_equal(ended.status, Shell_Status.TIMED_OUT);
        // A stopped process acts on SIGTERM only once it's running again.
        job, error := start(cmd("sh", "-c", "kill -STOP $$"));
        expect_equal(error, "");
        sleep_milliseconds(300);
        began := current_time_monotonic();
        kill(*job);
        result, wait_error := wait_or_kill(*job, 5000);
        expect(to_milliseconds(current_time_monotonic() - began) < 4500, "SIGTERM didn't wake it");
        expect_equal(result.signal, 15);
        // The same when it's this program's signal being passed on.
        stopped_pid := tprint("%/stopped", dir);
        pid_file := tprint("%/pid", dir);
        outer: Shell_Job;
        outer, error = start(cmd(child, "stop-in-a-job", stopped_pid, pid_file));
        expect_equal(error, "");
        began = current_time_monotonic();
        while !file_exists(stopped_pid) && to_milliseconds(current_time_monotonic() - began) < 20000 sleep_milliseconds(10);
        sleep_milliseconds(300);
        pid := read_pid(pid_file);
        inner := read_pid(stopped_pid);
        _, kill_error := run(cmd("sh", "-c", tprint("kill -TERM %", pid)));
        expect_equal(kill_error, "");
        wait(*outer);
        // Or it's still there stopped, in which case this test cleans it up.
        gone := false;
        began = current_time_monotonic();
        while !gone && to_milliseconds(current_time_monotonic() - began) < 3000 {
            gone = !succeeds(cmd("sh", "-c", tprint("kill -0 % 2>/dev/null", trim(inner))));
            sleep_milliseconds(50);
        }
        run(cmd("sh", "-c", tprint("kill -9 % 2>/dev/null; true", trim(inner))));
        expect(gone, "a forwarded signal didn't wake it");
    } @test @timeout(60)

    a_signal_reaches_a_stopped_job_under_a_subreaper :: (t: *Test) {
        child := build_child(t);
        dir := scratch(t);
        if !which("python3") { skip(t, "no python3 here"); return; }
        // Normally, this program's end orphans the group, and the system then wakes it. A subreaper in the same session
        // (a service manager, a container's init) means it isn't orphaned, so the signal passed on has to wake it.
        script := #string PY
import ctypes, os, signal, subprocess, sys, time
ctypes.CDLL(None).prctl(36, 1, 0, 0, 0)
stopped, pid_file, child = sys.argv[1:4]
p = subprocess.Popen([child, "stopped-job-then-signalled", stopped, pid_file])
while not (os.path.exists(stopped) and open(stopped).read().strip()): time.sleep(.01)
inner = int(open(stopped).read())
time.sleep(.3)
os.kill(int(open(pid_file).read()), signal.SIGTERM)
p.wait()
for _ in range(100):
    got, status = os.waitpid(inner, os.WNOHANG)
    if got: break
    time.sleep(.03)
print("ended" if got else "still stopped")
if not got:
    os.kill(inner, signal.SIGKILL)
PY
        text, error := output(cmd("python3", "-c", script, tprint("%/stopped", dir), tprint("%/pid", dir), child));
        defer free(text);
        expect_equal(error, "");
        expect_equal(text, "ended");
    } @test @only(.LINUX) @timeout(60)

    // The test's way to not hang when what it's checking breaks.
    wait_or_kill :: (job: *Shell_Job, ms: int) -> Shell_Result, string {
        began := current_time_monotonic();
        while is_running(job) && to_milliseconds(current_time_monotonic() - began) < ms sleep_milliseconds(10);
        if is_running(job) kill(job, force = true);
        result, error := wait(job);
        return result, error;
    }

    groups_are_for_what_can_be_killed :: (t: *Test) {
        child := build_child(t);
        mine := tprint("%", c_getpgrp());
        // A plain run stays in this program's group, where Ctrl-C and the terminal reach it.
        text, error := output(cmd(child, "process-group"));
        expect_equal(error, "");
        expect_equal(text, mine);
        free(text);
        // With a timeout, or as a job, it has its own.
        c := cmd(child, "process-group");
        c.timeout_ms = 60000;
        text, error = output(c);
        expect_equal(error, "");
        expect(text != "" && text != mine, text);
        free(text);
        job: Shell_Job;
        job, error = start(cmd(child, "process-group"), capture_output = true);
        result, wait_error := wait(*job);
        expect_equal(wait_error, "");
        expect(trim(result.output) != "" && trim(result.output) != mine, result.output);
        free_result(*result);
        // All stages share one.
        p := cmd(child, "process-group") | cmd(child, "process-group-and-input");
        p.timeout_ms = 60000;
        text, error = output(p);
        expect_equal(error, "");
        both := fields(text);
        expect_equal(both.count, 2);
        if both.count == 2 { expect_equal(both[0], both[1]); expect(both[0] != mine, both[0]); }
        free(text);
        // foreground keeps it here, for a program that needs the terminal.
        c = cmd(child, "process-group");
        c.timeout_ms = 60000;
        c.foreground = true;
        text, error = output(c);
        expect_equal(error, "");
        expect_equal(text, mine);
        free(text);
        job, error = start(c, capture_output = true);
        result, wait_error = wait(*job);
        expect_equal(trim(result.output), mine);
        free_result(*result);
    } @test @timeout(60)

    a_signal_while_a_job_is_being_started :: (t: *Test) {
        child := build_child(t);
        dir := scratch(t);
        // At whatever moment it comes, a job either isn't started or gets it too. Each of these is one try at a moment when
        // it once didn't: after the process was there, and before this program had made a note of it.
        for 1..60 {
            beat := tprint("%/beat%", dir, it);
            pid_file := tprint("%/pid%", dir, it);
            job, error := start(cmd(child, "tree-with-a-job", beat, "20000", pid_file));
            expect_equal(error, "");
            began := current_time_monotonic();
            while size_of_file(pid_file) == 0 && to_milliseconds(current_time_monotonic() - began) < 30_000 {}
            pid := string_to_int(read_pid(pid_file));
            spin := current_time_monotonic();
            while to_microseconds(current_time_monotonic() - spin) < it * 20 {}
            c_kill(cast(s32) pid, 2);
            wait(*job);
        }
        sleep_milliseconds(500);
        sizes: [61] int;
        for 1..60 sizes[it] = size_of_file(tprint("%/beat%", dir, it));
        sleep_milliseconds(1000);
        missed := 0;
        for 1..60 if size_of_file(tprint("%/beat%", dir, it)) != sizes[it] missed += 1;
        expect_equal(missed, 0, "jobs that went on alone");
    } @test @timeout(120)

    a_signal_while_other_threads_start_jobs :: (t: *Test) {
        child := build_child(t);
        dir := scratch(t);
        started, missed := 0;
        for 1..12 {
            folder := tprint("%/%", dir, it);
            make_folder(folder);
            job, error := start(cmd(child, "start-on-threads", folder));
            expect_equal(error, "");
            pid_file := tprint("%/pid", folder);
            began := current_time_monotonic();
            while size_of_file(pid_file) == 0 && to_milliseconds(current_time_monotonic() - began) < 30_000 sleep_milliseconds(1);
            pid := string_to_int(read_pid(pid_file));
            sleep_milliseconds(cast(s32) it);
            c_kill(cast(s32) pid, 2);
            result, _ := wait(*job);
            expect_equal(result.signal, 2);
        }
        sleep_milliseconds(500);
        sizes: [..] int;
        sizes.allocator = temp;
        files := file_list(dir, recursive = true,, temp);
        for files array_add(*sizes, size_of_file(it));
        sleep_milliseconds(1000);
        for files {
            if contains(it, "/work/") && !ends_with(it, "/pid") && !ends_with(it, "/child") started += 1;
            if size_of_file(it) != sizes[it_index] missed += 1;
        }
        expect(started > 12, tprint("only % jobs were started", started));
        expect_equal(missed, 0, tprint("of % jobs, went on alone", started));
    } @test @timeout(120)

    signals_to_this_program_reach_its_jobs :: (t: *Test) {
        child := build_child(t);
        dir := scratch(t);
        // What a terminal would have sent to the whole group has to get to a group of its own too, or Ctrl-C leaves
        // background jobs running. The child ends as the signal's default action says, and its job with it.
        for signal: string.["INT", "TERM", "HUP", "QUIT"] {
            beat := tprint("%/beat-%", dir, signal);
            pid_file := tprint("%.pid", beat);
            c := cmd(child, "tree-with-a-job", beat, "30000", pid_file);
            job, error := start(c);
            expect_equal(error, "");
            wait_for_beat(beat);
            pid := read_pid(pid_file);
            _, kill_error := run(system_shell(tprint("kill -% %", signal, pid)));
            expect_equal(kill_error, "");
            began := current_time_monotonic();
            result, wait_error := wait(*job);
            expect(to_milliseconds(current_time_monotonic() - began) < 10000, tprint("SIG% left the job holding its pipes", signal));
            want := int.[2, 15, 1, 3];
            expect_equal(result.status, Shell_Status.SIGNALED);
            expect_equal(result.signal, want[it_index]);
            expect(!is_beating(beat), tprint("SIG% didn't reach the job", signal));
        }
        // Under the interpreter as well, where the handler runs inside it.
        source := tprint("%helper/child.jai", #filepath);
        beat := tprint("%/beat-interp", dir);
        pid_file := tprint("%.pid", beat);
        job, error := start(cmd("jaic", source, "-interp", "--", "tree-with-a-job", beat, "30000", pid_file, child));
        expect_equal(error, "");
        wait_for_beat(beat);
        pid := read_pid(pid_file);
        _, kill_error := run(system_shell(tprint("kill -INT %", pid)));
        expect_equal(kill_error, "");
        began := current_time_monotonic();
        result, wait_error := wait(*job);
        expect(to_milliseconds(current_time_monotonic() - began) < 10000, "SIGINT left the job holding its pipes under the interpreter");
        expect_equal(result.signal, 2);
        expect(!is_beating(beat), "SIGINT didn't reach the job under the interpreter");
    } @test @timeout(120)
}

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

windows_batch_tree_and_real_tools :: (t: *Test) {
    child := build_child(t);
    dir := scratch(t);
    // A `.cmd` wrapper, as npm and most of a Node toolchain are: killing it reaches what it started, not only cmd.exe.
    beat := tprint("%/beat", dir);
    wrapper := tprint("%/wrapper.cmd", dir);
    write_text(wrapper, tprint("@\"%\" beat \"%\" 30000\r\n", to_backslashes(child), to_backslashes(beat)));
    job, error := start(cmd(wrapper));
    expect_equal(error, "");
    wait_for_beat(beat);
    began := current_time_monotonic();
    kill(*job);
    wait(*job);
    expect(to_milliseconds(current_time_monotonic() - began) < 10000, "the kill took too long");
    expect(!is_beating(beat), "what the batch file started survived");
    // Another parser's view of the arguments: Python uses the Microsoft C runtime's own.
    if which("python") {
        tricky := string.["a b", "\"", "a\"b", "\\", "a\\", "a b\\", "\\\"", "%PATH%", "é ✓", ""];
        c := cmd("python", "-c", "import sys; sys.stdout.buffer.write('|'.join(sys.argv[1:]).encode())");
        add_args(*c, ..tricky);
        text, text_error := output(c);
        expect_equal(text_error, "");
        expect_equal(text, join(..tricky, "|",, temp));
        free(text);
    }
    // A real `.cmd`, found through PATHEXT, with a version number at the end of it.
    if which("npm") {
        text, text_error := output(cmd("npm", "--version"));
        expect_equal(text_error, "");
        expect(text != "" && text[0] >= #char "0" && text[0] <= #char "9", text);
        free(text);
    }
    // What cmd.exe writes has its line endings, which `output` leaves between lines and `lines` takes off.
    text, text_error := output(system_shell("echo a&echo b"));
    expect_equal(text_error, "");
    expect_equal(text, "a\r\nb");
    free(text);
    l, lines_error := lines(system_shell("echo a&echo b"));
    expect_equal(lines_error, "");
    expect_equal(l, string.["a", "b"]);
    free_lines(*l);
} @test @only(.WINDOWS) @timeout(120)

windows_batch_files :: (t: *Test) {
    dir := scratch(t);
    batch := tprint("%/show args.cmd", dir);
    write_text(batch, "@echo off\r\necho %1 %2 %3\r\nexit /b 9\r\n");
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
        // Windows opens the second and third names as the same file.
        for name: string.[batch, tprint("%.", batch), tprint("% ", batch)] {
            result, error = run(cmd(name, it));
            expect_equal(result.status, Shell_Status.NOT_STARTED);
            expect(contains(error, "batch file"), error);
        }
        result, error = run(cmd(tprint("%::$DATA", batch), it));
        expect_equal(result.status, Shell_Status.NOT_STARTED);
    }
} @test @only(.WINDOWS)

to_backslashes :: (s: string) -> string { return replace(s, "/", "\\",, temp); }
