// Unix-only behaviour, against the real tools: large pipelines, SIGPIPE, stdin, 2>&1, timeouts.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "shell";

big_pipeline_through_three_processes :: (t: *Test) {
    // 50 MiB, more than any pipe buffer, through three processes and a Jai stage: no deadlock and every byte.
    same :: (line: string) -> string { return line; }
    line := "0123456789012345678901234567890123456789012345678";   // 50 bytes with its newline
    p := cmd("yes", line) | cmd("head", "-c", "52428800") | cmd("cat") | map_lines(same) | cmd("cat") | cmd("wc", "-lc");
    text, error := output(p);
    defer free(text);
    expect_equal(error, "");
    f := fields(text);
    expect_equal(f.count, 2);
    if f.count == 2 { expect_equal(f[0], "1048576"); expect_equal(f[1], "52428800"); }
} @test @only(.LINUX,.MACOS) @timeout(120)

capture_large_output :: (t: *Test) {
    result, error := capture(cmd("head", "-c", "10000000", "/dev/zero"));
    defer free_result(*result);
    expect_equal(error, "");
    expect_equal(result.output.count, 10_000_000);
} @test @only(.LINUX,.MACOS)

pipefail_and_sigpipe :: (t: *Test) {
    // The last failing stage decides.
    result, error := run(cmd("sh", "-c", "exit 5") | cmd("sh", "-c", "cat >/dev/null; exit 0") | cmd("true"));
    expect_equal(result.exit_code, 5);
    expect(contains(error, "(stage 1 of 3) exited with code 5"), error);
    result, error = run(cmd("sh", "-c", "exit 5") | cmd("sh", "-c", "exit 6"));
    expect_equal(result.exit_code, 6);
    // `yes` dies of SIGPIPE when head stops reading: that's success, as a shell user expects.
    text: string;
    text, error = output(cmd("yes") | cmd("head", "-n", "2"));
    expect_equal(error, "");
    expect_equal(text, "y\ny");
    free(text);
    text, error = output(cmd("yes") | head(3));
    expect_equal(error, "");
    expect_equal(text, "y\ny\ny");
    free(text);
    // But a SIGPIPE in the last stage, or another signal, is a failure.
    result, error = run(cmd("sh", "-c", "kill -9 $$"));
    expect_equal(result.status, Shell_Status.SIGNALED);
    expect_equal(result.signal, 9);
    expect(contains(error, "killed by signal 9"), error);
} @test @only(.LINUX,.MACOS)

stdin_from_text_and_file :: (t: *Test) {
    path := copy_string(tprint("%/in.txt", temp_dir(t)),, temp);
    big := talloc_string(3_000_000);
    for 0..big.count-1 big[it] = cast(u8) (#char "a" + it % 26);
    c := cmd("wc", "-c");
    c.stdin = from_text(big);
    text, error := output(c);
    expect_equal(trim(text), "3000000");
    free(text);
    write_file(path, "b\na\nc\n");
    c = cmd("sort");
    c.stdin = from_file(path);
    text, error = output(c);
    expect_equal(text, "a\nb\nc");
    free(text);
    c = cmd("cat");
    c.stdin = NULL_DEVICE;
    text, error = output(c);
    expect_equal(text, "");
    free(text);
} @test @only(.LINUX,.MACOS)

stderr_to_stdout_and_back :: (t: *Test) {
    c := cmd("sh", "-c", "echo out; echo err >&2");
    c.stderr = TO_STDOUT;
    text, error := output(c);
    expect_equal(text, "out\nerr");
    free(text);
    c = cmd("sh", "-c", "echo to-err");
    c.stdout = TO_STDERR;
    c.stderr = NULL_DEVICE;
    text, error = output(c);
    expect_equal(text, "");
    free(text);
} @test @only(.LINUX,.MACOS)

timeout_kills :: (t: *Test) {
    c := cmd("sleep", "10");
    c.timeout_ms = 100;
    start_time := current_time_monotonic();
    result, error := run(c);
    expect_equal(result.status, Shell_Status.TIMED_OUT);
    expect(contains(error, "timed out after 100 ms"), error);
    expect(to_milliseconds(current_time_monotonic() - start_time) < 5000);
} @test @only(.LINUX,.MACOS)

kill_a_job :: (t: *Test) {
    job, error := start(cmd("sleep", "10"));
    expect(is_running(*job));
    kill(*job);
    result, wait_error := wait(*job);
    expect_equal(result.status, Shell_Status.SIGNALED);
    expect_equal(result.signal, 15);
} @test @only(.LINUX,.MACOS)

arguments_are_never_split :: (t: *Test) {
    text, error := output(cmd("printf", "[%s]", "a b", "$HOME", "*", "; echo injected", ""));
    defer free(text);
    expect_equal(text, "[a b][$HOME][*][; echo injected][]");
} @test @only(.LINUX,.MACOS)

dir_and_clear_env :: (t: *Test) {
    root := copy_string(temp_dir(t),, temp);
    c := cmd("pwd");
    c.dir = root;
    text, error := output(c);
    real, _ := realpath(root);
    expect_equal(text, real);
    free(text);
    c = cmd("/usr/bin/env");
    c.clear_env = true;
    set_env(*c, "ONLY", "1");
    text, error = output(c);
    expect_equal(text, "ONLY=1");
    free(text);
    c = cmd("pwd");
    c.dir = tprint("%/missing", root);
    _, error = run(c);
    expect(contains(error, "doesn't exist"), error);
} @test @only(.LINUX,.MACOS)
