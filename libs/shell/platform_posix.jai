// SPDX-License-Identifier: MIT
// The Linux and macOS side: processes with posix_spawn, pipes, redirection and the environment.
// Declared here rather than taken from the stdlib's POSIX module, whose contents differ between Jacket releases.
#scope_module

Fd :: s32;
Os_Process :: struct { pid: s32; }
Os_Group :: struct { id: s32; }    // a process group; 0 until the first process has started
INVALID_FD :: cast(Fd) -1;
PATH_LIST_SEPARATOR :: #char ":";

os_stdin  :: () -> Fd { return 0; }
os_stdout :: () -> Fd { return 1; }
os_stderr :: () -> Fd { return 2; }

// Whether this program has the descriptor: it may have been started without some of its standard ones.
os_is_open :: (fd: Fd) -> bool { return c_fcntl(fd, F_GETFD) >= 0; }

os_pipe :: () -> read_end: Fd, write_end: Fd, error: string {
    fds: [2] s32;
    if c_pipe(*fds) != 0 return INVALID_FD, INVALID_FD, tprint("can't make a pipe: %", os_error_text());
    for fds c_fcntl(it, F_SETFD, cast(s32) FD_CLOEXEC);
    read_end, read_error := above_standard(fds[0]);
    write_end, write_error := above_standard(fds[1]);
    if read_error || write_error {
        os_close(*read_end);
        os_close(*write_end);
        return INVALID_FD, INVALID_FD, tprint("can't make a pipe: %", ifx read_error then read_error else write_error);
    }
    return read_end, write_end, "";
}

// In a program started without some standard descriptor, whatever it opens next gets that number. As 0, 1 or 2 it would be
// taken for the standard one, and overwritten while a child's are being put in place. So it's moved out of the way.
above_standard :: (fd: Fd) -> Fd, error: string {
    if fd < 0 || fd > 2 return fd, "";
    moved := c_fcntl(fd, F_DUPFD_CLOEXEC, cast(s32) 3);
    error := ifx moved < 0 then os_error_text() else "";
    c_close(fd);
    return moved, error;
}

os_close :: (fd: *Fd) {
    if fd.* >= 0 c_close(fd.*);
    fd.* = INVALID_FD;
}

// -1 with an error, 0 at the end. A failed read is tried once more whatever errno says, since under `jaic -interp` errno may
// be another call's by now (see os_write_all_stoppable): one that was only interrupted then works, and a real failure fails again.
os_read :: (fd: Fd, buffer: *u8, count: int) -> int, error: string {
    n, error := os_read_stoppable(fd, buffer, count, null);
    return n, error;
}

// As os_read, but ends (with -1 and no error) once `stop` is set. It waits in poll, so it never blocks in read and the check
// comes around often enough for someone waiting on a kill.
os_read_stoppable :: (fd: Fd, buffer: *u8, count: int, stop: *bool) -> int, error: string {
    failed_before := false;
    item := Poll_Fd.{fd = fd, events = POLLIN};
    while true {
        if stop {
            if stop.* return -1, "";
            // A poll that fails, for whatever it says is the reason, is tried again: one that was interrupted has nothing to say.
            if c_poll(*item, 1, POLL_TICK_MS) <= 0 continue;
        }
        n := c_read(fd, buffer, cast(u64) count);
        if n >= 0 return n, "";
        code := errno();
        if code == EINTR continue;
        if code == EAGAIN {
            // Someone made this handle non-blocking: it's shared with other programs. Or another reader was faster.
            if !stop c_poll(*item, 1, -1);
            continue;
        }
        if failed_before return -1, os_error_text(code);
        failed_before = true;
    }
    return -1, "";
}

// For the write end of a pipe only this program holds, written with os_write_all_stoppable. Never for a handle shared
// with anything else: the flag belongs to the open pipe end.
os_prepare_stoppable_write :: (fd: Fd) {
    flags := c_fcntl(fd, F_GETFL);
    if flags >= 0 c_fcntl(fd, F_SETFL, flags | O_NONBLOCK);
}

// As os_write_all, but gives up once `stop` is set, and says what stopped it. `error` is set with FAILED.
//
// Whether a failed write means a full pipe or a reader that's gone is asked of the pipe, not of errno alone: under
// `jaic -interp` (0.45.0) with the machine busy, errno can be another call's by the time it's read here (ETIMEDOUT was seen
// where the write gave EAGAIN), and giving up for that cut the text short with no error. A write that fails with
// something else right after the descriptor was ready has really failed, as on a full disk.
Os_Written :: enum u8 { ALL; READER_GONE; STOPPED; FAILED; }

os_write_all_stoppable :: (fd: Fd, data: *u8, count: int, stop: *bool) -> Os_Written, error: string {
    done := 0;
    item := Poll_Fd.{fd = fd, events = POLLOUT};
    was_ready := false;
    while done < count {
        n := c_write(fd, data + done, cast(u64) (count - done));
        if n >= 0 { done += n; was_ready = false; continue; }
        code := errno();
        if code == EINTR continue;
        if code != EAGAIN && was_ready return .FAILED, os_error_text(code);
        if stop && stop.* return .STOPPED, "";
        item.revents = 0;
        was_ready = c_poll(*item, 1, POLL_TICK_MS) > 0;
        if was_ready && (item.revents & POLLNVAL) return .FAILED, "it isn't open";
        if was_ready && (item.revents & (POLLERR | POLLHUP)) return .READER_GONE, "";
    }
    return .ALL, "";
}

// Unblocks a thread in os_read_stoppable: nothing to do here, since those wake up by themselves.
os_interrupt_io :: (thread: *Thread) {}

os_write_all :: (fd: Fd, data: *u8, count: int) -> bool {
    done := 0;
    while done < count {
        n := c_write(fd, data + done, cast(u64) (count - done));
        if n < 0 {
            if errno() == EINTR continue;
            return false;
        }
        done += n;
    }
    return true;
}

// Neither of these waits, which opening a named pipe does until someone opens its other end. O_NONBLOCK is for that, and is
// taken off again: what's behind it would be shared with the program that gets it.
os_open_read :: (path: string) -> Fd, error: string, named_pipe: bool {
    fd := c_open(temp_c_string(path), O_RDONLY | O_CLOEXEC | O_NONBLOCK);
    if fd < 0 return INVALID_FD, tprint("can't open % for reading: %", path, os_error_text()), false;
    high, error := above_standard(fd);
    if error return high, error, false;
    if is_named_pipe(high) return high, "", true;
    clear_nonblocking(high);
    return high, "", false;
}

// `nobody_reads`: it's a named pipe that can't be opened yet, and there's no error.
os_open_write :: (path: string, append: bool) -> Fd, error: string, nobody_reads: bool {
    flags: s32 = O_WRONLY | O_CREAT | O_CLOEXEC | O_NONBLOCK;
    if append flags |= O_APPEND; else flags |= O_TRUNC;
    fd := c_open(temp_c_string(path), flags, cast(s32) 438);   // 0666, less the umask
    if fd < 0 {
        reason := os_error_text();
        if may_write_named_pipe(path) return INVALID_FD, "", true;
        return INVALID_FD, tprint("can't open % for writing: %", path, reason), false;
    }
    high, error := above_standard(fd);
    if !error clear_nonblocking(high);
    return high, error, false;
}

is_named_pipe :: (fd: Fd) -> bool {
    info: POSIX.stat_t;
    return POSIX.fstat(fd, *info) == 0 && (info.st_mode & S_IFMT) == S_IFIFO;
}

// Not by errno, which would be ENXIO: see os_write_all_stoppable.
may_write_named_pipe :: (path: string) -> bool {
    info: POSIX.stat_t;
    if POSIX.stat(temp_c_string(path), *info) != 0 || (info.st_mode & S_IFMT) != S_IFIFO return false;
    return c_access(temp_c_string(path), W_OK) == 0;
}

clear_nonblocking :: (fd: Fd) {
    flags := c_fcntl(fd, F_GETFL);
    if flags >= 0 c_fcntl(fd, F_SETFL, flags & ~O_NONBLOCK);
}

// Moves data from or to a named pipe, between it and the pipe of a stage, until either side has gone or `stop` is set. With
// `path`, that's the named pipe to write to, opened here as soon as it has a reader.
os_relay :: (input: *Fd, output: *Fd, path: string, stop: *bool) -> error: string {
    if path {
        while true {
            if stop.* return "";
            // Without O_CREAT: if it's been removed, an ordinary file isn't wanted in its place.
            fd := c_open(temp_c_string(path), O_WRONLY | O_CLOEXEC | O_NONBLOCK);
            if fd >= 0 {
                error: string;
                output.*, error = above_standard(fd);
                if error return error;
                break;
            }
            reason := os_error_text();
            if !may_write_named_pipe(path) return tprint("can't open % for writing: %", path, reason);
            sleep_milliseconds(FIFO_TICK_MS);
            reset_temporary_storage();
        }
        os_prepare_stoppable_write(output.*);
        os_no_sigpipe(output.*);
    } else {
        os_no_sigpipe(output.*);
        os_prepare_stoppable_write(output.*);
        #if OS == .MACOS {
            // There, reading one that nobody has opened for writing yet gives the end of the data. Being able to wait, or
            // data, shows that someone has. (One who opens and closes it at once, writing nothing, can go unseen.)
            while true {
                if stop.* || reader_has_gone(output.*) return "";
                item := Poll_Fd.{fd = input.*, events = POLLIN};
                if c_poll(*item, 1, 0) == 0 break;
                first: u8;
                n := c_read(input.*, *first, 1);
                if n > 0 {
                    written, error := os_write_all_stoppable(output.*, *first, 1, stop);
                    if written != .ALL return error;
                    break;
                }
                sleep_milliseconds(FIFO_TICK_MS);
            }
        }
    }
    buffer: [65536] u8;
    while true {
        // Both ends are watched: a program that stopped reading (`head`) has no use for a pipe that others keep open.
        items := Poll_Fd.[.{fd = input.*, events = POLLIN}, .{fd = output.*}];
        if stop.* return "";
        if c_poll(items.data, 2, POLL_TICK_MS) <= 0 continue;
        if items[1].revents & (POLLERR | POLLHUP | POLLNVAL) return "";
        if !items[0].revents continue;
        n, read_error := os_read_stoppable(input.*, buffer.data, buffer.count, stop);
        if read_error return tprint("reading a named pipe failed: %", read_error);
        if n <= 0 return "";
        written, error := os_write_all_stoppable(output.*, buffer.data, n, stop);
        if written == .FAILED return tprint("passing on what a named pipe gave or takes failed: %", error);
        if written != .ALL return "";
    }
    return "";
}

#if OS == .MACOS {
    reader_has_gone :: (fd: Fd) -> bool {
        item := Poll_Fd.{fd = fd};
        return c_poll(*item, 1, 0) > 0 && (item.revents & (POLLERR | POLLHUP | POLLNVAL)) != 0;
    }
}

os_open_null :: (for_writing: bool) -> Fd, error: string {
    fd: Fd;
    error: string;
    if for_writing fd, error, _ = os_open_write("/dev/null", false);
    else           fd, error, _ = os_open_read("/dev/null");
    return fd, error;
}

// Pump threads write into pipes whose reader may have gone. On Linux the SIGPIPE goes to the writing thread, so with it
// blocked there the write fails with EPIPE instead of killing the program, and a pending one is discarded when the
// thread ends. macOS sends it to the process instead, so any other thread would take it: see os_no_sigpipe.
os_block_sigpipe_on_this_thread :: () {
    set: Sigset;
    c_sigemptyset(*set);
    c_sigaddset(*set, SIGPIPE);
    c_pthread_sigmask(SIG_BLOCK, *set, null);
}

// For a pipe end only this program writes: a write after the reader has gone just fails, on macOS too. The setting
// belongs to the open pipe end and is shared with whoever else holds it, so it's never for an end a child gets, which
// must die of SIGPIPE as usual, or for this program's own stdout.
os_no_sigpipe :: (fd: Fd) {
    #if OS == .MACOS c_fcntl(fd, F_SETNOSIGPIPE, cast(s32) 1);
}

// Starts `program` (a path) with `argv`, the three standard handles and, if `environment` isn't null, that environment.
// With a `group`, it's a member of that group, the first process's number naming it. `script` means something only on Windows.
os_spawn :: (program: string, argv: [] string, environment: [] string, use_environment: bool, directory: string, stdin: Fd, stdout: Fd, stderr: Fd, script := false, group: *Os_Group = null) -> Os_Process, error: string {
    actions: Spawn_File_Actions;
    attributes: Spawn_Attributes;
    // Each of these can fail, if only for want of memory, and a child without one of them would run with the wrong handles.
    problem: s32;
    note :: (code: s32) #expand { if code && !problem problem = code; }
    note(c_posix_spawn_file_actions_init(*actions));
    if problem return .{}, os_error_text(problem);
    defer c_posix_spawn_file_actions_destroy(*actions);
    note(c_posix_spawnattr_init(*attributes));
    if problem return .{}, os_error_text(problem);
    defer c_posix_spawnattr_destroy(*attributes);

    // The child starts with no blocked signals and with SIGPIPE back at its default, so `yes | head` ends as it does in a shell.
    empty: Sigset;
    c_sigemptyset(*empty);
    defaults: Sigset;
    c_sigemptyset(*defaults);
    c_sigaddset(*defaults, SIGPIPE);
    note(c_posix_spawnattr_setsigmask(*attributes, *empty));
    note(c_posix_spawnattr_setsigdefault(*attributes, *defaults));
    flags: s16 = POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF;
    if group {
        // Done by the system before the child runs, so no process it starts can be missed. A zombie first stage
        // still names the group, since it isn't reaped until `wait`.
        flags |= POSIX_SPAWN_SETPGROUP;
        note(c_posix_spawnattr_setpgroup(*attributes, group.id));
    }
    note(c_posix_spawnattr_setflags(*attributes, flags));

    // dup2 onto the same number is a no-op that would leave close-on-exec set, so the parent's own 0, 1 and 2 are
    // simply inherited.
    if stdin != 0 note(c_posix_spawn_file_actions_adddup2(*actions, stdin, 0));
    if stdout != 1 note(c_posix_spawn_file_actions_adddup2(*actions, stdout, 1));
    if stderr != 2 note(c_posix_spawn_file_actions_adddup2(*actions, stderr, 2));
    if directory note(c_posix_spawn_file_actions_addchdir_np(*actions, temp_c_string(directory)));

    if problem return .{}, os_error_text(problem);

    c_argv := NewArray(argv.count + 1, *u8,, temp);
    for argv c_argv[it_index] = temp_c_string(it);
    c_argv[argv.count] = null;

    envp := os_environ();
    if use_environment {
        c_env := NewArray(environment.count + 1, *u8,, temp);
        for environment c_env[it_index] = temp_c_string(it);
        c_env[environment.count] = null;
        envp = c_env.data;
    }

    pid: s32;
    signals: Sigset;
    if group begin_starting(*signals);
    code := c_posix_spawn(*pid, temp_c_string(program), *actions, *attributes, c_argv.data, envp);
    if group {
        if code == 0 && group.id == 0 {
            group.id = pid;
            remember_group(pid);
        }
        end_starting(*signals);
    }
    if code != 0 return .{}, os_error_text(code);
    return .{pid}, "";
}

os_group_create :: (group: *Os_Group) {
    forward_signals_once();
}

// Whether there was a group to signal. SIGCONT because a stopped process (one that tried to read the terminal from
// this background group) doesn't act on SIGTERM until it's running again.
os_group_kill :: (group: *Os_Group, force: bool) -> bool {
    if group.id <= 0 return false;
    c_kill(-group.id, cast(s32) ifx force then SIGKILL else SIGTERM);
    if !force c_kill(-group.id, SIGCONT);
    return true;
}

os_group_close :: (group: *Os_Group) {
    if group.id > 0 forget_group(group.id);
    group.id = 0;
}

os_group_is_closed :: (group: *Os_Group) -> bool { return group.id == 0; }

// SIGTTIN and SIGTTOU only come from the system to a process with a terminal, so without one they were sent by hand.
// With one, nothing tells the two apart.
os_has_terminal :: () -> bool {
    fd := c_open("/dev/tty\0".data, O_RDONLY | O_CLOEXEC);
    if fd < 0 return false;
    c_close(fd);
    return true;
}

// Passes on what this program's own handler caught, as a terminal would have: the signal, and SIGCONT for one stopped.
os_group_interrupt :: (group: *Os_Group) {
    if group.id <= 0 return;
    c_kill(-group.id, SIGINT);
    c_kill(-group.id, SIGCONT);
}

Os_End :: enum u8 { RUNNING; ENDED; NEEDS_TERMINAL; }

// Waits up to `timeout_ms` (-1: for ever) for the process to end, leaving it for os_wait to collect, so its number stays
// taken. With `watch_stops`, a look that finds it stopped for using the terminal says so. Only this program's own
// children can be seen that way: a descendant that stops is just something that doesn't end. A blocking wait can't
// see a stop, so that's only for a `timeout_ms` that isn't -1.
os_wait_end :: (process: *Os_Process, timeout_ms: int, watch_stops: bool) -> Os_End {
    if process.pid <= 0 return .ENDED;
    if timeout_ms < 0 {
        while true {
            info: [128] u8;
            if c_waitid(P_PID, cast(u32) process.pid, info.data, WEXITED | WNOWAIT) == 0 return .ENDED;
            if errno() != EINTR return .ENDED;
        }
    }
    began := current_time_monotonic();
    nap := 1;
    options: s32 = WEXITED | WNOHANG | WNOWAIT;
    if watch_stops options |= WSTOPPED;
    while true {
        info: [128] u8;   // a siginfo_t: its first field is si_signo, left at 0 when nothing has happened yet
        if c_waitid(P_PID, cast(u32) process.pid, info.data, options) != 0 {
            if errno() != EINTR return .ENDED;
        } else if (cast(*s32) info.data).* != 0 {
            if (cast(*s32) (info.data + 8)).* != CLD_STOPPED return .ENDED;
            stopped_by := (cast(*s32) (info.data + SIGINFO_STATUS_OFFSET)).*;
            if (stopped_by == SIGTTIN || stopped_by == SIGTTOU) && os_has_terminal() return .NEEDS_TERMINAL;
        }
        if to_milliseconds(current_time_monotonic() - began) >= timeout_ms return .RUNNING;
        sleep_milliseconds(cast(s32) nap);
        if nap < 10 nap += 1;
    }
    return .RUNNING;
}

Os_Wait :: struct {
    done: bool;
    exited: bool;      // else killed by a signal
    exit_code: int;
    signal: int;
}

// Waits up to `timeout_ms` (-1: for ever) for the process to end.
os_wait :: (process: *Os_Process, timeout_ms: int) -> Os_Wait {
    if process.pid <= 0 return .{done = true, exited = true, exit_code = -1};
    status: s32;
    if timeout_ms < 0 {
        while true {
            got := c_waitpid(process.pid, *status, 0);
            if got == process.pid break;
            if got < 0 && errno() != EINTR return .{done = true, exited = true, exit_code = -1};
        }
    } else {
        start := current_time_monotonic();
        nap := 1;
        while true {
            got := c_waitpid(process.pid, *status, WNOHANG);
            if got == process.pid break;
            if got < 0 && errno() != EINTR return .{done = true, exited = true, exit_code = -1};
            if to_milliseconds(current_time_monotonic() - start) >= timeout_ms return .{};
            sleep_milliseconds(cast(s32) nap);
            if nap < 10 nap += 1;
        }
    }
    process.pid = 0;
    low := status & 0x7f;
    if low == 0 return .{done = true, exited = true, exit_code = (status >> 8) & 0xff};
    return .{done = true, signal = low};
}

os_kill :: (process: *Os_Process, force: bool) {
    if process.pid > 0 c_kill(process.pid, cast(s32) ifx force then SIGKILL else SIGTERM);
}

os_get_env :: (name: string) -> string, found: bool {
    value := c_getenv(temp_c_string(name));
    if !value return "", false;
    return to_string(value), true;
}

// "NAME=value" for every variable, in temporary storage.
os_env_list :: () -> [..] string, error: string {
    result: [..] string;
    result.allocator = temp;
    cursor := os_environ();
    while cursor && cursor.* {
        array_add(*result, copy_string(to_string(cursor.*),, temp));
        cursor += 1;
    }
    return result, "";
}

os_is_tty :: (fd: Fd) -> bool { return c_isatty(fd) == 1; }

os_is_executable :: (path: string) -> bool {
    return c_access(temp_c_string(path), X_OK) == 0;
}

os_executable_suffixes :: () -> [] string { return .[""]; }

os_error_text :: (code: s32 = -1) -> string {
    if code < 0 code = errno();
    return copy_string(to_string(c_strerror(code)),, temp);
}

#scope_file

#import "Atomics";
POSIX :: #import "POSIX";

libc :: #system_library "libc";

// Process groups that exist, for the signal handler. A process in a group of its own gets no Ctrl-C or hangup from the
// terminal, so these pass one on, as GNU timeout does for the same reason. A slot is written with one atomic store, and
// when more groups than slots exist at once the rest just miss a forwarded signal.
live_groups: [1024] s32;
signals_forwarded: s32;

remember_group :: (id: s32) {
    for *live_groups if it.* == 0 && compare_and_swap(it, 0, id) return;
}

forget_group :: (id: s32) {
    for *live_groups if it.* == id { it.* = 0; return; }
}

default_action: POSIX.sigaction_t;   // all zero: SIG_DFL

// A job being started exists before its group is in the list, and the system holds signals back while it starts it: one that
// came then was delivered just before the group was remembered, and the job went on alone. So this thread takes none of the
// signals that are passed on until the group is in the list, and a handler on another thread waits for that.
starting: s32;      // how many are being started
ending: s32;        // a handler has begun: what's started now might not be in the list when it looks

begin_starting :: (saved: *Sigset) {
    held: Sigset;
    c_sigemptyset(*held);
    for FORWARDED c_sigaddset(*held, it);
    c_pthread_sigmask(SIG_BLOCK, *held, saved);
    while true {
        atomic_add(*starting, 1);
        if compare_and_swap(*ending, 0, 0) break;
        // This program is about to end by the signal. If it hasn't after a second, something kept it alive (it's process 1 of a
        // container, say, for which the default action is to do nothing), and it may go on.
        atomic_add(*starting, -1);
        sleep_milliseconds(1000);
        compare_and_swap(*ending, 1, 0);
    }
}

end_starting :: (saved: *Sigset) {
    atomic_add(*starting, -1);
    c_pthread_sigmask(SIG_SETMASK, saved, null);
}

FORWARDED :: s32.[SIGHUP, SIGINT, SIGQUIT, SIGTERM];

// Runs in a signal handler: no context, and only calls that are safe there. The signal is delivered again with its
// default action once this returns, so this program ends just as it would have. SIGCONT because a stopped process
// doesn't act on the signal until it's running. The system would see to that when this program's end orphans its group,
// but not if a subreaper in the same session takes it over.
forward_signal :: (signal: s32) #c_call {
    compare_and_swap(*ending, 0, 1);
    // Never on a thread that's starting one. Starting takes a moment, and no longer than this in any case.
    tries := 0;
    while tries < 5000 && !compare_and_swap(*starting, 0, 0) { c_poll(null, 0, 1); tries += 1; }
    i := 0;
    while i < live_groups.count {
        id := live_groups[i];
        if id > 0 { c_kill(-id, signal); c_kill(-id, SIGCONT); }
        i += 1;
    }
    POSIX.sigaction(signal, *default_action, null);
    c_raise(signal);
}

// Only signals still at their default action, and those are the only ones written to: a program with its own handler
// has its own plan, and an ignored signal (nohup) should stay ignored. No job starts before they're in place, on any thread.
forward_signals_once :: () {
    NOT_YET :: 0; BEING_SET :: 1; SET :: 2;
    if !compare_and_swap(*signals_forwarded, NOT_YET, BEING_SET) {
        while !compare_and_swap(*signals_forwarded, SET, SET) sleep_milliseconds(1);
        return;
    }
    action: POSIX.sigaction_t;
    action.sa_handler = cast(type_of(action.sa_handler)) forward_signal;
    for signal: FORWARDED {
        current: POSIX.sigaction_t;
        if POSIX.sigaction(signal, null, *current) != 0 continue;
        if cast(*void) current.sa_handler == null POSIX.sigaction(signal, *action, null);
    }
    compare_and_swap(*signals_forwarded, BEING_SET, SET);
}

#if OS == .MACOS {
    errno :: () -> s32 { return c_error().*; }
    c_error :: () -> *s32 #foreign libc "__error";
    os_environ :: () -> **u8 { return c_ns_get_environ().*; }
    c_ns_get_environ :: () -> ***u8 #foreign libc "_NSGetEnviron";
    Sigset :: u32;
    Spawn_File_Actions :: *void;
    Spawn_Attributes :: *void;
    SIG_BLOCK :: 1;
    SIG_SETMASK :: 3;
    F_SETNOSIGPIPE :: 73;
    F_DUPFD_CLOEXEC :: 67;
    O_CREAT :: 0x200; O_TRUNC :: 0x400; O_APPEND :: 0x8; O_CLOEXEC :: 0x1000000; O_NONBLOCK :: 0x4;
    EINTR :: 4;
    EAGAIN :: 35;
    SIGCONT :: 19;
    SIGTTIN :: 21;
    SIGTTOU :: 22;
    WNOWAIT :: 0x20;
    WSTOPPED :: 0x8;
    SIGINFO_STATUS_OFFSET :: 20;
    Nfds :: u32;
} else {
    errno :: () -> s32 { return c_errno_location().*; }
    c_errno_location :: () -> *s32 #foreign libc "__errno_location";
    os_environ :: () -> **u8 { return environ; }
    environ: **u8 #elsewhere libc;
    Sigset :: struct { bits: [16] u64; }
    Spawn_File_Actions :: struct { opaque: [10] u64; }    // 80 bytes in glibc
    Spawn_Attributes :: struct { opaque: [42] u64; }      // 336 bytes in glibc
    SIG_BLOCK :: 0;
    SIG_SETMASK :: 2;
    F_DUPFD_CLOEXEC :: 1030;
    O_CREAT :: 0x40; O_TRUNC :: 0x200; O_APPEND :: 0x400; O_CLOEXEC :: 0x80000; O_NONBLOCK :: 0x800;
    EINTR :: 4;
    EAGAIN :: 11;
    SIGCONT :: 18;
    SIGTTIN :: 21;
    SIGTTOU :: 22;
    WNOWAIT :: 0x0100_0000;
    WSTOPPED :: 0x2;
    SIGINFO_STATUS_OFFSET :: 24;
    Nfds :: u64;
}

O_RDONLY :: 0;
O_WRONLY :: 1;
F_GETFD :: 1;
F_SETFD :: 2;
F_GETFL :: 3;
F_SETFL :: 4;
FD_CLOEXEC :: 1;
SIGHUP :: 1;
SIGINT :: 2;
SIGQUIT :: 3;
SIGPIPE :: 13;
SIGKILL :: 9;
SIGTERM :: 15;
WNOHANG :: 1;
WEXITED :: 4;
P_PID :: 1;
CLD_STOPPED :: 5;
X_OK :: 1;
W_OK :: 2;
S_IFMT :: 0xf000;
S_IFIFO :: 0x1000;
FIFO_TICK_MS :: 5;
POLLIN :: 0x1;
POLLOUT :: 0x4;
POLLERR :: 0x8;
POLLHUP :: 0x10;
POLLNVAL :: 0x20;
POLL_TICK_MS :: 100;
Poll_Fd :: struct { fd: s32; events: s16; revents: s16; }
POSIX_SPAWN_SETPGROUP :: 0x02;
POSIX_SPAWN_SETSIGDEF :: 0x04;
POSIX_SPAWN_SETSIGMASK :: 0x08;

c_pipe :: (fds: *[2] s32) -> s32 #foreign libc "pipe";
// open and fcntl are variadic in C. Declared with fixed arguments they'd work on Linux and on macOS x64, but on macOS
// arm64 a variadic argument goes on the stack, so the callee would read garbage for the file mode and the descriptor flag.
c_fcntl :: (fd: s32, command: s32, arguments: ..Any) -> s32 #foreign libc "fcntl";
c_close :: (fd: s32) -> s32 #foreign libc "close";
c_read :: (fd: s32, buffer: *void, count: u64) -> s64 #foreign libc "read";
c_write :: (fd: s32, buffer: *void, count: u64) -> s64 #foreign libc "write";
c_open :: (path: *u8, flags: s32, arguments: ..Any) -> s32 #foreign libc "open";
c_waitpid :: (pid: s32, status: *s32, options: s32) -> s32 #foreign libc "waitpid";
c_kill :: (pid: s32, signal: s32) -> s32 #foreign libc "kill";
c_waitid :: (id_type: s32, id: u32, info: *void, options: s32) -> s32 #foreign libc "waitid";
c_poll :: (items: *Poll_Fd, count: Nfds, timeout_ms: s32) -> s32 #foreign libc "poll";
c_raise :: (signal: s32) -> s32 #foreign libc "raise";
c_getenv :: (name: *u8) -> *u8 #foreign libc "getenv";
c_isatty :: (fd: s32) -> s32 #foreign libc "isatty";
c_access :: (path: *u8, mode: s32) -> s32 #foreign libc "access";
c_strerror :: (code: s32) -> *u8 #foreign libc "strerror";
c_sigemptyset :: (set: *Sigset) -> s32 #foreign libc "sigemptyset";
c_sigaddset :: (set: *Sigset, signal: s32) -> s32 #foreign libc "sigaddset";
c_pthread_sigmask :: (how: s32, set: *Sigset, old: *Sigset) -> s32 #foreign libc "pthread_sigmask";
c_posix_spawn :: (pid: *s32, path: *u8, actions: *Spawn_File_Actions, attributes: *Spawn_Attributes, argv: **u8, envp: **u8) -> s32 #foreign libc "posix_spawn";
c_posix_spawn_file_actions_init :: (actions: *Spawn_File_Actions) -> s32 #foreign libc "posix_spawn_file_actions_init";
c_posix_spawn_file_actions_destroy :: (actions: *Spawn_File_Actions) -> s32 #foreign libc "posix_spawn_file_actions_destroy";
c_posix_spawn_file_actions_adddup2 :: (actions: *Spawn_File_Actions, fd: s32, new_fd: s32) -> s32 #foreign libc "posix_spawn_file_actions_adddup2";
c_posix_spawn_file_actions_addchdir_np :: (actions: *Spawn_File_Actions, path: *u8) -> s32 #foreign libc "posix_spawn_file_actions_addchdir_np";
c_posix_spawnattr_init :: (attributes: *Spawn_Attributes) -> s32 #foreign libc "posix_spawnattr_init";
c_posix_spawnattr_destroy :: (attributes: *Spawn_Attributes) -> s32 #foreign libc "posix_spawnattr_destroy";
c_posix_spawnattr_setsigmask :: (attributes: *Spawn_Attributes, set: *Sigset) -> s32 #foreign libc "posix_spawnattr_setsigmask";
c_posix_spawnattr_setsigdefault :: (attributes: *Spawn_Attributes, set: *Sigset) -> s32 #foreign libc "posix_spawnattr_setsigdefault";
c_posix_spawnattr_setflags :: (attributes: *Spawn_Attributes, flags: s16) -> s32 #foreign libc "posix_spawnattr_setflags";
c_posix_spawnattr_setpgroup :: (attributes: *Spawn_Attributes, group: s32) -> s32 #foreign libc "posix_spawnattr_setpgroup";
