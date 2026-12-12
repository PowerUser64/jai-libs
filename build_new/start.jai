// The only way in which the build starts a program from #run. There are two that it starts so: the test runner, which starts everything else with a time limit, and the archive tool. Both end when the build
// does (watch_parent.jai).
//
// On Jacket 0.45.0, on Linux and macOS, it's posix_spawn (test_process.jai) and not run_command. That one copies the whole compiler with fork(), and the copy goes on running Jai code. The compiler has several
// threads, and a lock that another one held at that moment is never let go in the copy, so the build waits for ever, before any time limit has begun. Measured on 2026-12-12 with ten starts one after another in
// #run: 2 of 1618 compiles hung with run_command, and 0 of 2333 with posix_spawn, whose copy only runs the system's own code.
//
// On the official compiler it's run_command, which is known to work in #run there. posix_spawn hasn't been tried in #run on it, nor `environ` by #elsewhere, so it isn't even given that code.

BY_POSIX_SPAWN :: #run OS != .WINDOWS && #exists(BUILD_OS);    // BUILD_OS is Jacket's
#if BY_POSIX_SPAWN #load "test_process.jai";

// Runs a program, the first of `command` by its absolute path, in `folder`, and waits for it. It has no time limit: both kinds have their own inside.
start_and_wait :: (folder: string, command: ..string) -> Ended, problem: string {
    ended: Ended;
    #if BY_POSIX_SPAWN {
        // What it prints goes to files without a name. The runner's output says how every test ended, and a test can write to all that has a path.
        job: Job;
        problem: string;
        job.output_descriptor, problem = file_without_name(this_run);
        if problem.count return ended, problem;
        defer close_file_without_name(job.output_descriptor);
        job.error_descriptor, problem = file_without_name(this_run);
        if problem.count return ended, problem;
        defer close_file_without_name(job.error_descriptor);
        array_add(*job.command, ..command);
        // The working folder is the whole compiler's, and what it starts gets that.
        before := copy_string(get_working_directory());
        set_working_directory(folder);
        ended = run_test_program(job);
        set_working_directory(before);
    } else {
        result, output, error := run_command(..command, working_directory = folder, capture_and_return_output = true);
        ended = ended_of(result);
        ended.output = output;
        ended.error  = error;
    }
    return ended, "";
}

ended_of :: (result: Process_Result) -> Ended {
    ended: Ended;
    if result.type == .FAILED_TO_LAUNCH return ended;
    ended.how  = ifx result.type == .EXITED then .EXITED else .SIGNALED;
    ended.code = ifx result.type == .EXITED then result.exit_code else result.signal;
    return ended;
}
