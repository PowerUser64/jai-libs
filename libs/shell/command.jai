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
    clear_env: bool;                   // start from an empty environment instead of this program's
    stdin: Shell_Redirect;
    stdout: Shell_Redirect;
    stderr: Shell_Redirect;
    check := true;                     // a failure is an error; false accepts any exit code (still an error if it can't start)
    ok_exit_codes: [] int;             // exit codes that count as success; empty means only 0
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
// the next one's input. Line helpers such as [filter_lines] and the text built-ins ([grep], [head], ...) make these.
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

// Runs and returns standard output, without the trailing newlines (as `$(...)` does), from `context.allocator`.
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
    while text && (text[text.count-1] == #char "\n" || text[text.count-1] == #char "\r") text.count -= 1;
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
    saved := shell_options.exit_on_error;
    shell_options.exit_on_error = false;
    defer shell_options.exit_on_error = saved;
    result, error := run(p);
    free_result(*result);
    return !error;
}
succeeds :: (c: Shell_Command) -> bool { c2 := c; c2.check = true; return succeeds(to_pipeline(c2)); }

// A running command or pipeline, from [start]. End it with [wait], or with [close], which kills it first.
Shell_Job :: struct {
    state: *Job_State;
}

// Starts it in the background and returns at once. With `capture_output` its standard output is kept for [wait].
start :: (p: Shell_Pipeline, capture_output := false) -> Shell_Job, error: string {
    job, error := launch(p, capture_output, background = true);
    if error return .{}, report(error);
    return job, "";
} @Opens
start :: (c: Shell_Command, capture_output := false) -> Shell_Job, error: string { j, e := start(to_pipeline(c), capture_output); return j, e; } @Opens

// Whether any of its processes or filters is still going.
is_running :: (job: *Shell_Job) -> bool {
    s := job.state;
    if !s return false;
    // Not reaped here: on Linux and macOS a process waiting to be reaped keeps its group's number from being reused,
    // so [kill] can't reach a stranger however long this job is kept.
    for *s.processes if !it.finished && os_wait_end(*it.process, 0, false) != .ENDED return true;
    for s.pumps if !thread_is_done(*it.thread, 0) return true;
    return false;
}

// Asks the job to stop: its processes and everything they started, unless that was started in a process group or
// session of its own (`setsid`, a daemon), or the job's commands are `foreground`.
// On Linux and macOS that's SIGTERM to the job's process group (with `force`, SIGKILL). On Windows every process of
// its job object is terminated either way, since Windows has no request to stop.
//
// A job from [start], or anything with a `timeout_ms`, runs in a process group of its own so this can reach all of it.
// "Killing and timeouts" in the README has what follows from that: signals, and the terminal.
kill :: (job: *Shell_Job, force := false) {
    if !job.state return;
    job.state.killed = true;
    stop_processes(job.state, force);
}

// Waits for the job to end and releases it; then reports as [run] does. Safe on a zero or finished job.
//
// That means the end of its processes and of the pipes it reads. Captured output and `stderr = CAPTURE` are read to
// their end, so a daemon left behind holding one (`sh -c "server &"`) holds this up until it ends, as `$(server &)` does
// in a shell and `subprocess.run(capture_output=True)` does in Python. `timeout_ms` is the bound, and otherwise leave
// the daemon's output uncaptured: handles that aren't captured aren't waited for.
wait :: (job: *Shell_Job) -> Shell_Result, error: string {
    s := job.state;
    if !s return .{}, "";
    job.state = null;
    push_allocator(s.allocator);
    deadline_ms := s.timeout_ms;
    start_time := s.start_time;
    timed_out := false;

    // Every process is left unreaped until the end, so the number naming its group can't be given to another process
    // while anything here may still signal that group.
    if !s.grouped && deadline_ms < 0 {
        for *s.processes if !it.finished os_wait_end(*it.process, -1, false);
    } else {
        // Blocking would do, but for what only a look can see: a timeout, this program's Ctrl-C, a stopped process,
        // which may be any stage.
        nap: s32 = 1;
        needs_killing := false;
        while true {
            running := false;
            for *s.processes if !it.finished && !it.ended {
                state := os_wait_end(*it.process, 0, s.grouped);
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
            if deadline_ms >= 0 && !timed_out && to_milliseconds(current_time_monotonic() - start_time) >= deadline_ms {
                timed_out = true;
                stop_processes(s, true);
            }
            sleep_milliseconds(nap);
            if nap < PROCESS_LOOK_MS nap += 1;
        }
    }

    timed_out = join_pumps(s, deadline_ms, timed_out);
    os_group_close(*s.group);
    // Only now can a number be reused: nothing can signal the group any more, the forwarding handler included.
    assert(os_group_is_closed(*s.group), "a group has to be forgotten before its processes are collected");
    for *s.processes if !it.finished {
        it.wait = os_wait(*it.process, -1);
        it.finished = true;
    }

    result: Shell_Result;
    stages := NewArray(s.stage_count, Shell_Stage_Result,, temp);
    for *s.processes {
        r := *stages[it.stage];
        r.command = it.display;
        if it.start_error {
            r.status = .NOT_STARTED;
            r.error = it.start_error;
        } else if it.needed_terminal {
            r.status = .NEEDS_TERMINAL;
        } else if timed_out {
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
        r.status = ifx timed_out && !s.processes then .TIMED_OUT else .EXITED;   // processes, if any, carry the timeout
        r.exit_code = ifx it.error then 1 else 0;
        if it.error r.error = copy_string(it.error,, temp);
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
        result.status = ifx last.status == .NOT_RUN then .EXITED else last.status;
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
    // That's why the job ended, so it's what's reported. The system stops the whole group, so which of those stages did it
    // can't be told, and they're all named.
    needed_terminal := false;
    for s.processes if it.needed_terminal needed_terminal = true;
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
        if needed_terminal && r.status != .NEEDS_TERMINAL ok = true;
        if ok continue;
        result.status = r.status;
        result.exit_code = r.exit_code;
        result.signal = r.signal;
        array_add(*failures, describe_failure(r, i, stages.count, s.timeout_ms));
    }
    result.stages = stages;

    for s.pumps { if it.error free(it.error); free_buffers(*it.builder); free(it); }
    for s.processes free(it.display);
    array_free(s.processes);
    array_free(s.pumps);
    free(s);

    if !failures return result, "";
    return result, report(join(..failures, "; ",, temp));
}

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

// Kills the job if it's still running, waits for it and releases it. Safe twice.
close :: (job: *Shell_Job) {
    if !job.state return;
    kill(job, true);
    result, error := wait(job);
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
PROCESS_LOOK_MS :: 10;   // how often [wait] looks when it has more than the end of a process to watch for

Pump_Kind :: enum u8 { FEED; COLLECT; TEE_TAIL; FILTER; }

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
    builder: String_Builder;
    tail: [TAIL_BYTES] u8;
    tail_total: int;
    error: string;   // from the job's allocator
    allocator: Allocator;
    stop: bool;           // set by [join_pumps]: give up on the pipes
    stopped_early: bool;  // a filter that returned before the end of its input
}

Process_Entry :: struct {
    process: Os_Process;
    stage: int;
    display: string;
    check: bool;
    ok_codes: [] int;
    start_error: string;   // temporary
    finished: bool;        // collected, or never started
    ended: bool;           // seen to have ended, not yet collected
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
    killed: bool;
    interrupt_was_set: bool;   // Extensions/Io's flag, as it was when this job started or last passed it on
}

// With `catch_interrupts` from Extensions/Io, this program's handler takes Ctrl-C instead of passing it on, and it
// doesn't reach a group of its own from the terminal either. So while waiting, that's seen here, and sent on.
pass_on_interrupt :: (s: *Job_State) {
    if !s.grouped return;
    now_set := Io.interrupted();
    if now_set && !s.interrupt_was_set os_group_interrupt(*s.group);
    s.interrupt_was_set = now_set;
}

stop_processes :: (s: *Job_State, force: bool) {
    if s.grouped && os_group_kill(*s.group, force) return;
    for *s.processes if !it.finished os_kill(*it.process, force);
}

// Waits for the threads moving data. Their pipes end when every process holding the other end has, which may be never:
// a descendant that left the job's process group can keep one open. So a timeout also bounds this, and after a kill
// only KILL_GRACE_MS more is given before the threads stop reading. A filter stuck in the caller's own procedure can't
// be stopped from here and is waited for. Gives whether the job timed out.
join_pumps :: (s: *Job_State, deadline_ms: int, already_timed_out: bool) -> bool {
    timed_out := already_timed_out;
    began := s.start_time;
    now :: () -> int #expand { return to_milliseconds(current_time_monotonic() - began); }
    give_up_at := -1;
    if timed_out || s.killed give_up_at = now() + KILL_GRACE_MS;
    for pump: s.pumps {
        while true {
            wait_ms := -1;
            if give_up_at >= 0 wait_ms = max(0, give_up_at - now());
            else if deadline_ms >= 0 wait_ms = max(0, deadline_ms - now());
            if s.grouped wait_ms = ifx wait_ms < 0 then PROCESS_LOOK_MS else min(wait_ms, PROCESS_LOOK_MS);
            if thread_is_done(*pump.thread, cast(s32) min(wait_ms, 1_000_000_000)) break;
            pass_on_interrupt(s);
            if give_up_at < 0 {
                if deadline_ms < 0 || now() < deadline_ms continue;
                timed_out = true;
                stop_processes(s, true);
                give_up_at = now() + KILL_GRACE_MS;
                continue;
            }
            if now() < give_up_at continue;
            for s.pumps it.stop = true;
            while !thread_is_done(*pump.thread, 20) os_interrupt_io(*pump.thread);
            break;
        }
    }
    for s.pumps thread_deinit(*it.thread);
    return timed_out;
}

is_ok_code :: (c: Shell_Command, code: int) -> bool {
    if code == 0 && !c.ok_exit_codes return true;
    return is_ok_code(c.ok_exit_codes, code);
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
        case .NOT_STARTED; return tprint("`%`%: %", r.command, where, r.error);
        case .TIMED_OUT; what = tprint("timed out after % ms and was killed", timeout_ms);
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
    os_block_sigpipe_on_this_thread();
    push_allocator(p.allocator);
    buffer: [65536] u8;
    if p.kind == {
        case .FEED;
            os_write_all_stoppable(p.output, p.text.data, p.text.count, *p.stop);
        case .COLLECT;
            while true {
                n := os_read_stoppable(p.input, buffer.data, buffer.count, *p.stop);
                if n <= 0 break;
                append(*p.builder, buffer.data, n);
            }
        case .TEE_TAIL;
            while true {
                n := os_read_stoppable(p.input, buffer.data, buffer.count, *p.stop);
                if n <= 0 break;
                append(*p.builder, buffer.data, n);
                for 0..n-1 {
                    p.tail[(p.tail_total + it) % TAIL_BYTES] = buffer[it];
                }
                p.tail_total += n;
            }
        case .FILTER;
            reader := Shell_Reader.{fd = p.input, stop = *p.stop};
            writer := Shell_Writer.{fd = p.output, stop = *p.stop};
            error := p.filter.proc(*reader, *writer, *p.filter);
            flush(*writer);
            p.stopped_early = !reader.eof;
            array_free(reader.data);
            array_free(writer.buffer);
            // A filter whose reader went away (`... | head -1`) has done its job.
            if error && !writer.closed p.error = copy_string(error);
            // Drain what's left so the stage before isn't blocked or killed for nothing... unless the filter chose to
            // stop early, which is like a program exiting before the end of its input.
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

start_pump :: (p: *Pump) {
    thread_init(*p.thread, pump_proc, name = "shell pump");
    p.thread.data = p;
    thread_start(*p.thread);
}

End :: struct {
    fd: Fd = INVALID_FD;
    owned: bool;
}

close_end :: (e: *End) {
    if e.owned os_close(*e.fd);
    e.* = .{};
}

open_redirect_in :: (r: Shell_Redirect, s: *Job_State, stage: int, feeders: *[..] *Pump) -> End, error: string {
    if r.kind == {
        case .DEFAULT; #through;
        case .INHERIT; return .{os_stdin(), false}, "";
        case .NULL;
            fd, error := os_open_null(false);
            return .{fd, fd != INVALID_FD}, error;
        case .READ_FILE;
            fd, error := os_open_read(r.value);
            return .{fd, fd != INVALID_FD}, error;
        case .TEXT;
            read_end, write_end, error := os_pipe();
            if error return .{}, error;
            feeder := new_pump(s, .FEED, stage);
            os_no_sigpipe(write_end);
            os_prepare_stoppable_write(write_end);
            feeder.output = write_end;
            feeder.output_owned = true;
            feeder.text = r.value;
            array_add(feeders, feeder);
            return .{read_end, true}, "";
    }
    return .{}, tprint("% can't be used for standard input", r.kind);
}

open_redirect_out :: (r: Shell_Redirect, is_stderr: bool) -> End, error: string {
    if r.kind == {
        case .DEFAULT; #through;
        case .INHERIT; return .{ifx is_stderr then os_stderr() else os_stdout(), false}, "";
        case .NULL;
            fd, error := os_open_null(true);
            return .{fd, fd != INVALID_FD}, error;
        case .WRITE_FILE;
            fd, error := os_open_write(r.value, false);
            return .{fd, fd != INVALID_FD}, error;
        case .APPEND_FILE;
            fd, error := os_open_write(r.value, true);
            return .{fd, fd != INVALID_FD}, error;
    }
    return .{}, tprint("% can't be used for standard %", r.kind, ifx is_stderr then "error" else "output");
}

launch :: (p: Shell_Pipeline, capture_stdout: bool, background := false) -> Shell_Job, error: string {
    if !p.stages return .{}, "an empty pipeline";
    for p.stages if !it.is_filter && !it.command.argv return .{}, "a command with no program";
    for p.stages if it.is_filter && !it.filter.proc return .{}, "a filter with no procedure";

    s := New(Job_State);
    s.allocator = context.allocator;
    s.processes.allocator = context.allocator;
    s.pumps.allocator = context.allocator;
    s.stage_count = p.stages.count;
    s.start_time = current_time_monotonic();
    s.timeout_ms = p.timeout_ms;
    for p.stages if !it.is_filter && it.command.timeout_ms >= 0 {
        if s.timeout_ms < 0 || it.command.timeout_ms < s.timeout_ms s.timeout_ms = it.command.timeout_ms;
    }

    feeders: [..] *Pump;
    feeders.allocator = temp;
    n := p.stages.count;
    first := p.stages[0];
    last := p.stages[n-1];

    // Something that can be killed gets a process group or job object of its own, so that a kill reaches all of it.
    // Anything else stays in this program's group, where Ctrl-C and the terminal reach it.
    if background || s.timeout_ms >= 0 {
        s.grouped = true;
        for p.stages if !it.is_filter && it.command.foreground s.grouped = false;
        if s.grouped {
            os_group_create(*s.group);
            s.interrupt_was_set = Io.interrupted();
        }
    }

    // The two ends.
    in_redirect := p.stdin;
    if !first.is_filter && first.command.stdin.kind != .DEFAULT in_redirect = first.command.stdin;
    // A background group that reads the terminal is stopped by the system, so it gets nothing to read, as a shell gives
    // `command &` when job control is off.
    #if OS != .WINDOWS {
        if s.grouped && !first.is_filter && in_redirect.kind == .DEFAULT && os_is_tty(os_stdin()) in_redirect = NULL_DEVICE;
    }
    start_in, in_error := open_redirect_in(in_redirect, s, 0, *feeders);
    out_redirect := p.stdout;
    last_owns_stdout := !last.is_filter && last.command.stdout.kind != .DEFAULT;
    end_out: End;
    if capture_stdout && !last_owns_stdout {
        read_end, write_end, error := os_pipe();
        if error { close_end(*start_in); abandon(s); return .{}, error; }
        s.collector = new_pump(s, .COLLECT, n - 1);
        s.collector.input = read_end;
        s.collector.input_owned = true;
        end_out = .{write_end, true};
    } else if !last_owns_stdout && out_redirect.kind != .DEFAULT {
        e, error := open_redirect_out(out_redirect, false);
        if error { close_end(*start_in); abandon(s); return .{}, error; }
        end_out = e;
    } else {
        end_out = .{os_stdout(), false};
    }
    if in_error {
        close_end(*end_out);
        abandon(s);
        name := ifx first.is_filter then first.filter.name else command_text(first.command);
        return .{}, tprint("`%`: %", name, in_error);
    }

    if shell_options.trace {
        parts: [..] string;
        parts.allocator = temp;
        for p.stages array_add(*parts, ifx it.is_filter then it.filter.name else command_text(it.command));
        write_error_line(tprint("+ %", join(..parts, " | ",, temp)));
    }

    next_in := start_in;
    for stage, i: p.stages {
        stage_in := next_in;
        next_in = .{};
        stage_out: End;
        if i == n - 1 {
            stage_out = end_out;
        } else {
            read_end, write_end, error := os_pipe();
            if error { write_error_line(error); }
            stage_out = .{write_end, true};
            next_in = .{read_end, true};
        }

        if stage.is_filter {
            f := new_pump(s, .FILTER, i);
            f.filter = stage.filter;
            f.input = stage_in.fd;
            f.input_owned = stage_in.owned;
            f.output = stage_out.fd;
            f.output_owned = stage_out.owned;
            if stage_out.owned { os_no_sigpipe(stage_out.fd); os_prepare_stoppable_write(stage_out.fd); }
            if f.input == INVALID_FD { f.input, _ = os_open_null(false); f.input_owned = true; }
            if f.output == INVALID_FD { f.output, _ = os_open_null(true); f.output_owned = true; }
            continue;
        }

        c := stage.command;
        entry: Process_Entry;
        entry.stage = i;
        entry.display = copy_string(command_text(c));
        entry.check = c.check;
        entry.ok_codes = c.ok_exit_codes;

        error: string;
        // A command's own redirections win over the pipe, as in a shell: `a > f | b` leaves `b` an empty input.
        if i > 0 && c.stdin.kind != .DEFAULT {
            close_end(*stage_in);
            stage_in, error = open_redirect_in(c.stdin, s, i, *feeders);
        }
        if c.stdout.kind != .DEFAULT && c.stdout.kind != .TO_STDERR {
            close_end(*stage_out);
            e, out_error := open_redirect_out(c.stdout, false);
            stage_out = e;
            if out_error && !error error = out_error;
        }

        stage_err: End;
        if c.stderr.kind == {
            case .CAPTURE;
                read_end, write_end, pipe_error := os_pipe();
                if pipe_error { stage_err = .{os_stderr(), false}; }
                else {
                    tee := new_pump(s, .TEE_TAIL, i);
                    tee.input = read_end;
                    tee.input_owned = true;
                    entry.tail = tee;
                    stage_err = .{write_end, true};
                }
            case .TO_STDOUT;
                if c.stdout.kind == .TO_STDERR && !error error = "stdout and stderr can't each go to the other";
                stage_err = .{stage_out.fd, false};
            case;
                e, err_error := open_redirect_out(c.stderr, true);
                stage_err = e;
                if err_error && !error error = err_error;
        }
        if c.stdout.kind == .TO_STDERR {
            close_end(*stage_out);
            stage_out = .{stage_err.fd, false};
        }

        program: string;
        if !error {
            program, error = resolve_program(c);
        }
        if !error && c.dir {
            is_dir, found := is_directory(c.dir);
            if !found || !is_dir error = tprint("the folder % doesn't exist", c.dir);
        }
        if !error {
            environment: [] string;
            use_environment := c.env.count > 0 || c.clear_env;
            if use_environment environment = child_environment(c);
            child_in := stage_in.fd;
            child_out := stage_out.fd;
            child_err := stage_err.fd;
            #if OS != .WINDOWS {
                // A missing handle (this program started with one closed) becomes /dev/null.
                if child_in < 0 { child_in, _ = os_open_null(false); }
                if child_out < 0 { child_out, _ = os_open_null(true); }
                if child_err < 0 { child_err, _ = os_open_null(true); }
            }
            entry.process, error = os_spawn(program, c.argv, environment, use_environment, c.dir, child_in, child_out, child_err, c.script, ifx s.grouped then *s.group else null);
            if error error = tprint("can't start %: %", program, error);
        }
        if error {
            entry.start_error = error;
            entry.finished = true;
        }
        close_end(*stage_in);
        close_end(*stage_out);
        close_end(*stage_err);
        array_add(*s.processes, entry);
    }

    for s.pumps start_pump(it);
    return .{s}, "";
}

abandon :: (s: *Job_State) {
    for s.pumps { free_buffers(*it.builder); free(it); }
    array_free(s.pumps);
    array_free(s.processes);
    free(s);
}

child_environment :: (c: Shell_Command) -> [] string {
    result: [..] string;
    result.allocator = temp;
    if !c.clear_env array_add(*result, ..os_env_list());
    for change: c.env {
        for < result {
            eq := find_index_from_left(it, #char "=");
            name := ifx eq >= 0 then slice(it, 0, eq) else it;
            if same_env_name(name, change.name) array_unordered_remove_by_index(*result, it_index);
        }
        if !change.unset array_add(*result, tprint("%=%", change.name, change.value));
    }
    #if OS == .WINDOWS quick_sort(result, compare_env_names);   // Windows documents the block as sorted by name
    return result;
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
    path_value, found := os_get_env("PATH");
    for c.env if same_env_name(it.name, "PATH") { path_value = ifx it.unset then "" else it.value; found = !it.unset; }
    if c.clear_env && !c.env found = false;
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
        if os_is_executable(name) return name;
        #if OS == .WINDOWS {
            for os_executable_suffixes() {
                candidate := tprint("%0%", name, it);
                if os_is_executable(candidate) return candidate;
            }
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

// PATH with `dir` in front, for `set_env(*c, "PATH", path_with(dir))` or `push_env("PATH", path_with(dir))`. It's built
// from this program's PATH, with this platform's separator, in temporary storage.
path_with :: (dir: string) -> string {
    value, _ := os_get_env("PATH");
    #if OS == .WINDOWS first := replace(dir, "/", "\\",, temp);
    else first := dir;
    // An empty entry would mean the current folder.
    if !value return first;
    #if OS == .WINDOWS return tprint("%;%", first, value);
    else return tprint("%:%", first, value);
}

// The full path of the program a command would run, as `which` prints it, in temporary storage, or "" when there's none.
which :: (name: string) -> string {
    path_value, _ := os_get_env("PATH");
    return find_program(name, path_value);
}
