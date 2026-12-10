// SPDX-License-Identifier: MIT
// The Linux and macOS side: processes with posix_spawn, pipes, files, the environment and the working directory.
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

os_pipe :: () -> read_end: Fd, write_end: Fd, error: string {
    fds: [2] s32;
    if c_pipe(*fds) != 0 return INVALID_FD, INVALID_FD, tprint("pipe: %", os_error_text());
    for fds c_fcntl(it, F_SETFD, cast(s32) FD_CLOEXEC);
    return fds[0], fds[1], "";
}

os_close :: (fd: *Fd) {
    if fd.* >= 0 c_close(fd.*);
    fd.* = INVALID_FD;
}

// -1 on error, 0 at the end.
os_read :: (fd: Fd, buffer: *u8, count: int) -> int {
    while true {
        n := c_read(fd, buffer, cast(u64) count);
        if n < 0 && errno() == EINTR continue;
        return n;
    }
    return -1;
}

// As os_read, but ends (with -1) once `stop` is set. It waits in poll, so it never blocks in read and the check comes
// around often enough for someone waiting on a kill.
os_read_stoppable :: (fd: Fd, buffer: *u8, count: int, stop: *bool) -> int {
    if !stop return os_read(fd, buffer, count);
    item := Poll_Fd.{fd = fd, events = POLLIN};
    while true {
        if stop.* return -1;
        ready := c_poll(*item, 1, POLL_TICK_MS);
        if ready < 0 && errno() != EINTR return -1;
        if ready > 0 return os_read(fd, buffer, count);
    }
    return -1;
}

// For the write end of a pipe only this program holds, written with os_write_all_stoppable. Never for a handle shared
// with anything else: the flag belongs to the open pipe end.
os_prepare_stoppable_write :: (fd: Fd) {
    flags := c_fcntl(fd, F_GETFL);
    if flags >= 0 c_fcntl(fd, F_SETFL, flags | O_NONBLOCK);
}

// As os_write_all, but gives up (false) once `stop` is set. On a descriptor without O_NONBLOCK it's os_write_all.
os_write_all_stoppable :: (fd: Fd, data: *u8, count: int, stop: *bool) -> bool {
    done := 0;
    item := Poll_Fd.{fd = fd, events = POLLOUT};
    while done < count {
        n := c_write(fd, data + done, cast(u64) (count - done));
        if n >= 0 { done += n; continue; }
        code := errno();
        if code == EINTR continue;
        if code != EAGAIN return false;
        if stop && stop.* return false;
        c_poll(*item, 1, POLL_TICK_MS);
    }
    return true;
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

os_open_read :: (path: string) -> Fd, error: string {
    fd := c_open(temp_c_string(path), O_RDONLY | O_CLOEXEC);
    if fd < 0 return INVALID_FD, tprint("can't open % for reading: %", path, os_error_text());
    return fd, "";
}

os_open_write :: (path: string, append: bool) -> Fd, error: string {
    flags: s32 = O_WRONLY | O_CREAT | O_CLOEXEC;
    if append flags |= O_APPEND; else flags |= O_TRUNC;
    fd := c_open(temp_c_string(path), flags, cast(s32) 438);   // 0666, less the umask
    if fd < 0 return INVALID_FD, tprint("can't open % for writing: %", path, os_error_text());
    return fd, "";
}

os_open_null :: (for_writing: bool) -> Fd, error: string {
    if for_writing return os_open_write("/dev/null", false);
    return os_open_read("/dev/null");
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
    c_posix_spawn_file_actions_init(*actions);
    defer c_posix_spawn_file_actions_destroy(*actions);
    c_posix_spawnattr_init(*attributes);
    defer c_posix_spawnattr_destroy(*attributes);

    // The child starts with no blocked signals and with SIGPIPE back at its default, so `yes | head` ends as it does in a shell.
    empty: Sigset;
    c_sigemptyset(*empty);
    defaults: Sigset;
    c_sigemptyset(*defaults);
    c_sigaddset(*defaults, SIGPIPE);
    c_posix_spawnattr_setsigmask(*attributes, *empty);
    c_posix_spawnattr_setsigdefault(*attributes, *defaults);
    flags: s16 = POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF;
    if group {
        // Done by the system before the child runs, so no process it starts can be missed. A zombie first stage
        // still names the group, since it isn't reaped until `wait`.
        flags |= POSIX_SPAWN_SETPGROUP;
        c_posix_spawnattr_setpgroup(*attributes, group.id);
    }
    c_posix_spawnattr_setflags(*attributes, flags);

    // dup2 onto the same number is a no-op that would leave close-on-exec set, so the parent's own 0, 1 and 2 are
    // simply inherited.
    if stdin != 0 c_posix_spawn_file_actions_adddup2(*actions, stdin, 0);
    if stdout != 1 c_posix_spawn_file_actions_adddup2(*actions, stdout, 1);
    if stderr != 2 c_posix_spawn_file_actions_adddup2(*actions, stderr, 2);
    if directory c_posix_spawn_file_actions_addchdir_np(*actions, temp_c_string(directory));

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
    code := c_posix_spawn(*pid, temp_c_string(program), *actions, *attributes, c_argv.data, envp);
    if code != 0 return .{}, os_error_text(code);
    if group && group.id == 0 {
        group.id = pid;
        remember_group(pid);
    }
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

// Whether the process has ended, leaving it to os_wait to collect it.
os_has_ended :: (process: *Os_Process) -> bool {
    if process.pid <= 0 return true;
    info: [128] u8;   // a siginfo_t: its first field is si_signo, left at 0 when nothing has ended yet
    if c_waitid(P_PID, cast(u32) process.pid, info.data, WEXITED | WNOHANG | WNOWAIT) != 0 return errno() != EINTR;
    return (cast(*s32) info.data).* != 0;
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

os_set_env :: (name: string, value: string) -> bool {
    return c_setenv(temp_c_string(name), temp_c_string(value), 1) == 0;
}

os_unset_env :: (name: string) -> bool {
    return c_unsetenv(temp_c_string(name)) == 0;
}

os_get_env :: (name: string) -> string, found: bool {
    value := c_getenv(temp_c_string(name));
    if !value return "", false;
    return to_string(value), true;
}

// "NAME=value" for every variable, in temporary storage.
os_env_list :: () -> [..] string {
    result: [..] string;
    result.allocator = temp;
    cursor := os_environ();
    while cursor && cursor.* {
        array_add(*result, copy_string(to_string(cursor.*),, temp));
        cursor += 1;
    }
    return result;
}

os_cwd :: () -> string {
    buffer: [4096] u8;
    if !c_getcwd(buffer.data, buffer.count) return "";
    return copy_string(to_string(buffer.data),, temp);
}

os_chdir :: (path: string) -> error: string {
    if c_chdir(temp_c_string(path)) != 0 return tprint("cd %: %", path, os_error_text());
    return "";
}

os_is_tty :: (fd: Fd) -> bool { return c_isatty(fd) == 1; }

os_symlink :: (target: string, link: string) -> error: string {
    if c_symlink(temp_c_string(target), temp_c_string(link)) != 0 return tprint("ln -s % %: %", target, link, os_error_text());
    return "";
}

os_read_link :: (path: string) -> string, is_link: bool {
    buffer: [4096] u8;
    n := c_readlink(temp_c_string(path), buffer.data, buffer.count);
    if n < 0 return "", false;
    return copy_string(string.{n, buffer.data},, temp), true;
}

// Gives a new copy the source's permissions, less what this process's umask took from the copy when it was created,
// which is what `cp` does. The copy's read bits stand in for the umask's execute bits.
os_copy_mode :: (from: string, to: string) {
    source, copy: POSIX.stat_t;
    if POSIX.stat(temp_c_string(from), *source) != 0 || POSIX.stat(temp_c_string(to), *copy) != 0 return;
    allowed := copy.st_mode | ((copy.st_mode & 0x124) >> 2);
    c_chmod(temp_c_string(to), cast(Mode_T) (source.st_mode & allowed & 0xfff));
}

os_chmod :: (path: string, mode: u32) -> error: string {
    if c_chmod(temp_c_string(path), cast(Mode_T) mode) != 0 return tprint("chmod % %: %", formatInt(mode, base = 8), path, os_error_text());
    return "";
}

os_realpath :: (path: string) -> string, error: string {
    buffer: [4096] u8;
    if !c_realpath(temp_c_string(path), buffer.data) return "", tprint("realpath %: %", path, os_error_text());
    return copy_string(to_string(buffer.data),, temp), "";
}

os_is_executable :: (path: string) -> bool {
    return c_access(temp_c_string(path), X_OK) == 0;
}

os_executable_suffixes :: () -> [] string { return .[""]; }

os_temp_base :: () -> string {
    value, found := os_get_env("TMPDIR");
    if found && value return value;
    return "/tmp";
}

os_make_temp_dir :: (prefix: string) -> string, error: string {
    template := tprint("%/%XXXXXX\0", trim_right(os_temp_base(), "/"), prefix);
    if !c_mkdtemp(template.data) return "", tprint("mkdtemp: %", os_error_text());
    return to_string(template.data), "";
}

os_home :: () -> string {
    value, found := os_get_env("HOME");
    return value;
}

os_set_modification_time_to_now :: (path: string) -> bool {
    return c_utimes(temp_c_string(path), null) == 0;
}

// Local time: year, month (1-12), day, hour, minute, second, weekday (0 = Sunday), offset from UTC in seconds.
os_local_time :: (unix_seconds: s64) -> [8] int {
    t := unix_seconds;
    tm: Tm;
    c_localtime_r(*t, *tm);
    return .[tm.year + 1900, tm.mon + 1, tm.mday, tm.hour, tm.min, tm.sec, tm.wday, tm.gmtoff];
}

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

// Runs in a signal handler: no context, and only calls that are safe there. The signal is delivered again with its
// default action once this returns, so this program ends just as it would have.
forward_signal :: (signal: s32) #c_call {
    i := 0;
    while i < live_groups.count {
        id := live_groups[i];
        if id > 0 { c_kill(-id, signal); c_kill(-id, SIGCONT); }
        i += 1;
    }
    c_signal(signal, null);
    c_raise(signal);
}

// Only signals still at their default action: a program with its own handler has its own plan, and an ignored signal
// (nohup) should stay ignored.
forward_signals_once :: () {
    if !compare_and_swap(*signals_forwarded, 0, 1) return;
    for signal: s32.[SIGHUP, SIGINT, SIGQUIT, SIGTERM] {
        before := c_signal(signal, forward_signal);
        if before != null c_signal(signal, before);
    }
}

#if OS == .MACOS {
    errno :: () -> s32 { return c_error().*; }
    c_error :: () -> *s32 #foreign libc "__error";
    os_environ :: () -> **u8 { return c_ns_get_environ().*; }
    c_ns_get_environ :: () -> ***u8 #foreign libc "_NSGetEnviron";
    Sigset :: u32;
    Mode_T :: u16;
    Spawn_File_Actions :: *void;
    Spawn_Attributes :: *void;
    SIG_BLOCK :: 1;
    F_SETNOSIGPIPE :: 73;
    O_CREAT :: 0x200; O_TRUNC :: 0x400; O_APPEND :: 0x8; O_CLOEXEC :: 0x1000000; O_NONBLOCK :: 0x4;
    EINTR :: 4;
    EAGAIN :: 35;
    SIGCONT :: 19;
    WNOWAIT :: 0x20;
    Nfds :: u32;
    Tm :: struct { sec, min, hour, mday, mon, year, wday, yday, isdst: s32; gmtoff: s64; zone: *u8; }
} else {
    errno :: () -> s32 { return c_errno_location().*; }
    c_errno_location :: () -> *s32 #foreign libc "__errno_location";
    os_environ :: () -> **u8 { return environ; }
    environ: **u8 #elsewhere libc;
    Sigset :: struct { bits: [16] u64; }
    Mode_T :: u32;
    Spawn_File_Actions :: struct { opaque: [10] u64; }    // 80 bytes in glibc
    Spawn_Attributes :: struct { opaque: [42] u64; }      // 336 bytes in glibc
    SIG_BLOCK :: 0;
    O_CREAT :: 0x40; O_TRUNC :: 0x200; O_APPEND :: 0x400; O_CLOEXEC :: 0x80000; O_NONBLOCK :: 0x800;
    EINTR :: 4;
    EAGAIN :: 11;
    SIGCONT :: 18;
    WNOWAIT :: 0x0100_0000;
    Nfds :: u64;
    Tm :: struct { sec, min, hour, mday, mon, year, wday, yday, isdst: s32; gmtoff: s64; zone: *u8; }
}

O_RDONLY :: 0;
O_WRONLY :: 1;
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
X_OK :: 1;
POLLIN :: 0x1;
POLLOUT :: 0x4;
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
Signal_Handler :: #type (signal: s32) #c_call;
c_signal :: (signal: s32, handler: Signal_Handler) -> Signal_Handler #foreign libc "signal";
c_raise :: (signal: s32) -> s32 #foreign libc "raise";
c_setenv :: (name: *u8, value: *u8, overwrite: s32) -> s32 #foreign libc "setenv";
c_unsetenv :: (name: *u8) -> s32 #foreign libc "unsetenv";
c_getenv :: (name: *u8) -> *u8 #foreign libc "getenv";
c_getcwd :: (buffer: *u8, size: u64) -> *u8 #foreign libc "getcwd";
c_chdir :: (path: *u8) -> s32 #foreign libc "chdir";
c_isatty :: (fd: s32) -> s32 #foreign libc "isatty";
c_symlink :: (target: *u8, link: *u8) -> s32 #foreign libc "symlink";
c_readlink :: (path: *u8, buffer: *u8, size: u64) -> s64 #foreign libc "readlink";
c_chmod :: (path: *u8, mode: Mode_T) -> s32 #foreign libc "chmod";
c_realpath :: (path: *u8, resolved: *u8) -> *u8 #foreign libc "realpath";
c_access :: (path: *u8, mode: s32) -> s32 #foreign libc "access";
c_mkdtemp :: (template: *u8) -> *u8 #foreign libc "mkdtemp";
c_utimes :: (path: *u8, times: *void) -> s32 #foreign libc "utimes";
c_localtime_r :: (t: *s64, result: *Tm) -> *Tm #foreign libc "localtime_r";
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
