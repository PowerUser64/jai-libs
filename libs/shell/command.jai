// SPDX-License-Identifier: MIT
// Commands, pipelines and jobs.

// Where a process's standard input, output or error goes. Make one with [from_file], [from_text], [to_file] or
// [append_to], or use the constants [NULL_DEVICE], [TO_STDOUT], [TO_STDERR] and [INHERIT].
Shell_Redirect :: struct {
    kind: Shell_Redirect_Kind;
    value: string;   // the path, or the text for TEXT; borrowed
}

Shell_Redirect_Kind :: enum u8 {
    DEFAULT;      // this program's own handle, passed on untouched
    INHERIT;      // the same, stated: for stdin it also holds for a job in a process group of its own, see [kill]
    NULL;         // /dev/null or NUL
    READ_FILE;    // < path
    TEXT;         // <<< text
    WRITE_FILE;   // > path
    APPEND_FILE;  // >> path
    TO_STDOUT;    // 2>&1
    TO_STDERR;    // 1>&2
    CAPTURE;      // stderr only: read to its end, kept in `Shell_Result.stderr`, and not shown
}

NULL_DEVICE :: Shell_Redirect.{kind = .NULL};
TO_STDOUT   :: Shell_Redirect.{kind = .TO_STDOUT};
TO_STDERR   :: Shell_Redirect.{kind = .TO_STDERR};
INHERIT     :: Shell_Redirect.{kind = .INHERIT};
CAPTURE     :: Shell_Redirect.{kind = .CAPTURE};

// `< path`.
from_file :: (path: string) -> Shell_Redirect { return .{.READ_FILE, path}; }
// The text as standard input, written by a thread so a large text can't block.
from_text :: (text: string) -> Shell_Redirect { return .{.TEXT, text}; }
// `> path`: created or truncated.
to_file :: (path: string) -> Shell_Redirect { return .{.WRITE_FILE, path}; }
// `>> path`: created or appended to.
append_to :: (path: string) -> Shell_Redirect { return .{.APPEND_FILE, path}; }

// A program and its arguments, run without a shell. Make it with [cmd], set fields, then [run], [output], [lines],
// [succeeds] or [start] it, or join it to others with `|`.
//
// A `Shell_Command` borrows its strings and keeps its argument list in temporary storage: build it and run it, and
// don't keep it across a `reset_temporary_storage`.
Shell_Command :: struct {
    argv: [..] string;
    dir: string;                       // the child's working directory, if not the current one
    env: [..] Shell_Env_Change;        // added to (or removed from) the inherited environment; see [set_env]
    clear_env: bool;                   // start from an empty environment instead of this program's; it's still found on this program's PATH, unless it sets or unsets its own
    stdin: Shell_Redirect;
    stdout: Shell_Redirect;
    stderr: Shell_Redirect;
    check := true;                     // a failure is an error; false accepts any exit code (still an error if it can't start)
    ok_exit_codes: [] int;             // exit codes that count as success beside 0, which always does
    timeout_ms := -1;                  // killed after this long, which is an error; -1 waits for ever
    foreground: bool;                  // with [start] or `timeout_ms`: stay in this program's process group, see [kill]
    script: bool;                      // from [system_shell]: the last argument is text for cmd.exe (Windows)
}

Shell_Env_Change :: struct {
    name: string;
    value: string;
    unset: bool;
}

// A procedure run on its own thread as one stage of a pipeline, reading the previous stage's output and writing
// the next one's input. Line helpers such as [filter_lines] and the text commands ([grep], [head], ...) make these.
Shell_Filter :: struct {
    proc: (input: *Shell_Reader, output: *Shell_Writer, filter: *Shell_Filter) -> error: string;
    name: string;      // shown in error messages
    user_proc: *void;
    data: *void;
}

Shell_Stage :: struct {
    is_filter: bool;
    command: Shell_Command;
    filter: Shell_Filter;
}

// Stages joined by OS pipes: `cmd("a") | cmd("b") | filter_lines(f)`. Each stage starts at once and data streams
// through, so outputs of any size pass without being held whole. `stdin` and `stdout` apply to the ends, unless the
// end stage's command sets its own. The stage list is in temporary storage.
Shell_Pipeline :: struct {
    stages: [..] Shell_Stage;
    stdin: Shell_Redirect;
    stdout: Shell_Redirect;
    timeout_ms := -1;    // for the whole pipeline, as well as each command's own
}

// How a command or pipeline ended.
Shell_Status :: enum u8 {
    NOT_RUN;
    EXITED;        // `exit_code` holds its code
    SIGNALED;      // killed by `signal` (Linux, macOS)
    TIMED_OUT;     // killed after its `timeout_ms`
    NEEDS_TERMINAL;   // stopped by the system for using the terminal from a process group of its own, then killed
    NOT_STARTED;   // the program wasn't found or couldn't be started
    UNKNOWN;       // it ended, and something else in this program had collected it, so how isn't known (Linux, macOS)
}

// What [run], [capture] and [wait] report. `output` is the captured standard output, and `stderr` what stages with
// `stderr = CAPTURE` wrote, in stage order (both from `context.allocator`, free them with [free_result]). `stages` has
// one entry per stage, in temporary storage.
Shell_Result :: struct {
    status: Shell_Status;
    exit_code: int = -1;
    signal: int;
    output: string;
    stderr: string;
    stages: [] Shell_Stage_Result;
}

Shell_Stage_Result :: struct {
    command: string;       // the command line as a shell would show it, or the filter's name
    status: Shell_Status;
    exit_code: int = -1;
    signal: int;
    stderr_tail: string;   // the last lines it wrote to stderr, when kept
    error: string;
}

// Process-wide switches, like a shell's `set` options.
Shell_Options :: struct {
    trace: bool;            // `set -x`: print each command line to stderr, prefixed with "+ ", before it runs
    exit_on_error: bool;    // `set -e`: a failing command prints its error and ends the program with status 1

    // How large a regular expression of [grep] and [sed] may be, at most 100,000; past it, it's an error. 10,000 is twice what a long one
    // takes, or a list of 1,400 words. The worst of that size takes 0.25 ms for each byte of text, and the time grows with the
    // size, so lower this for patterns that come from someone else (500 is plenty without `\pL`), and raise it for longer lists of words.
    max_regex_instructions := 10_000;
}
shell_options: Shell_Options;

// Releases a [Shell_Result]'s captured output.
free_result :: (result: *Shell_Result) {
    free(result.output);
    free(result.stderr);
    result.* = .{};
}

// A command: the program, then its arguments, each one argument as given. Nothing is split, globbed or expanded,
// so a file name with spaces or `;` is just a file name.
//
// ```jai
// c := cmd("git", "log", "-n", "3", "--format=%s");
// assert(c.argv.count == 5 && c.argv[4] == "--format=%s");
// ```
cmd :: (argv: ..string) -> Shell_Command {
    c: Shell_Command;
    c.argv.allocator = temp;
    c.env.allocator = temp;
    array_add(*c.argv, ..argv);
    return c;
}

// Adds arguments: `add_args(*c, ..files)`.
add_args :: (c: *Shell_Command, values: ..string) {
    if !c.argv.allocator.proc c.argv.allocator = temp;
    array_add(*c.argv, ..values);
}

// Sets a variable for this command only.
set_env :: (c: *Shell_Command, name: string, value: string) {
    if !c.env.allocator.proc c.env.allocator = temp;
    array_add(*c.env, .{name, value, false});
}

// Removes a variable for this command only.
unset_env :: (c: *Shell_Command, name: string) {
    if !c.env.allocator.proc c.env.allocator = temp;
    array_add(*c.env, .{name, "", true});
}

// Opt-in shell syntax: runs `script` with `/bin/sh -c` (on Windows `cmd.exe /d /s /c`). Globs, `$VAR`, `|`, `;` and
// quotes in it are the shell's, and so is any injection: never build `script` from untrusted text. Prefer [cmd].
system_shell :: (script: string) -> Shell_Command {
    #if OS == .WINDOWS {
        root, _ := os_get_env("SystemRoot");
        c := cmd(tprint("%\\System32\\cmd.exe", root), "/d", "/s", "/c", script);
        c.script = true;
        return c;
    } else {
        return cmd("/bin/sh", "-c", script);
    }
}

operator | :: (a: Shell_Command, b: Shell_Command) -> Shell_Pipeline { p := to_pipeline(a); add_stage(*p, b); return p; }
operator | :: (a: Shell_Command, b: Shell_Filter) -> Shell_Pipeline { p := to_pipeline(a); add_stage(*p, b); return p; }
operator | :: (a: Shell_Filter, b: Shell_Command) -> Shell_Pipeline { p := to_pipeline(a); add_stage(*p, b); return p; }
operator | :: (a: Shell_Filter, b: Shell_Filter) -> Shell_Pipeline { p := to_pipeline(a); add_stage(*p, b); return p; }
operator | :: (a: Shell_Pipeline, b: Shell_Command) -> Shell_Pipeline { p := a; add_stage(*p, b); return p; }
operator | :: (a: Shell_Pipeline, b: Shell_Filter) -> Shell_Pipeline { p := a; add_stage(*p, b); return p; }

to_pipeline :: (c: Shell_Command) -> Shell_Pipeline {
    p: Shell_Pipeline;
    p.stages.allocator = temp;
    array_add(*p.stages, .{command = c});
    return p;
}

to_pipeline :: (f: Shell_Filter) -> Shell_Pipeline {
    p: Shell_Pipeline;
    p.stages.allocator = temp;
    array_add(*p.stages, .{is_filter = true, filter = f});
    return p;
}

add_stage :: (p: *Shell_Pipeline, c: Shell_Command) {
    if !p.stages.allocator.proc p.stages.allocator = temp;
    array_add(*p.stages, .{command = c});
}

add_stage :: (p: *Shell_Pipeline, f: Shell_Filter) {
    if !p.stages.allocator.proc p.stages.allocator = temp;
    array_add(*p.stages, .{is_filter = true, filter = f});
}

// Runs to the end, with standard output going where the command says (this program's own by default).
//
// `error` is empty on success and otherwise a line in temporary storage: the command line, how it ended, and the
// end of its stderr. With `check` off a non-zero exit is no error. In a pipeline any failing stage fails the whole,
// as with `set -o pipefail`; `exit_code` is then the last failing stage's. A stage before the last that dies of
// SIGPIPE because a later one stopped reading (`yes | head -1`) counts as success.
run :: (p: Shell_Pipeline) -> Shell_Result, error: string {
    job, error := launch(p, false);
    if error return .{status = .NOT_STARTED}, report(error);
    result, wait_error := wait(*job);
    return result, wait_error;
}
run :: (c: Shell_Command) -> Shell_Result, error: string { r, e := run(to_pipeline(c)); return r, e; }

// Runs and returns standard output, without the line ends at its end (as `$(...)` does), from `context.allocator`.
// What was captured is returned even when `error` isn't empty.
//
// ```jai
// text, error := output(system_shell("echo a-b"));
// assert(!error && text == "a-b");
// free(text);
// ```
output :: (p: Shell_Pipeline) -> string, error: string {
    result, error := capture(p);
    free(result.stderr);
    text := result.output;
    while text && text[text.count-1] == #char "\n" {
        text.count -= 1;
        if text && text[text.count-1] == #char "\r" text.count -= 1;
    }
    return text, error;
}
output :: (c: Shell_Command) -> string, error: string { s, e := output(to_pipeline(c)); return s, e; }

// Runs and returns standard output split into lines, each from `context.allocator`; release them with [free_lines].
lines :: (p: Shell_Pipeline) -> [..] string, error: string {
    result, error := capture(p);
    defer free_result(*result);
    return split_lines(result.output), error;
}
lines :: (c: Shell_Command) -> [..] string, error: string { l, e := lines(to_pipeline(c)); return l, e; }

// Runs and returns standard output as it is, in `result.output`, along with how it ended. Free it with [free_result].
capture :: (p: Shell_Pipeline) -> Shell_Result, error: string {
    job, error := launch(p, true);
    if error return .{status = .NOT_STARTED}, report(error);
    result, wait_error := wait(*job);
    return result, wait_error;
}
capture :: (c: Shell_Command) -> Shell_Result, error: string { r, e := capture(to_pipeline(c)); return r, e; }

// Whether it ran and succeeded, for `if` tests: `if succeeds(cmd("git", "diff", "--quiet")) ...`. Failure isn't an
// error here, nor is a program that can't be started (that's `false` too).
succeeds :: (p: Shell_Pipeline) -> bool {
    // Not by way of shell_options, which every thread sees.
    job, error := launch(p, false);
    if error return false;
    result, wait_error := wait_unreported(*job);
    free_result(*result);
    return !wait_error;
}
succeeds :: (c: Shell_Command) -> bool { c2 := c; c2.check = true; return succeeds(to_pipeline(c2)); }

// A running command or pipeline, from [start]. End it with [wait], or with [close], which kills it first.
Shell_Job :: struct {
    state: *Job_State;
}

// Starts it in the background and returns at once. With `capture_output` its standard output is kept for [wait].
//
// `error` says when nothing could be started. If only some stages of a pipeline could, [wait] reports the rest. A
// `timeout_ms` is acted on by [wait] and by [is_running], whichever looks first once it has passed: nothing watches a job
// that no one asks about.
start :: (p: Shell_Pipeline, capture_output := false) -> Shell_Job, error: string {
    job, error := launch(p, capture_output, background = true);
    if error return .{}, report(error);
    // With nothing running, there's no job to have. In a pipeline that did start in part, [wait] says what didn't.
    state := job.state;
    nothing_started := state.processes.count == state.stage_count;
    for state.processes if !it.start_error nothing_started = false;
    if nothing_started {
        result, wait_error := wait(*job);
        free_result(*result);
        return .{}, wait_error;
    }
    return job, "";
} @Opens
start :: (c: Shell_Command, capture_output := false) -> Shell_Job, error: string { j, e := start(to_pipeline(c), capture_output); return j, e; } @Opens

// Whether any of its processes or filters is still going.
is_running :: (job: *Shell_Job) -> bool {
    take_lock(*jobs_lock);
    defer give_lock(*jobs_lock);
    s := job.state;
    if !s || s.process != os_this_process() return false;
    if s.waited_for return true;      // another thread is in [wait], and sees to the rest
    check_deadline(s);
    // What escaped the kill can hold a pipe open, as in [wait].
    if s.timed_out && elapsed_ms(s) >= s.timed_out_at + KILL_GRACE_MS for s.pumps {
        it.stop = true;
        if !thread_is_done(*it.thread, 0) os_interrupt_io(*it.thread);
    }
    return still_going(s);
}

// Asks the job to stop: its processes and everything they started, unless that was started in a process group or
// session of its own (`setsid`, a daemon), or the job's commands are `foreground`.
// On Linux and macOS that's SIGTERM to the job's process group (with `force`, SIGKILL). On Windows every process of
// its job object is terminated either way, since Windows has no request to stop.
//
// A job from [start], or anything with a `timeout_ms`, runs in a process group of its own so this can reach all of it.
// "Killing and timeouts" in the README has what follows from that: signals, and the terminal.
//
// Any thread may call it, also while another is in [wait] with the same `job` (not a copy of it).
kill :: (job: *Shell_Job, force := false) {
    take_lock(*jobs_lock);
    defer give_lock(*jobs_lock);
    s := job.state;
    if !s || s.process != os_this_process() return;
    s.killed = true;
    stop_processes(s, force);
}

// Waits for the job to end and releases it; then reports as [run] does. Safe on a zero or finished job.
//
// That means the end of its processes and of the pipes it reads. Captured output and `stderr = CAPTURE` are read to
// their end, so a daemon left behind holding one (`sh -c "server &"`) holds this up until it ends, as `$(server &)` does
// in a shell and `subprocess.run(capture_output=True)` does in Python. `timeout_ms` is the bound, and otherwise leave
// the daemon's output uncaptured. Text given with [from_text] is waited for as well, until it has been read or nobody can read it any more. Other
// handles aren't waited for.
//
// One thread at a time. Another can [kill] the job meanwhile.
wait :: (job: *Shell_Job) -> Shell_Result, error: string {
    result, error := wait_unreported(job);
    return result, report(error);
}

#scope_module

wait_unreported :: (job: *Shell_Job) -> Shell_Result, error: string {
    take_lock(*jobs_lock);
    s := job.state;
    taken := s && s.waited_for;
    foreign := s && s.process != os_this_process();
    if foreign job.state = null;        // its threads are only in the other process, so there's nothing to wait for or to free
    else if s s.waited_for = true;
    give_lock(*jobs_lock);
    if !s return .{}, "";
    if foreign return .{status = .UNKNOWN}, "this job belongs to the process that this one was forked from";
    if taken return .{status = .UNKNOWN}, "another thread is waiting for this job already";
    push_allocator(s.allocator);

    // Every process is left unreaped until the end, so the number naming its group can't be given to another process
    // while anything here may still signal that group.
    if !s.grouped && s.timeout_ms < 0 && !s.has_openings {
        for *s.processes if !it.finished process_state(s, it, -1, false);
    } else {
        // Blocking would do, but for what only a look can see: a timeout, this program's Ctrl-C, a stopped process,
        // which may be any stage.
        nap: s32 = 1;
        needs_killing := false;
        while true {
            running := false;
            for *s.processes if !it.finished && !it.ended {
                state := look_at(s, it, s.grouped);
                if state == .ENDED { it.ended = true; continue; }
                running = true;
                if state == .NEEDS_TERMINAL && !it.needed_terminal {
                    it.needed_terminal = true;
                    needs_killing = true;
                }
            }
            if !running break;
            // After looking at them all: the system stops a whole group for what one process did to the terminal.
            if needs_killing {
                needs_killing = false;
                stop_processes(s, true);
            }
            pass_on_interrupt(s);
            check_deadline(s);
            sleep_milliseconds(nap);
            if nap < PROCESS_LOOK_MS nap += 1;
        }
    }

    join_pumps(s);
    take_lock(*jobs_lock);
    job.state = null;       // a kill on another thread finds nothing from here on
    give_lock(*jobs_lock);
    os_group_close(*s.group);
    // Only now can a number be reused: nothing can signal the group any more, the forwarding handler included.
    assert(os_group_is_closed(*s.group), "a group has to be forgotten before its processes are collected");
    for *s.processes if !it.finished {
        it.wait = os_wait(*it.process, -1);
        it.finished = true;
    }

    // What the timeout ended. A process that got to its own end after all, between being looked at and being killed, wasn't.
    // (On Windows a killed process has an exit code like any other.)
    timed_out := s.drain_timed_out;
    for *s.processes if it.timed_out {
        if OS != .WINDOWS && it.wait.exited && !it.start_error it.timed_out = false;
        else timed_out = true;
    }

    result: Shell_Result;
    stages := NewArray(s.stage_count, Shell_Stage_Result,, temp);
    // The system stops a whole group for what one process did to the terminal, not all in the same instant, and which one
    // did it can't be told. So whatever was killed for that is reported as that.
    needed_terminal := false;
    for s.processes if it.needed_terminal needed_terminal = true;
    for *s.processes {
        r := *stages[it.stage];
        r.command = it.display;
        if it.start_error {
            // One that was waiting for a named pipe when its time was up says so.
            r.status = ifx it.timed_out then .TIMED_OUT else .NOT_STARTED;
            r.error = copy_string(it.start_error,, temp);
        } else if it.wait.lost && !it.timed_out {
            r.status = .UNKNOWN;
            r.error = "it ended, and something else in this program had collected it (waitpid for any child, or SIGCHLD ignored), so how isn't known";
        } else if needed_terminal && !it.wait.exited {
            r.status = .NEEDS_TERMINAL;
        } else if it.timed_out {
            r.status = .TIMED_OUT;
        } else if it.wait.exited {
            r.status = .EXITED;
            r.exit_code = it.wait.exit_code;
        } else {
            r.status = .SIGNALED;
            r.signal = it.wait.signal;
        }
        if it.tail r.stderr_tail = copy_string(tail_text(it.tail),, temp);
    }
    for s.pumps if it.kind == .FILTER {
        r := *stages[it.stage];
        r.command = it.filter.name;
        if it.error r.error = copy_string(it.error,, temp);
        if it.held_up {
            r.status = .TIMED_OUT;
            if !r.error r.error = "it hadn't finished, being busy or with someone holding a pipe open that it reads or writes";
        } else {
            r.status = .EXITED;
            r.exit_code = ifx it.error then 1 else 0;
        }
    }
    // Moving a stage's data failed on this program's side: the stage may have done well, but what came of it is cut short.
    for s.pumps if it.kind != .FILTER && it.error {
        r := *stages[it.stage];
        if !r.error r.error = copy_string(it.error,, temp);
    }
    if s.collector result.output = builder_to_string(*s.collector.builder);
    stderr_builder: String_Builder;
    any_stderr := false;
    for s.processes if it.tail {
        any_stderr = true;
        append(*stderr_builder, builder_to_string(*it.tail.builder,, temp));
    }
    if any_stderr result.stderr = builder_to_string(*stderr_builder);
    else free_buffers(*stderr_builder);

    // pipefail: the last failing stage decides.
    // With nothing failing, the last stage's own ending (an unchecked exit code, say) is the answer.
    if stages {
        last := stages[stages.count - 1];
        result.status = last.status;
        result.exit_code = ifx last.status == .EXITED then last.exit_code else 0;
        result.signal = last.signal;
    }
    #if OS == .WINDOWS {
        // Windows has no SIGPIPE, so a writer whose reader went away picks its own exit code. A Jai stage that stopped
        // before the end of its input is known to have left, so what comes before it is held to the rule SIGPIPE gives
        // on Unix. See "Differences between platforms" in the README.
        reader_left := NewArray(s.stage_count + 1, bool,, temp);
        for < stage: 0..s.stage_count-1 {
            for s.pumps if it.kind == .FILTER && it.stage == stage && it.stopped_early reader_left[stage] = true;
            for s.processes if it.stage == stage && reader_left[stage + 1] && stages[stage].status == .EXITED reader_left[stage] = true;
        }
    }
    failures: [..] string;
    failures.allocator = temp;
    for r, i: stages {
        ok := false;
        check := true;
        ok_codes: [] int;
        for p: s.processes if p.stage == i { check = p.check; ok_codes = p.ok_codes; }
        if r.status == .EXITED && (r.exit_code == 0 || (ok_codes && is_ok_code(ok_codes, r.exit_code))) ok = true;
        if r.status == .EXITED && !check && !r.error ok = true;
        if r.status == .SIGNALED && r.signal == SIGPIPE_NUMBER && i < stages.count - 1 ok = true;
        #if OS == .WINDOWS { if r.status == .EXITED && reader_left[i + 1] ok = true; }
        if r.error && r.status != .NOT_STARTED ok = false;
        if ok continue;
        result.status = r.status;
        result.exit_code = ifx r.error && r.exit_code == 0 then 1 else r.exit_code;
        result.signal = r.signal;
        array_add(*failures, describe_failure(r, i, stages.count, s.timeout_ms));
    }
    if timed_out && !needed_terminal {
        // Whatever the last stage did: the timeout is how this ended.
        result.status = .TIMED_OUT;
        result.exit_code = -1;
        result.signal = 0;
        told := false;
        for stages if it.status == .TIMED_OUT told = true;
        // All of it had ended, and only a thread that moves data was held up.
        if !told for s.pumps if it.held_up {
            array_add(*failures, tprint("timed out after % ms: `%` had ended, but something it started held a pipe open", s.timeout_ms, stages[it.stage].command));
            break;
        }
    }
    result.stages = stages;

    for s.pumps { if it.error free(it.error); free_buffers(*it.builder); if it.kind == .FILTER free_opening(it.opening); free(it); }
    for s.processes { free(it.display); free(it.start_error); array_free(it.ok_codes); free_opening(it.opening); }
    if s.has_openings destroy(*s.lock);
    array_free(s.processes);
    array_free(s.pumps);
    free(s);

    if !failures return result, "";
    return result, join(..failures, "; ",, temp);
}

jobs_lock: s32;     // for the `state` of every Shell_Job, and what [kill] does with it

#scope_export

// Waits for every job, in order, and returns the first error, if any.
wait_all :: (jobs: [] Shell_Job) -> error: string {
    first := "";
    for *jobs {
        result, error := wait(it);
        free_result(*result);
        if error && !first first = error;
    }
    return first;
}

// Kills the job if it's still running, waits for it and releases it. Safe twice. If another thread is in [wait], that one releases it.
close :: (job: *Shell_Job) {
    kill(job, true);
    result, error := wait_unreported(job);
    free_result(*result);
}

// How a command line reads in a shell, with single quotes where needed, in temporary storage.
//
// ```jai
// assert(command_text(cmd("echo", "a b", "it's", "-n")) == "echo 'a b' 'it'\\''s' -n");
// ```
command_text :: (c: Shell_Command) -> string {
    builder: String_Builder;
    builder.allocator = temp;
    for c.argv {
        if it_index > 0 append(*builder, " ");
        append_shell_quoted(*builder, it);
    }
    return builder_to_string(*builder,, temp);
}

#scope_module

SIGPIPE_NUMBER :: 13;
TAIL_BYTES :: 2048;
KILL_GRACE_MS :: 1000;   // how long pipes may stay open after a kill, held by something that escaped it
OPENING_LOOK_MS :: 5;    // how often a named pipe is looked at for someone at its other end
PROCESS_LOOK_MS :: 10;   // how often [wait] looks when it has more than the end of a process to watch for

Pump_Kind :: enum u8 { FEED; COLLECT; TEE_TAIL; FILTER; OPENER; }   // OPENER: starts a program once its named pipes have someone at the other end

Pump :: struct {
    thread: Thread;
    kind: Pump_Kind;
    stage: int;
    input: Fd = INVALID_FD;
    input_owned: bool;
    output: Fd = INVALID_FD;
    output_owned: bool;
    text: string;
    filter: Shell_Filter;
    opening: *Opening;    // what an OPENER starts, or what a FILTER waits for before it begins
    job: *Job_State;
    builder: String_Builder;
    tail: [TAIL_BYTES] u8;
    tail_total: int;
    error: string;   // from the job's allocator
    allocator: Allocator;
    called_off: bool;     // the launch failed after the thread was made, and a thread has to run to be released
    has_thread: bool;
    reads: int;           // how many reads gave something, and what [reads_the_rest] last saw of that
    reads_seen, reads_seen_at: int;
    stop: bool;           // set by [join_pumps]: give up on the pipes
    held_up: bool;        // what the timeout ended the job for: see [check_deadline]
    stopped_early: bool;  // a filter that returned before the end of its input
}

Process_Entry :: struct {
    process: Os_Process;
    stage: int;
    display: string;
    check: bool;
    ok_codes: [..] int;
    start_error: string;   // this and `ok_codes` from the job's allocator
    opening: *Opening;     // it wasn't started with the others: an OPENER sets `process` or `start_error`, under the job's lock
    finished: bool;        // collected, or never started
    ended: bool;           // seen to have ended, not yet collected
    timed_out: bool;       // still running when the time was up
    needed_terminal: bool;
    wait: Os_Wait;
    tail: *Pump;
}

Job_State :: struct {
    processes: [..] Process_Entry;
    pumps: [..] *Pump;
    collector: *Pump;
    stage_count: int;
    timeout_ms := -1;
    start_time: Apollo_Time;
    allocator: Allocator;
    group: Os_Group;
    grouped: bool;
    background: bool;        // from [start]: another thread can kill it
    process: s32;            // whose job it is: not that of a process forked from it
    waited_for: bool;        // a thread is in [wait]
    killed: bool;
    timed_out: bool;         // the time was up and something was still going: it was told to stop
    timed_out_at: int;       // in ms from the start
    drain_timed_out: bool;   // no process was, only a Jai stage or what moves data

    // For programs that wait for a named pipe, and are started by a thread of their own. The lock is for `opening`s and starting.
    has_openings: bool;
    lock: Mutex;
    no_more_starts: bool;    // it was killed, or its time was up
    interrupt_was_set: bool;   // Extensions/Io's flag, as it was when this job started or last passed it on
}

// With `catch_interrupts` from Extensions/Io, this program's handler takes Ctrl-C instead of passing it on, and it
// doesn't reach a group of its own from the terminal either. So while waiting, that's seen here, and sent on.
pass_on_interrupt :: (s: *Job_State) {
    if !s.grouped return;
    now_set := program_was_interrupted();
    if now_set && !s.interrupt_was_set {
        if s.has_openings { lock(*s.lock); s.no_more_starts = true; unlock(*s.lock); }
        os_group_interrupt(*s.group);
    }
    s.interrupt_was_set = now_set;
}

elapsed_ms :: (s: *Job_State) -> int { return to_milliseconds(current_time_monotonic() - s.start_time); }

// How a process is getting on. One that hasn't been started yet, for want of someone at the other end of a named pipe, is running.
look_at :: (s: *Job_State, p: *Process_Entry, watch_stops: bool) -> Os_End {
    if p.opening {
        lock(*s.lock);
        waiting := p.opening.waiting;
        unlock(*s.lock);
        if waiting return .RUNNING;
    }
    return process_state(s, p, 0, watch_stops);
}

// If it turns out that somebody else has collected the process, its number can be anyone's from then on.
process_state :: (s: *Job_State, p: *Process_Entry, timeout_ms: int, watch_stops: bool) -> Os_End {
    state := os_wait_end(*p.process, timeout_ms, watch_stops);
    if s.has_openings lock(*s.lock);       // one may be being started, in this group
    os_group_look_for_loss(*s.group, p.process);
    if s.has_openings unlock(*s.lock);
    return state;
}

// Whether any process or thread of the job hasn't ended.
still_going :: (s: *Job_State) -> bool {
    // Not reaped here: on Linux and macOS a process waiting to be reaped keeps its group's number from being reused,
    // so [kill] can't reach a stranger however long this job is kept.
    for *s.processes if !it.finished && !it.ended {
        if look_at(s, it, false) != .ENDED return true;
        it.ended = true;
    }
    for s.pumps if !thread_is_done(*it.thread, 0) return true;
    return false;
}

// Once the time is up, stops what's still going, if anything is: a job that had ended by itself didn't time out, however late
// anyone looks.
check_deadline :: (s: *Job_State) {
    if s.timeout_ms < 0 || s.timed_out return;
    now := elapsed_ms(s);
    if now < s.timeout_ms return;
    for *s.processes if !it.finished && !it.ended && look_at(s, it, false) != .ENDED { it.timed_out = true; s.timed_out = true; }
    if !s.timed_out {
        // A thread that has only to read the last of what's there, or to see that nobody reads on, is this program being slow.
        for s.pumps if !thread_is_done(*it.thread, 0) && !only_catching_up(it, now - s.timeout_ms) { it.held_up = true; s.drain_timed_out = true; }
        if !s.drain_timed_out return;
        s.timed_out = true;
    }
    s.timed_out_at = now;
    stop_processes(s, true);
}

only_catching_up :: (p: *Pump, late_ms: int) -> bool {
    if p.kind == {
        case .COLLECT; #through;
        case .TEE_TAIL; return reads_the_rest(p, late_ms) || thread_is_done(*p.thread, 0);
        case .FEED;     return os_nobody_reads(p.output) || thread_is_done(*p.thread, 0);
        case .OPENER;   return true;    // the process it starts is what counts, and has been looked at
    }
    return false;
}

// Whether nobody writes to the pipe that this thread reads, so that it only has what's left there to read.
reads_the_rest :: (p: *Pump, late_ms: int) -> bool {
    #if OS == .WINDOWS {
        // Asking the pipe would wait for a read that's under way on it, which is for as long as there's a writer with nothing to say. But
        // what's left is read without a pause, and soon: a pipe holds little.
        if p.reads != p.reads_seen { p.reads_seen = p.reads; p.reads_seen_at = late_ms; }
        return late_ms < 200 && late_ms - p.reads_seen_at < 50;
    } else return os_nobody_writes(p.input);
}

stop_processes :: (s: *Job_State, force: bool) {
    if s.has_openings {
        // What hasn't been started won't be, and what has is there to be killed.
        lock(*s.lock);
        s.no_more_starts = true;
        unlock(*s.lock);
    }
    if s.grouped && os_group_kill(*s.group, force) return;
    for *s.processes if !it.finished os_kill(*it.process, force);
}

// Waits for the threads moving data. Their pipes end when every process holding the other end has, which may be never:
// a descendant that left the job's process group can keep one open. So a timeout also bounds this, and after a kill
// only KILL_GRACE_MS more is given before the threads stop reading. A filter stuck in the caller's own procedure can't
// be stopped from here and is waited for.
join_pumps :: (s: *Job_State) {
    give_up_at := -1;
    if s.timed_out || s.killed give_up_at = elapsed_ms(s) + KILL_GRACE_MS;
    for pump: s.pumps {
        while true {
            now := elapsed_ms(s);
            if give_up_at < 0 && s.killed give_up_at = now + KILL_GRACE_MS;      // by another thread, meanwhile
            wait_ms := -1;
            if give_up_at >= 0 wait_ms = max(0, give_up_at - now);
            else if s.timeout_ms >= 0 wait_ms = ifx now < s.timeout_ms then s.timeout_ms - now else PROCESS_LOOK_MS;
            if s.grouped || s.background wait_ms = ifx wait_ms < 0 then PROCESS_LOOK_MS else min(wait_ms, PROCESS_LOOK_MS);
            if thread_is_done(*pump.thread, cast(s32) min(wait_ms, 1_000_000_000)) break;
            pass_on_interrupt(s);
            if give_up_at < 0 {
                check_deadline(s);
                if s.timed_out give_up_at = s.timed_out_at + KILL_GRACE_MS;
                continue;
            }
            if elapsed_ms(s) < give_up_at continue;
            for s.pumps it.stop = true;
            while !thread_is_done(*pump.thread, 20) os_interrupt_io(*pump.thread);
            break;
        }
    }
    for s.pumps thread_deinit(*it.thread);
}

is_ok_code :: (codes: [] int, code: int) -> bool {
    for codes if it == code return true;
    return false;
}

// An error line, after `set -e` has had its say.
report :: (error: string) -> string {
    if error && shell_options.exit_on_error {
        write_error_line(tprint("shell: %", error));
        exit(1);
    }
    return error;
}

write_error_line :: (text: string) {
    line := tprint("%\n", text);
    os_write_all(os_stderr(), line.data, line.count);
}

// A Windows exception ending a process leaves its NTSTATUS as the exit code, as 0xC0000005 for an access violation.
is_windows_crash :: (code: int) -> bool {
    #if OS == .WINDOWS return code >= 0xC000_0000 && code <= 0xFFFF_FFFF;
    else return false;
}

describe_failure :: (r: Shell_Stage_Result, index: int, count: int, timeout_ms: int) -> string {
    where := ifx count > 1 then tprint(" (stage % of %)", index + 1, count) else "";
    what: string;
    if r.status == {
        case .NOT_STARTED; #through;
        case .UNKNOWN; return tprint("`%`%: %", r.command, where, r.error);
        case .TIMED_OUT; what = ifx r.error then tprint("timed out after % ms: %", timeout_ms, r.error) else tprint("timed out after % ms and was killed", timeout_ms);
        case .NEEDS_TERMINAL; what = "was stopped by the system for using the terminal, which a process group of its own can't, and was killed: give it another stdin, or set `foreground`";
        case .SIGNALED; what = tprint("was killed by signal %", r.signal);
        case;
            if r.error what = tprint("failed: %", r.error);
            else if is_windows_crash(r.exit_code) what = tprint("crashed with status 0x%", formatInt(r.exit_code, base = 16));
            else what = tprint("exited with code %", r.exit_code);
    }
    tail := trim(r.stderr_tail);
    if tail {
        // The last three lines are usually the message.
        lines_seen := 0;
        start := tail.count;
        while start > 0 {
            if tail[start-1] == #char "\n" { lines_seen += 1; if lines_seen == 3 break; }
            start -= 1;
        }
        tail = slice(tail, start, tail.count - start);
        return tprint("`%`% %: %", r.command, where, what, replace(tail, "\n", " | ",, temp));
    }
    return tprint("`%`% %", r.command, where, what);
}

tail_text :: (p: *Pump) -> string {
    if p.tail_total <= TAIL_BYTES return string.{p.tail_total, p.tail.data};
    start := p.tail_total % TAIL_BYTES;
    builder: String_Builder;
    builder.allocator = temp;
    append(*builder, p.tail.data + start, TAIL_BYTES - start);
    append(*builder, p.tail.data, start);
    text := builder_to_string(*builder,, temp);
    newline := find_index_from_left(text, #char "\n");
    if newline >= 0 text = slice(text, newline + 1, text.count - newline - 1);
    return text;
}

append_shell_quoted :: (builder: *String_Builder, s: string) {
    plain := s.count > 0;
    for c: cast([] u8) s {
        if !(is_alnum(c) || c == #char "_" || c == #char "-" || c == #char "." || c == #char "/" || c == #char "=" || c == #char ":" || c == #char "," || c == #char "+" || c == #char "@" || c == #char "%" || c >= 0x80) plain = false;
    }
    if plain { append(builder, s); return; }
    append(builder, "'");
    append(builder, replace(s, "'", "'\\''",, temp));
    append(builder, "'");
}

pump_proc :: (thread: *Thread) -> s64 {
    p := cast(*Pump) thread.data;
    if p.called_off return 0;
    os_block_sigpipe_on_this_thread();
    push_allocator(p.allocator);
    buffer: [65536] u8;
    if p.kind == {
        case .FEED;
            written, error := os_write_all_stoppable(p.output, p.text.data, p.text.count, *p.stop);
            if written == .FAILED p.error = sprint("writing its input failed: %", error);
        case .OPENER;
            open_and_start(p);
        case .COLLECT; #through;
        case .TEE_TAIL;
            while true {
                n, error := os_read_stoppable(p.input, buffer.data, buffer.count, *p.stop);
                if error p.error = sprint("reading its % failed: %", ifx p.kind == .COLLECT then "output" else "stderr", error);
                if n <= 0 break;
                p.reads += 1;
                append(*p.builder, buffer.data, n);
                if p.kind == .COLLECT continue;
                for 0..n-1 p.tail[(p.tail_total + it) % TAIL_BYTES] = buffer[it];
                p.tail_total += n;
            }
        case .FILTER;
            if p.opening {
                came, opening_error := wait_for_others(p.job, p.opening);
                if !came {
                    p.error = copy_string(ifx opening_error then opening_error else waited_for(p.opening));
                    close_opening(p.opening);
                    if p.input_owned os_close(*p.input);
                    if p.output_owned os_close(*p.output);
                    return 0;
                }
                if p.opening.ends.input.waits_for {
                    p.input, p.input_owned = p.opening.ends.input.fd, true;
                    p.opening.ends.input.fd = INVALID_FD; p.opening.ends.input.owned = false;
                }
                if p.opening.ends.output.waits_for {
                    p.output, p.output_owned = p.opening.ends.output.fd, true;
                    p.opening.ends.output.fd = INVALID_FD; p.opening.ends.output.owned = false;
                    os_no_sigpipe(p.output);
                    os_prepare_stoppable_write(p.output);
                }
            }
            reader := Shell_Reader.{fd = p.input, stop = *p.stop};
            writer := Shell_Writer.{fd = p.output, stop = *p.stop};
            error := p.filter.proc(*reader, *writer, *p.filter);
            if error p.error = copy_string(error);
            flush(*writer);
            p.stopped_early = !reader.eof;
            // A reader that went away (`... | head -1`) is no failure, so `writer.error` isn't set for that.
            if !p.error && writer.error p.error = sprint("can't write: %", writer.error);
            if !p.error && reader.error p.error = sprint("can't read: %", reader.error);
            free(reader.error);
            free(writer.error);
            array_free(reader.data);
            array_free(writer.buffer);
            // What's left of its input isn't drained: stopping early is like a program exiting before the end of its input.
    }
    if p.input_owned os_close(*p.input);
    if p.output_owned os_close(*p.output);
    return 0;
}

new_pump :: (s: *Job_State, kind: Pump_Kind, stage: int) -> *Pump {
    p := New(Pump);
    p.kind = kind;
    p.stage = stage;
    p.allocator = s.allocator;
    p.builder.allocator = s.allocator;
    array_add(*s.pumps, p);
    return p;
}

End :: struct {
    fd: Fd = INVALID_FD;
    owned: bool;
    waits_for: End_Waits;    // it's a named pipe, with nobody at its other end yet
    path: string;            // for READER and for messages
}

End_Waits :: enum u8 {
    NOTHING :: 0;
    WRITER;     // `fd` is open, and reading it would give the end of the data at once
    READER;     // it can't be opened before
}

close_end :: (e: *End) {
    if e.owned os_close(*e.fd);
    e.* = .{};
}

// A shell opens a command's files before it starts it, and opening a named pipe waits there until someone has the other end.
// So the command is only started then. This is the same, without holding up the launch: the rest starts, perhaps the very stage
// that's waited for, and a thread looks for the others and starts this one, with the named pipe itself. Nothing is read or written on its behalf.
Opening :: struct {
    waiting := true;         // under the job's lock, for a process
    entry: int;              // in the job's processes
    ends: Stage_Ends;        // its strings, and the rest's, are copies from the job's allocator
    argv: [..] string;
    directory: string;
    script: bool;
    missing: *End;           // one of them that nobody was at the other end of, when last looked at
    probe: [2] Fd = Fd.[INVALID_FD, INVALID_FD];   // for os_has_writer
}

// This program's own standard handle, or the null device if it was started without one.
own_handle :: (fd: Fd, for_writing: bool) -> End, error: string {
    if os_is_open(fd) return .{fd = fd, owned = false}, "";
    null_fd, error := os_open_null(for_writing);
    return .{fd = null_fd, owned = null_fd != INVALID_FD}, error;
}

// A redirection's end. `fatal` is for what isn't the redirection's own fault: no more descriptors for a pipe, say.
open_redirect_in :: (r: Shell_Redirect, s: *Job_State, stage: int) -> End, error: string, fatal: bool {
    fd: Fd = INVALID_FD;
    error: string;
    if r.kind == {
        case .DEFAULT; #through;
        case .INHERIT;
            end: End;
            end, error = own_handle(os_stdin(), false);
            return end, error, true;
        case .NULL;
            fd, error = os_open_null(false);
            return .{fd = fd, owned = fd != INVALID_FD}, error, true;
        case .READ_FILE;
            named_pipe: bool;
            fd, error, named_pipe = os_open_read(r.value);
            end := End.{fd = fd, owned = fd != INVALID_FD};
            if named_pipe { end.waits_for = .WRITER; end.path = r.value; }
            return end, error, false;
        case .TEXT;
            write_end: Fd;
            fd, write_end, error = os_pipe();
            if error return .{}, error, true;
            feeder := new_pump(s, .FEED, stage);
            os_no_sigpipe(write_end);
            os_prepare_stoppable_write(write_end);
            feeder.output = write_end;
            feeder.output_owned = true;
            feeder.text = r.value;
            return .{fd = fd, owned = true}, "", false;
    }
    return .{}, tprint("% can't be used for standard input", r.kind), false;
}

open_redirect_out :: (r: Shell_Redirect, is_stderr: bool) -> End, error: string, fatal: bool {
    fd: Fd = INVALID_FD;
    error: string;
    if r.kind == {
        case .DEFAULT; #through;
        case .INHERIT;
            end: End;
            end, error = own_handle(ifx is_stderr then os_stderr() else os_stdout(), true);
            return end, error, true;
        case .NULL;
            fd, error = os_open_null(true);
            return .{fd = fd, owned = fd != INVALID_FD}, error, true;
        case .WRITE_FILE; #through;
        case .APPEND_FILE;
            nobody_reads: bool;
            fd, error, nobody_reads = os_open_write(r.value, r.kind == .APPEND_FILE);
            end := End.{fd = fd, owned = fd != INVALID_FD};
            if nobody_reads { end.waits_for = .READER; end.path = r.value; }
            return end, error, false;
    }
    return .{}, tprint("% can't be used for standard %", r.kind, ifx is_stderr then "error" else "output"), false;
}

// What's wrong with a stage before anything is tried, or "". A NUL would end the text there for the system: the program
// would get an argument cut short, or be another file than the one that was looked at.
check_stage :: (stage: Shell_Stage) -> string {
    has_nul :: (s: string) -> bool { for cast([] u8) s if it == 0 return true; return false; }
    if stage.is_filter return ifx stage.filter.proc then "" else "a filter with no procedure";
    c := stage.command;
    if !c.argv return "a command with no program";
    for c.argv if has_nul(it) return tprint("`%`: % holds a NUL byte, which no program can be given", printable(command_text(c)), ifx it_index then tprint("argument %", it_index) else "the program's name");
    for c.env {
        if has_nul(it.name) || has_nul(it.value) return tprint("`%`: the environment variable % holds a NUL byte", command_text(c), printable(it.name));
        if !it.name || contains(it.name, "=") return tprint("`%`: \"%\" can't be the name of an environment variable", command_text(c), it.name);
    }
    if has_nul(c.dir) return tprint("`%`: the folder's name holds a NUL byte", command_text(c));
    for Shell_Redirect.[c.stdin, c.stdout, c.stderr] if it.kind != .TEXT && has_nul(it.value) return tprint("`%`: a redirection's path holds a NUL byte", command_text(c));
    return "";
}

// Where text becomes UTF-16 (Windows), what isn't UTF-8 would be replaced by something else.
not_utf8 :: (stage: Shell_Stage) -> string {
    if stage.is_filter return "";
    c := stage.command;
    for c.argv if !is_utf8(it) return tprint("`%`: % isn't valid UTF-8, so Windows can't be given it", command_text(c), ifx it_index then tprint("argument %", it_index) else "the program's name");
    for c.env if !is_utf8(it.name) || !is_utf8(it.value) return tprint("`%`: the environment variable % isn't valid UTF-8, so Windows can't be given it", command_text(c), it.name);
    if !is_utf8(c.dir) return tprint("`%`: the folder's name isn't valid UTF-8", command_text(c));
    for Shell_Redirect.[c.stdin, c.stdout, c.stderr] if it.kind != .TEXT && !is_utf8(it.value) return tprint("`%`: a redirection's path isn't valid UTF-8", command_text(c));
    return "";
}

is_utf8 :: (s: string) -> bool {
    i := 0;
    while i < s.count {
        c := s[i];
        more := 0;
        // What the second byte can be: no longer form than needed, no half of a pair, nothing past U+10FFFF.
        least: u8 = 0x80;
        most: u8 = 0xBF;
        if c < 0x80 { i += 1; continue; }
        else if c >= 0xC2 && c <= 0xDF more = 1;
        else if c >= 0xE0 && c <= 0xEF { more = 2; if c == 0xE0 least = 0xA0; if c == 0xED most = 0x9F; }
        else if c >= 0xF0 && c <= 0xF4 { more = 3; if c == 0xF0 least = 0x90; if c == 0xF4 most = 0x8F; }
        else return false;
        if i + more >= s.count return false;
        if s[i + 1] < least || s[i + 1] > most return false;
        for 2..more if (s[i + it] & 0xC0) != 0x80 return false;
        i += more + 1;
    }
    return true;
}

// How long valid UTF-8 is in UTF-16, which is what Windows counts.
utf16_units :: (s: string) -> int {
    n := 0;
    for c: cast([] u8) s { if (c & 0xC0) != 0x80 n += 1; if c >= 0xF0 n += 1; }
    return n;
}

printable :: (s: string) -> string { return replace(s, "\0", "\\0",, temp); }

// A stage's three ends, until they've been given to its process or its thread.
Stage_Ends :: struct {
    input, output, err: End;
    err_is_output: bool;     // 2>&1
    output_is_err: bool;     // 1>&2
    tail: *Pump;             // reads its stderr
    error: string;           // why this stage can't start, though the others can

    program: string;         // what it runs, found before anything starts
    environment: [] string;
    use_environment: bool;
}

waits :: (e: Stage_Ends) -> bool { return e.input.waits_for || e.output.waits_for || e.err.waits_for; }

// Finds the program and what it needs to start, or says what's wrong.
prepare :: (c: Shell_Command, e: *Stage_Ends) -> error: string {
    error: string;
    e.program, error = resolve_program(c);
    if error return error;
    if c.dir {
        is_dir, found := is_directory(c.dir);
        if !found || !is_dir return tprint("the folder % doesn't exist", c.dir);
    }
    e.use_environment = c.env.count > 0 || c.clear_env;
    if e.use_environment e.environment, error = child_environment(c);
    return error;
}

start_process :: (s: *Job_State, e: *Stage_Ends, argv: [] string, directory: string, script: bool) -> Os_Process, error: string {
    output := ifx e.output_is_err then e.err.fd else e.output.fd;
    err := ifx e.err_is_output then e.output.fd else e.err.fd;
    process, error := os_spawn(e.program, argv, e.environment, e.use_environment, directory, e.input.fd, output, err, script, ifx s.grouped then *s.group else null);
    if error return process, tprint("can't start %: %", e.program, error);
    return process, "";
}

// For a stage some of whose ends wait. `c` is null for a Jai stage.
make_opening :: (s: *Job_State, e: *Stage_Ends, c: *Shell_Command) -> *Opening, error: string {
    o := New(Opening);
    o.ends = e.*;
    e.input, e.output, e.err = .{}, .{}, .{};
    o.ends.input.path = copy_string(o.ends.input.path);
    o.ends.output.path = copy_string(o.ends.output.path);
    o.ends.err.path = copy_string(o.ends.err.path);
    if c {
        // Copies: the caller's are in temporary storage, and this can take as long as it likes.
        o.ends.program = copy_string(e.program);
        o.ends.environment = NewArray(e.environment.count, string);
        for e.environment o.ends.environment[it_index] = copy_string(it);
        for c.argv array_add(*o.argv, copy_string(it));
        o.directory = copy_string(c.dir);
        o.script = c.script;
    }
    if !s.has_openings { init(*s.lock); s.has_openings = true; }
    return o, os_open_probe(*o.probe);
}

close_opening :: (o: *Opening) {
    close_end_keeping_path(*o.ends.input);
    close_end_keeping_path(*o.ends.output);
    close_end_keeping_path(*o.ends.err);
    os_close(*o.probe[0]);
    os_close(*o.probe[1]);
}

close_end_keeping_path :: (e: *End) { if e.owned os_close(*e.fd); e.fd = INVALID_FD; e.owned = false; }

free_opening :: (o: *Opening) {
    if !o return;
    close_opening(o);
    free(o.ends.input.path);
    free(o.ends.output.path);
    free(o.ends.err.path);
    free(o.ends.program);
    for o.ends.environment free(it);
    array_free(o.ends.environment);
    for o.argv free(it);
    array_free(o.argv);
    free(o.directory);
    free(o);
}

// The whole life of an OPENER.
open_and_start :: (p: *Pump) {
    s, o := p.job, p.opening;
    came, error := wait_for_others(s, o);
    entry := *s.processes[o.entry];
    lock(*s.lock);
    if came && !s.no_more_starts {
        if o.ends.input.waits_for os_give_away(o.ends.input.fd);
        if o.ends.output.waits_for os_give_away(o.ends.output.fd);
        if o.ends.err.waits_for os_give_away(o.ends.err.fd);
        entry.process, error = start_process(s, *o.ends, o.argv, o.directory, o.script);
    } else if !error error = waited_for(o);
    if error entry.start_error = copy_string(error);
    o.waiting = false;
    unlock(*s.lock);
    close_opening(o);
}

waited_for :: (o: *Opening) -> string {
    end := o.missing;
    if !end for (*End).[*o.ends.err, *o.ends.output, *o.ends.input] if it.waits_for end = it;    // stopped before the first look
    return tprint("it was waiting for someone to % the named pipe %", ifx end.waits_for == .WRITER then "write to" else "read", end.path);
}

// Waits until every named pipe has someone at its other end: true, and all ends are open. False if the job has been stopped, or with an error.
wait_for_others :: (s: *Job_State, o: *Opening) -> came: bool, error: string {
    while true {
        lock(*s.lock);
        stopped := s.no_more_starts;
        unlock(*s.lock);
        if stopped return false, "";
        missing := false;
        ends := (*End).[*o.ends.input, *o.ends.output, *o.ends.err];
        for end: ends {
            if end.fd != INVALID_FD && end.waits_for != .WRITER continue;      // an ordinary one, or a writer's that's open by now
            if end.waits_for == .NOTHING continue;
            if end.waits_for == .WRITER {
                if !os_has_writer(end.fd, o.probe) { missing = true; o.missing = end; }
                continue;
            }
            nobody_reads: bool;
            error: string;
            end.fd, error, nobody_reads = os_open_for_reader(end.path);
            if error return false, error;
            if nobody_reads { missing = true; o.missing = end; }
            else end.owned = true;
        }
        if missing sleep_milliseconds(OPENING_LOOK_MS);
        else return true, "";
    }
    return false, "";
}

// Opens everything the stages need to talk to each other and to the outside, so that nothing has started if any of it
// fails. Text here, and the launch is off. (A stage whose own redirection can't be opened only stays out itself.)
connect :: (p: Shell_Pipeline, s: *Job_State, capture_stdout: bool, ends: [] Stage_Ends) -> error: string {
    n := p.stages.count;
    first, last := p.stages[0], p.stages[n-1];
    error: string;
    fatal: bool;

    in_redirect := p.stdin;
    if !first.is_filter && first.command.stdin.kind != .DEFAULT in_redirect = first.command.stdin;
    // A background group that reads the terminal is stopped by the system, so it gets nothing to read, as a shell gives
    // `command &` when job control is off.
    #if OS != .WINDOWS {
        if s.grouped && !first.is_filter && in_redirect.kind == .DEFAULT && os_is_tty(os_stdin()) in_redirect = NULL_DEVICE;
    }
    ends[0].input, error = open_redirect_in(in_redirect, s, 0);
    if error return tprint("`%`: %", ifx first.is_filter then first.filter.name else command_text(first.command), error);

    if last.is_filter || last.command.stdout.kind == .DEFAULT {
        if capture_stdout {
            read_end, write_end, pipe_error := os_pipe();
            if pipe_error return pipe_error;
            s.collector = new_pump(s, .COLLECT, n - 1);
            s.collector.input = read_end;
            s.collector.input_owned = true;
            ends[n-1].output = .{fd = write_end, owned = true};
        } else {
            ends[n-1].output, error = open_redirect_out(p.stdout, false);
            if error return error;
        }
    }
    for 0..n-2 {
        read_end, write_end, pipe_error := os_pipe();
        if pipe_error return pipe_error;
        ends[it].output = .{fd = write_end, owned = true};
        ends[it + 1].input = .{fd = read_end, owned = true};
    }

    for stage, i: p.stages {
        e := *ends[i];
        if stage.is_filter {
            f := new_pump(s, .FILTER, i);
            f.filter = stage.filter;
            if waits(e.*) {
                // The other end, if it isn't a named pipe, stays this pump's from the start.
                o_ends: Stage_Ends;
                if e.input.waits_for { o_ends.input = e.input; e.input = .{}; }
                if e.output.waits_for { o_ends.output = e.output; e.output = .{}; }
                f.job = s;
                f.opening, error = make_opening(s, *o_ends, null);
                if error return error;
            }
            f.input, f.input_owned = e.input.fd, e.input.owned;
            f.output, f.output_owned = e.output.fd, e.output.owned;
            if f.output_owned { os_no_sigpipe(f.output); os_prepare_stoppable_write(f.output); }
            e.input = .{};
            e.output = .{};
            continue;
        }
        c := stage.command;
        // A command's own redirections win over the pipe, as in a shell: `a > f | b` leaves `b` an empty input.
        if i > 0 && c.stdin.kind != .DEFAULT {
            close_end(*e.input);
            e.input, error, fatal = open_redirect_in(c.stdin, s, i);
            if error { if fatal return error; e.error = error; }
        }
        if c.stdout.kind != .DEFAULT && c.stdout.kind != .TO_STDERR {
            close_end(*e.output);
            e.output, error, fatal = open_redirect_out(c.stdout, false);
            if error { if fatal return error; if !e.error e.error = error; }
        }
        if c.stderr.kind == {
            case .CAPTURE;
                read_end, write_end, pipe_error := os_pipe();
                if pipe_error return pipe_error;
                e.tail = new_pump(s, .TEE_TAIL, i);
                e.tail.input = read_end;
                e.tail.input_owned = true;
                e.err = .{fd = write_end, owned = true};
            case .TO_STDOUT;
                if c.stdout.kind == .TO_STDERR && !e.error e.error = "stdout and stderr can't each go to the other";
                e.err_is_output = true;
            case;
                e.err, error, fatal = open_redirect_out(c.stderr, true);
                if error { if fatal return error; if !e.error e.error = error; }
        }
        if c.stdout.kind == .TO_STDERR {
            close_end(*e.output);
            e.output_is_err = true;
        }
    }

    // What's wrong with a command is known before it waits for anyone.
    for stage, i: p.stages if !stage.is_filter {
        e := *ends[i];
        c := stage.command;
        if !e.error e.error = prepare(c, e);
        if e.error || !waits(e.*) continue;
        opener := new_pump(s, .OPENER, i);
        opener.job = s;
        opener.opening, error = make_opening(s, e, *c);
        if error return error;
    }

    // Made now, as a thread can be refused too, and let go once the processes are there.
    for s.pumps {
        // No name: setting one can fail, with few descriptors left, and that's logged on this program's stdout.
        if !thread_init(*it.thread, pump_proc) return "can't make a thread";
        it.thread.data = it;
        it.has_thread = true;
    }
    return "";
}

launch :: (p: Shell_Pipeline, capture_stdout: bool, background := false) -> Shell_Job, error: string {
    if !p.stages return .{}, "an empty pipeline";
    for p.stages { error := check_stage(it); if error return .{}, error; }
    #if OS == .WINDOWS {
        for p.stages { error := not_utf8(it); if error return .{}, error; }
        for Shell_Redirect.[p.stdin, p.stdout] if it.kind != .TEXT && !is_utf8(it.value) return .{}, "a redirection's path isn't valid UTF-8";
    }
    for p.stages if !it.is_filter {
        problem := os_cannot_have_children();
        if problem return .{}, problem;
        break;
    }
    for Shell_Redirect.[p.stdin, p.stdout] if it.kind != .TEXT for c: cast([] u8) it.value if c == 0 return .{}, "a redirection's path holds a NUL byte";

    s := New(Job_State);
    s.allocator = context.allocator;
    s.processes.allocator = context.allocator;
    s.pumps.allocator = context.allocator;
    s.stage_count = p.stages.count;
    s.start_time = current_time_monotonic();
    s.background = background;
    s.process = os_this_process();
    s.timeout_ms = p.timeout_ms;
    for p.stages if !it.is_filter && it.command.timeout_ms >= 0 {
        if s.timeout_ms < 0 || it.command.timeout_ms < s.timeout_ms s.timeout_ms = it.command.timeout_ms;
    }

    // Something that can be killed gets a process group or job object of its own, so that a kill reaches all of it.
    // Anything else stays in this program's group, where Ctrl-C and the terminal reach it.
    if background || s.timeout_ms >= 0 {
        s.grouped = true;
        for p.stages if !it.is_filter && it.command.foreground s.grouped = false;
        if s.grouped {
            os_group_create(*s.group);
            s.interrupt_was_set = program_was_interrupted();
        }
    }

    ends := NewArray(p.stages.count, Stage_Ends,, temp);
    connect_error := connect(p, s, capture_stdout, ends);
    if connect_error {
        for *ends { close_end(*it.input); close_end(*it.output); close_end(*it.err); }
        abandon(s);
        return .{}, connect_error;
    }

    if shell_options.trace {
        parts: [..] string;
        parts.allocator = temp;
        for p.stages array_add(*parts, ifx it.is_filter then it.filter.name else command_text(it.command));
        write_error_line(tprint("+ %", join(..parts, " | ",, temp)));
    }

    for stage, i: p.stages {
        if stage.is_filter continue;
        c := stage.command;
        e := *ends[i];
        entry: Process_Entry;
        entry.stage = i;
        entry.display = copy_string(command_text(c));
        entry.check = c.check;
        for c.ok_exit_codes array_add(*entry.ok_codes, it);
        entry.tail = e.tail;

        opener: *Pump;
        for s.pumps if it.kind == .OPENER && it.stage == i opener = it;
        if opener {
            entry.opening = opener.opening;
            entry.opening.entry = s.processes.count;
        } else {
            error := e.error;
            if !error entry.process, error = start_process(s, e, c.argv, c.dir, c.script);
            if error {
                entry.start_error = copy_string(error);
                entry.finished = true;
            }
        }
        close_end(*e.input);
        close_end(*e.output);
        close_end(*e.err);
        array_add(*s.processes, entry);
    }

    for s.pumps thread_start(*it.thread);
    return .{s}, "";
}

// For a launch that came to nothing: no process was started.
abandon :: (s: *Job_State) {
    for s.pumps {
        if it.has_thread {
            it.called_off = true;
            thread_start(*it.thread);
            thread_is_done(*it.thread, -1);
            thread_deinit(*it.thread);
        }
        if it.input_owned os_close(*it.input);
        if it.output_owned os_close(*it.output);
        free_opening(it.opening);
        free_buffers(*it.builder);
        free(it);
    }
    if s.has_openings destroy(*s.lock);
    os_group_close(*s.group);
    array_free(s.pumps);
    array_free(s.processes);
    free(s);
}

child_environment :: (c: Shell_Command) -> [] string, error: string {
    result: [..] string;
    result.allocator = temp;
    if !c.clear_env {
        inherited, error := os_env_list();
        if error return result, error;
        array_add(*result, ..inherited);
    }
    for change: c.env {
        for < result {
            eq := find_index_from_left(it, #char "=");
            name := ifx eq >= 0 then slice(it, 0, eq) else it;
            if same_env_name(name, change.name) array_unordered_remove_by_index(*result, it_index);
        }
        if !change.unset array_add(*result, tprint("%=%", change.name, change.value));
    }
    #if OS == .WINDOWS quick_sort(result, compare_env_names);   // Windows documents the block as sorted by name
    return result, "";
}

same_env_name :: (a: string, b: string) -> bool {
    #if OS == .WINDOWS return equal_nocase(a, b);
    else return a == b;
}

#if OS == .WINDOWS {
    compare_env_names :: (a: string, b: string) -> s64 {
        name :: (entry: string) -> string {
            eq := find_index_from_left(entry, #char "=");
            return to_upper_copy(ifx eq >= 0 then slice(entry, 0, eq) else entry,, temp);
        }
        return compare_strings(name(a), name(b));
    }
}

// The program file a command runs: a name with a slash is used as it is; otherwise it's looked up on PATH (the
// command's own PATH, if it sets one). The current folder isn't searched, also on Windows.
resolve_program :: (c: Shell_Command) -> string, error: string {
    name := c.argv[0];
    path_value, _ := os_get_env("PATH");
    for c.env if same_env_name(it.name, "PATH") path_value = ifx it.unset then "" else it.value;
    program := find_program(name, path_value);
    if !program {
        if has_separator(name) return "", tprint("% doesn't exist or isn't executable", name);
        for shell_builtin_names() if name == it return "", tprint("no `%` on PATH: it's built into the shell, so use a procedure of this library, or system_shell", name);
        if find_index_from_left(name, #char " ") >= 0 return "", tprint("no `%` on PATH: a command takes each argument as its own string, as in cmd(\"git\", \"status\")", name);
        return "", tprint("no `%` on PATH", name);
    }
    return program, "";
}

shell_builtin_names :: () -> [] string {
    #if OS == .WINDOWS return .["assoc", "cd", "cls", "copy", "del", "dir", "echo", "erase", "md", "mkdir", "mklink", "move", "rd", "ren", "rename", "rmdir", "set", "type", "ver", "vol"];
    else return .["alias", "cd", "eval", "exit", "export", "set", "source", "ulimit", "unset"];
}

has_separator :: (name: string) -> bool {
    for c: cast([] u8) name {
        if c == #char "/" return true;
        #if OS == .WINDOWS if c == #char "\\" || c == #char ":" return true;
    }
    return false;
}

find_program :: (name: string, path_value: string) -> string {
    if !name return "";
    if has_separator(name) {
        is_dir, _ := is_directory(name);
        if is_dir return "";
        if os_is_executable(name) return name;
        #if OS == .WINDOWS {
            for os_executable_suffixes() {
                candidate := tprint("%0%", name, it);
                if os_is_executable(candidate) return candidate;
            }
            // Any other file named by its path: whether it's a program is for the system to say, not its extension.
            if os_is_plain_file(name) return name;
        }
        return "";
    }
    for dir: split(path_value, PATH_LIST_SEPARATOR,, temp) {
        if !dir continue;
        base := trim_right(dir, "/\\");
        #if OS == .WINDOWS {
            lower := to_lower_copy(name,, temp);
            has_suffix := false;
            for os_executable_suffixes() if ends_with(lower, it) has_suffix = true;
            if has_suffix {
                candidate := tprint("%/%", base, name);
                if os_is_executable(candidate) return candidate;
            }
            for os_executable_suffixes() {
                candidate := tprint("%/%0%", base, name, it);
                if os_is_executable(candidate) return candidate;
            }
        } else {
            candidate := tprint("%/%", base, name);
            if os_is_executable(candidate) {
                is_dir, _ := is_directory(candidate);
                if !is_dir return candidate;
            }
        }
    }
    return "";
}

#scope_export

// The full path of the program a command would run, as `which` prints it, in temporary storage, or "" when there's none.
which :: (name: string) -> string {
    path_value, _ := os_get_env("PATH");
    return find_program(name, path_value);
}
