// The kit's own tests of libs/shell. The library's tests start cat, sleep, yes and other programs, and a helper built with Jacket's compiler, so most of them aren't run here.
// These start /bin/sh and nothing else: each script uses only what's built into the shell, and ends by itself.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "shell";

sh :: (script: string, arguments: ..string) -> Shell_Command {
    words: [..] string;
    array_add(*words, "/bin/sh", "-c", script, "sh");
    array_add(*words, ..arguments);
    return cmd(..words);
}

// Counts for some seconds and then ends. Nothing waits that long.
BUSY :: "i=0; while [ $i -lt 5000000 ]; do i=$((i+1)); done";

arguments_are_never_split_by_us :: (t: *Test) {
    text, error := output(sh("printf '[%s]' \"$@\"", "a b", "$HOME", "*", "; echo injected", ""));
    expect_equal(error, "");
    expect_equal(text, "[a b][$HOME][*][; echo injected][]");
} @test

text_goes_in_and_comes_out :: (t: *Test) {
    c := sh("read a; read b; printf '%s-%s' \"$b\" \"$a\"");
    c.stdin = from_text("one\ntwo\n");
    text, error := output(c);
    expect_equal(error, "");
    expect_equal(text, "two-one");
} @test

shells_and_a_jai_stage_in_one_pipeline :: (t: *Test) {
    louder :: (line: string) -> string { return tprint("%!", line); }
    p := sh("i=0; while [ $i -lt 1000 ]; do echo $i; i=$((i+1)); done") | map_lines(louder) | sh("n=0; while read line; do n=$((n+1)); last=$line; done; echo $n $last");
    text, error := output(p);
    expect_equal(error, "");
    expect_equal(text, "1000 999!");
} @test

the_last_stage_that_fails_decides :: (t: *Test) {
    result, error := run(sh("exit 5") | sh("exit 0"));
    expect_equal(result.exit_code, 5);
    expect(contains(error, "(stage 1 of 2) exited with code 5"), error);
    result, error = run(sh("exit 5") | sh("exit 6"));
    expect_equal(result.exit_code, 6);
} @test

a_writer_ends_when_nobody_reads :: (t: *Test) {
    text, error := output(sh("i=0; while [ $i -lt 5000000 ]; do echo y || exit 0; i=$((i+1)); done") | head(3));
    expect_equal(error, "");
    expect_equal(text, "y\ny\ny");
} @test

a_signal_is_reported :: (t: *Test) {
    result, error := run(sh("kill -9 $$"));    // itself
    expect_equal(result.status, Shell_Status.SIGNALED);
    expect_equal(result.signal, 9);
    expect(contains(error, "killed by signal 9"), error);
} @test

a_time_limit_ends_a_command :: (t: *Test) {
    c := sh(BUSY);
    c.timeout_ms = 200;
    before := seconds_since_init();
    result, error := run(c);
    expect_equal(result.status, Shell_Status.TIMED_OUT);
    expect(contains(error, "timed out after 200 ms"), error);
    assert_that(seconds_since_init() - before, less_than(3));
} @test

a_job_is_ended_by_us :: (t: *Test) {
    job, error := start(sh(BUSY));
    expect_equal(error, "");
    expect(is_running(*job));
    kill(*job);
    result, wait_error := wait(*job);
    expect_equal(result.status, Shell_Status.SIGNALED);
    expect_equal(result.signal, 15);
} @test
