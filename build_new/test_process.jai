// Running one test's program: how it starts, how long it may take, and how what it started is ended with it.
//
// On Linux and macOS the build starts it itself, with posix_spawn, and not with Process, for three reasons. The test leads a process group of its own from its first moment, or isn't started, so there's
// no time in which it has none. The build has its ID from starting it, and nothing else ever says what's signalled. And it's reaped here, after its group was ended: until a process is reaped nobody else
// gets its ID, so the group can't be another's. (Jacket's Process reaps it at once, in a process of its own.)
//
// What it prints goes to two files in this run's folder, so what it leaves running can't hold it up.
//
// On Windows it's run_command, and the test puts itself in a job: testing/jai_libs_testing/process.jai.

Ended :: struct {
    how: enum { NOT_STARTED; EXITED; SIGNALED; };
    code: s32;            // the exit code, or the signal
    output, error: string;
    timed_out: bool;
}

// `number` names the test's files in this run's folder. A `timeout_s` of 0 is none.
run_test_program :: (number: string, folder: string, timeout_s: int, command: [] string) -> Ended {
    ended: Ended;
    #if OS == .WINDOWS {
        result, output, error, timed_out := run_command(..command, working_directory = folder, capture_and_return_output = true, timeout_ms = ifx timeout_s then timeout_s * 1000 else -1);
        if result.type == .FAILED_TO_LAUNCH return ended;
        ended.how = .EXITED;
        ended.code = result.exit_code;
        ended.output = output;
        ended.error = error;
        ended.timed_out = timed_out;
    } else {
        printed, printed_errors := tprint("%-stdout.txt", number), tprint("%-stderr.txt", number);
        for string.[printed, printed_errors] { problem := write_file(this_run, it, ""); if problem.count { print("%\n", problem); return ended; } }
        started := start_in_own_group(folder, path_of(this_run, printed), path_of(this_run, printed_errors), command);
        if !started.id return ended;
        deadline := seconds_since_init() + timeout_s;
        state := Child_State.RUNNING;
        pause: s32 = 1;
        while true {
            state = state_of(started.id);
            if state != .RUNNING break;
            if timeout_s && seconds_since_init() > deadline { ended.timed_out = true; break; }
            sleep_milliseconds(pause);
            if pause < 10 pause += 1;
        }
        // Before it's reaped. If it's still running this ends it, and otherwise only what it left.
        why_not := end_started(*started);
        if why_not.count print("note  what the test may have left running goes on: %\n", why_not);
        if why_not.count && state == .RUNNING { ended.how = .SIGNALED; return ended; }   // waiting for it could take for ever
        status: s32;
        INTERRUPTED :: 4;
        while c_waitpid(cast(s32) started.id, *status, 0) < 0 && Posix.errno() == INTERRUPTED {}
        started.reaped = true;
        signal := status & 0x7f;
        ended.how = ifx signal then .SIGNALED else .EXITED;
        ended.code = ifx signal then signal else (status >> 8) & 0xff;
        if state == .NOT_OURS { ended.how = .SIGNALED; ended.code = 0; }   // somebody else reaped it, and how it ended is lost
        ended.output = text_printed(printed);
        ended.error  = text_printed(printed_errors);
    }
    return ended;
}

#if OS != .WINDOWS {

#scope_file

text_printed :: (name: string) -> string {
    text, ok := read_entire_file(path_of(this_run, name));
    return ifx ok then text else "(a file that can't be read)";
}

// The program is an absolute path. Both files are there already. It gets what's in this build's environment, and nothing to read.
start_in_own_group :: (folder: string, printed: string, printed_errors: string, command: [] string) -> Started {
    started: Started;
    actions, attributes: [64] u64;   // glibc's are 80 and 336 bytes, macOS's a pointer each
    signals: [16] u64;               // a sigset_t: 128 bytes on Linux, 4 on macOS
    if c_posix_spawn_file_actions_init(actions.data) return started;
    defer c_posix_spawn_file_actions_destroy(actions.data);
    if c_posix_spawnattr_init(attributes.data) return started;
    defer c_posix_spawnattr_destroy(attributes.data);

    WRITE_ONLY :: 1;
    #if OS == .MACOS AT_THE_END :: 8;
    else             AT_THE_END :: 0x400;   // O_APPEND
    problems: s32;
    problems |= c_posix_spawn_file_actions_addopen(actions.data, 0, temp_c_string("/dev/null"), 0, 0);
    problems |= c_posix_spawn_file_actions_addopen(actions.data, 1, temp_c_string(printed), WRITE_ONLY | AT_THE_END, 0);
    problems |= c_posix_spawn_file_actions_addopen(actions.data, 2, temp_c_string(printed_errors), WRITE_ONLY | AT_THE_END, 0);

    // A compiler may ignore SIGPIPE or block signals, and what it starts would too.
    NEW_GROUP :: 2;
    USUAL_SIGNALS :: 4;
    SIGNAL_MASK :: 8;
    #if OS == .MACOS NOTHING_ELSE_OPEN :: 0x4000;   // POSIX_SPAWN_CLOEXEC_DEFAULT
    else             NOTHING_ELSE_OPEN :: 0;
    BROKEN_PIPE :: 13;
    problems |= c_sigemptyset(signals.data);
    problems |= c_posix_spawnattr_setsigmask(attributes.data, signals.data);
    problems |= c_sigaddset(signals.data, BROKEN_PIPE);
    problems |= c_posix_spawnattr_setsigdefault(attributes.data, signals.data);
    problems |= c_posix_spawnattr_setpgroup(attributes.data, 0);   // its own ID
    problems |= c_posix_spawnattr_setflags(attributes.data, NEW_GROUP | USUAL_SIGNALS | SIGNAL_MASK | NOTHING_ELSE_OPEN);
    if problems return started;

    arguments: [..] *u8;
    for command array_add(*arguments, temp_c_string(it));
    array_add(*arguments, null);
    defer array_free(arguments);

    // posix_spawn has no folder to start in that every system has.
    before := copy_string(get_working_directory());
    set_working_directory(folder);
    defer set_working_directory(before);
    id: s32;
    if c_posix_spawn(*id, arguments[0], actions.data, attributes.data, arguments.data, this_environment()) return started;
    started.id = id;
    started.leads_group = true;   // it was asked for, and the process wouldn't have started without
    return started;
}

#if OS == .MACOS this_environment :: () -> **u8 { return c_NSGetEnviron().*; }
else             this_environment :: () -> **u8 { return environ; }

libc_for_tests :: #system_library "libc";
#if OS == .MACOS c_NSGetEnviron :: () -> ***u8 #foreign libc_for_tests "_NSGetEnviron";
else             environ: **u8 #elsewhere libc_for_tests;
c_posix_spawn                      :: (id: *s32, path: *u8, actions: *void, attributes: *void, arguments: **u8, environment: **u8) -> s32 #foreign libc_for_tests "posix_spawn";
c_posix_spawn_file_actions_init    :: (actions: *void) -> s32 #foreign libc_for_tests "posix_spawn_file_actions_init";
c_posix_spawn_file_actions_destroy :: (actions: *void) -> s32 #foreign libc_for_tests "posix_spawn_file_actions_destroy";
c_posix_spawn_file_actions_addopen :: (actions: *void, descriptor: s32, path: *u8, flags: s32, mode: u32) -> s32 #foreign libc_for_tests "posix_spawn_file_actions_addopen";
c_posix_spawnattr_init             :: (attributes: *void) -> s32 #foreign libc_for_tests "posix_spawnattr_init";
c_posix_spawnattr_destroy          :: (attributes: *void) -> s32 #foreign libc_for_tests "posix_spawnattr_destroy";
c_posix_spawnattr_setflags         :: (attributes: *void, flags: s16) -> s32 #foreign libc_for_tests "posix_spawnattr_setflags";
c_posix_spawnattr_setpgroup        :: (attributes: *void, group: s32) -> s32 #foreign libc_for_tests "posix_spawnattr_setpgroup";
c_posix_spawnattr_setsigmask       :: (attributes: *void, signals: *void) -> s32 #foreign libc_for_tests "posix_spawnattr_setsigmask";
c_posix_spawnattr_setsigdefault    :: (attributes: *void, signals: *void) -> s32 #foreign libc_for_tests "posix_spawnattr_setsigdefault";
c_sigemptyset                      :: (signals: *void) -> s32 #foreign libc_for_tests "sigemptyset";
c_sigaddset                        :: (signals: *void, signal: s32) -> s32 #foreign libc_for_tests "sigaddset";
c_waitpid                          :: (id: s32, status: *s32, options: s32) -> s32 #foreign libc_for_tests "waitpid";

}
