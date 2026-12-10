// Running programs: exit codes and errors, capture, redirection, pipelines, environment, jobs.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "shell";

#if OS == .WINDOWS {
    FAIL_WITH_STDERR :: "echo oops-from-stderr 1>&2 & exit 3";
    PRINT_FOO :: "echo %FOO%";
} else {
    FAIL_WITH_STDERR :: "echo oops-from-stderr >&2; exit 3";
    PRINT_FOO :: "printf '%s\\n' \"$FOO\"";
}

exit_code_and_error_message :: (t: *Test) {
    c := system_shell(FAIL_WITH_STDERR);
    c.stderr = NULL_DEVICE;
    result, error := run(c);
    expect_equal(result.status, Shell_Status.EXITED);
    expect_equal(result.exit_code, 3);
    expect(contains(error, "exited with code 3"), error);
    // With stderr captured, the error carries its last lines.
    c.stderr = CAPTURE;
    result, error = run(c);
    free(result.stderr);
    expect(contains(error, "oops-from-stderr"), error);
    expect(contains(error, command_text(c)), error);
} @test

check_off_and_ok_codes :: (t: *Test) {
    c := system_shell("exit 3");
    c.check = false;
    result, error := run(c);
    expect_equal(error, "");
    expect_equal(result.exit_code, 3);
    c.check = true;
    c.ok_exit_codes = .[1, 3];
    result, error = run(c);
    expect_equal(error, "");
    expect(succeeds(system_shell("exit 0")));
    expect(!succeeds(system_shell("exit 1")));
} @test

missing_program_is_an_error :: (t: *Test) {
    result, error := run(cmd("jai-shell-surely-no-such-program"));
    expect_equal(result.status, Shell_Status.NOT_STARTED);
    expect(contains(error, "no `jai-shell-surely-no-such-program` on PATH"), error);
    expect(!succeeds(cmd("jai-shell-surely-no-such-program")));
    expect_equal(which("jai-shell-surely-no-such-program"), "");
    // Two mistakes everyone makes get told what to do.
    _, error = run(cmd("jai-shell-surely not-a program"));
    expect(contains(error, "each argument as its own string"), error);
    #if OS == .WINDOWS _, error = run(cmd("mklink"));   // not `dir`: Git's Unix tools on PATH have one
    else _, error = run(cmd("export", "X=1"));
    expect(contains(error, "built into the shell"), error);
    // A redirect that can't be opened names the command too.
    c := system_shell("exit 0");
    c.stdin = from_file("jai-shell-surely-no-such-file");
    _, error = run(c);
    expect(contains(error, command_text(c)), error);
    expect(contains(error, "can't open"), error);
    #if OS == .WINDOWS expect(ends_with(to_lower_copy(which("cmd"),, temp), "cmd.exe"));
    else expect(ends_with(which("sh"), "/sh"));
} @test

output_trims_newlines :: (t: *Test) {
    text, error := output(system_shell("echo hello"));
    defer free(text);
    expect_equal(error, "");
    expect_equal(text, "hello");
} @test

redirect_to_file_and_append :: (t: *Test) {
    path := copy_string(tprint("%/out.txt", temp_dir(t)),, temp);
    c := system_shell("echo first");
    c.stdout = to_file(path);
    _, error := run(c);
    expect_equal(error, "");
    c = system_shell("echo second");
    c.stdout = append_to(path);
    _, error = run(c);
    expect_equal(error, "");
    l, read_error := read_lines(path);
    defer free_lines(*l);
    expect_equal(read_error, "");
    expect_equal(l.count, 2);
    if l.count == 2 { expect_equal(trim(l[0]), "first"); expect_equal(trim(l[1]), "second"); }
    // Truncate again.
    c = system_shell("echo third");
    c.stdout = to_file(path);
    run(c);
    text, _ := cat(path);
    defer free(text);
    expect_equal(trim(text), "third");
} @test

per_command_environment :: (t: *Test) {
    c := system_shell(PRINT_FOO);
    set_env(*c, "FOO", "a b;c");
    text, error := output(c);
    defer free(text);
    expect_equal(error, "");
    expect_equal(text, "a b;c");
    expect(!has_env("FOO"));
} @test

scoped_env_and_dir_come_back :: (t: *Test) {
    root := copy_string(temp_dir(t),, temp);
    before := copy_string(shell_cwd(),, temp);
    inner :: (root: string) -> error: string {
        push_env("JAI_SHELL_SCOPED", "inside");
        error := push_dir(root);
        if error return error;
        if env("JAI_SHELL_SCOPED") != "inside" return "push_env didn't set it";
        _, run_error := run(system_shell("exit 4"));
        return run_error;   // leaving early, with an error
    }
    error := inner(root);
    expect(contains(error, "exited with code 4"), error);
    expect_equal(shell_cwd(), before);
    expect(!has_env("JAI_SHELL_SCOPED"));
} @test

jai_only_pipeline_streams :: (t: *Test) {
    // 50 MB from a Jai stage through a Jai stage into a counter, with no process at all.
    Count :: struct { bytes: int; lines: int; }
    produce :: (input: *Shell_Reader, output: *Shell_Writer, data: *void) -> string {
        line := "0123456789012345678901234567890123456789012345678\n";   // 50 bytes
        for 1..1_000_000 if !write(output, line) break;
        return "";
    }
    total: Count;
    count :: (line: string, c: *Count) { c.lines += 1; c.bytes += line.count + 1; }
    nothing: int;
    same :: (line: string) -> string { return line; }
    p := stage(produce, *nothing, "produce") | map_lines(same) | each_line(count, *total);
    _, error := run(p);
    expect_equal(error, "");
    expect_equal(total.lines, 1_000_000);
    expect_equal(total.bytes, 50_000_000);
} @test

jobs_start_and_wait :: (t: *Test) {
    jobs: [3] Shell_Job;
    for 0..2 {
        error: string;
        jobs[it], error = start(system_shell(tprint("exit %", it)));
        expect_equal(error, "");
    }
    for 0..2 {
        result, error := wait(*jobs[it]);
        expect_equal(result.exit_code, it);
        expect_equal(error != "", it != 0);
    }
    close(*jobs[0]);   // safe on a finished job
} @test
