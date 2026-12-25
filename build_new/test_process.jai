// Running one test's program: how it starts, how long it may take, and how what it started is ended with it. The test runner does this, a compiled program,
// and on Jacket the build starts the runner and the archive tool with it in #run: see start.jai.
//
// On Linux and macOS it's started here, with posix_spawn, and not with Process, for three reasons. The test leads a process group of its own from its first moment, or isn't started, so there's
// no time in which it has none. Its ID comes from starting it, and nothing else ever says what's signalled. And it's reaped here, after its group was ended: until a process is reaped nobody else
// gets its ID, so the group can't be another's. (Jacket's Process reaps it at once, in a process of its own.)
//
// What it prints goes to two files that the build has made, so what it leaves running can't hold it up.
//
// On Windows it's run_command, and the test puts itself in a job: testing/jai_libs_testing/process.jai.
//
// run_in_this_group is the other way, for a build script (source.jai): it stays in the build's group, so Ctrl-C stops it with the build, and prints where the build does, as it goes.
//
// Everything here can be used from several threads at once. What's started gets this program's working folder.
//
// Whoever loads this also loads signals.jai and test_jobs.jai, and imports Basic, File, File_Utilities, Process and POSIX, as Posix.

run_test_program :: (job: Job) -> Ended {
    ended: Ended;
    #if OS == .WINDOWS {
        result, output, error, timed_out := run_command(..job.command, capture_and_return_output = true, timeout_ms = ifx job.timeout_s then job.timeout_s * 1000 else -1);
        if result.type == .FAILED_TO_LAUNCH return ended;
        ended.how = .EXITED;
        ended.code = result.exit_code;
        ended.output = output;
        ended.error = error;
        ended.timed_out = timed_out;
    } else {
        started := start_in_own_group(job);
        if !started.id return ended;
        deadline := seconds_since_init() + job.timeout_s;
        state := Child_State.RUNNING;
        pause: s32 = 1;
        while true {
            state = state_of(started.id);
            if state != .RUNNING break;
            if job.timeout_s && seconds_since_init() > deadline { ended.timed_out = true; break; }
            sleep_milliseconds(pause);
            if pause < 10 pause += 1;
        }
        if job.may_leave_nothing && state == .ENDED ended.left_running = others_stay_in_group(started.id);
        // Before it's reaped. If it's still running this ends it, and otherwise only what it left.
        why_not := end_started(*started);
        if why_not.count ended.note = tprint("what the test may have left running goes on: %", why_not);
        if why_not.count && state == .RUNNING { ended.how = .LOST; return ended; }   // waiting for it could take for ever
        status: s32;
        INTERRUPTED :: 4;
        while c_waitpid(cast(s32) started.id, *status, 0) < 0 && Posix.errno() == INTERRUPTED {}
        started.reaped = true;
        signal := status & 0x7f;
        ended.how = ifx signal then .SIGNALED else .EXITED;
        ended.code = ifx signal then signal else (status >> 8) & 0xff;
        if state == .NOT_OURS { ended.how = .LOST; ended.code = 0; }   // somebody else reaped it
        ended.output = ifx job.output_descriptor then text_in(job.output_descriptor) else text_printed(job.output_file);
        ended.error  = ifx job.error_descriptor  then text_in(job.error_descriptor)  else text_printed(job.error_file);
    }
    return ended;
}

#if OS != .WINDOWS {

// Starts a program in this program's process group, with what this program has as standard output and error, and nothing to read, and waits for it. No time limit, and nothing is ended here:
// a signal to the group, such as Ctrl-C, reaches both. `command[0]` is an absolute path.
run_in_this_group :: (command: [] string) -> Ended {
    ended: Ended;
    job: Job;
    array_add(*job.command, ..command);
    defer array_free(job.command);
    started := start_in_own_group(job, own_group = false);
    if !started.id return ended;
    status: s32;
    INTERRUPTED :: 4;
    while c_waitpid(cast(s32) started.id, *status, 0) < 0 {
        if Posix.errno() != INTERRUPTED { ended.how = .LOST; return ended; }   // somebody else reaped it
    }
    signal := status & 0x7f;
    ended.how = ifx signal then .SIGNALED else .EXITED;
    ended.code = ifx signal then signal else (status >> 8) & 0xff;
    return ended;
}

#scope_file

text_printed :: (path: string) -> string {
    text, ok := read_entire_file(path);
    return ifx ok then text else "(a file that can't be read)";
}

#if OS == .LINUX {
    // A test that crashes, as some do on purpose, isn't over until the system has stored its memory, which can take seconds and look like a time limit. So what this program starts from here on has none stored.
    // The limit is 1 byte and not 0: where dumps go to a program, as systemd has it, the system ignores 0 and makes none for 1. Where they go to a file, 1 is too little for any. A test can raise it for itself.
    no_core_dumps :: () {
        CORE :: 4;          // RLIMIT_CORE
        limits: [2] u64;    // for now, and the most that it can be raised to
        if c_getrlimit(CORE, limits.data) != 0 || limits[1] < 1 return;
        limits[0] = 1;
        c_setrlimit(CORE, limits.data);
    }
}

// Whether a group whose leader has ended has others in it, also after the time that something takes to end that was about to.
others_stay_in_group :: (group: int) -> bool {
    #if OS == .LINUX {
        for 1..40 {
            if !others_in_group(group) return false;
            sleep_milliseconds(50);
        }
        return true;
    } else return false;   // macOS has no such files, and nobody has needed it there yet
}

#if OS == .LINUX {
    others_in_group :: (group: int) -> bool {
        Looking :: struct { group: int; found: bool; }
        looking: Looking;
        looking.group = group;
        visit_files("/proc", false, *looking, (info: *File_Visit_Info, looking: *Looking) {
            id := whole_number(info.short_name);
            if looking.found || id < 1 || id == looking.group return;
            text := text_of_proc_file(tprint("/proc/%/stat", id));
            in_group, running := group_in_stat(text);
            if running && in_group == looking.group looking.found = true;
        }, visit_files = false, visit_directories = true);
        return looking.found;
    }

    // Such a file says that its size is 0.
    text_of_proc_file :: (path: string) -> string {
        space: [1024] u8;
        file := c_fopen_for_stat(temp_c_string(path), temp_c_string("r"));
        if !file return "";
        count := c_fread_for_stat(space.data, 1, space.count, file);
        c_fclose_for_stat(file);
        return tprint("%", to_string(space.data, cast(s64) count));
    }
}

// All of an open file, from its beginning.
text_in :: (file: s32) -> string {
    c_lseek(file, 0, 0);
    b: String_Builder;
    chunk: [16384] u8;
    while true {
        count := c_read_printed(file, chunk.data, chunk.count);
        INTERRUPTED :: 4;
        if count < 0 && Posix.errno() == INTERRUPTED continue;
        if count <= 0 break;
        append(*b, to_string(chunk.data, count));
    }
    return builder_to_string(*b);
}

// It gets what's in this program's environment, and nothing to read. With `own_group` false it stays in this program's group, and prints where this program does.
start_in_own_group :: (job: Job, own_group := true) -> Started {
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
    if own_group {   // otherwise they're this program's
        if job.output_descriptor problems |= c_posix_spawn_file_actions_adddup2(actions.data, job.output_descriptor, 1);
        else                     problems |= c_posix_spawn_file_actions_addopen(actions.data, 1, temp_c_string(job.output_file), WRITE_ONLY | AT_THE_END, 0);
        if job.error_descriptor  problems |= c_posix_spawn_file_actions_adddup2(actions.data, job.error_descriptor, 2);
        else                     problems |= c_posix_spawn_file_actions_addopen(actions.data, 2, temp_c_string(job.error_file), WRITE_ONLY | AT_THE_END, 0);
    }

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
    problems |= c_sigaddset(signals.data, CHILD_ENDED);     // the runner signals only if it has the default: see signals.jai
    problems |= c_posix_spawnattr_setsigdefault(attributes.data, signals.data);
    flags: s16 = USUAL_SIGNALS | SIGNAL_MASK | NOTHING_ELSE_OPEN;
    if own_group {
        problems |= c_posix_spawnattr_setpgroup(attributes.data, 0);   // its own ID
        flags |= NEW_GROUP;
    }
    problems |= c_posix_spawnattr_setflags(attributes.data, flags);
    if problems return started;

    arguments: [..] *u8;
    for job.command array_add(*arguments, temp_c_string(it));
    array_add(*arguments, null);
    defer array_free(arguments);

    #if OS == .LINUX if own_group no_core_dumps();
    id: s32;
    // A name without a slash, such as git, is looked for in PATH. Nothing else goes that way: on macOS posix_spawnp gives a file that isn't a program to /bin/sh, which ends with 0 if it's empty, and otherwise
    // runs what's in it as commands.
    error: s32;
    if find_byte(job.command[0], #char "/") >= 0 error = c_posix_spawn(*id, arguments[0], actions.data, attributes.data, arguments.data, this_environment());
    else                                         error = c_posix_spawnp(*id, arguments[0], actions.data, attributes.data, arguments.data, this_environment());
    if error return started;
    started.id = id;
    started.leads_group = own_group;   // it was asked for, and the process wouldn't have started without
    return started;
}

#if OS == .MACOS this_environment :: () -> **u8 { return c_NSGetEnviron().*; }
else             this_environment :: () -> **u8 { return environ; }

libc_for_tests :: #system_library "libc";
#if OS == .MACOS c_NSGetEnviron :: () -> ***u8 #foreign libc_for_tests "_NSGetEnviron";
else             environ: **u8 #elsewhere libc_for_tests;
#if OS == .LINUX {
    c_fopen_for_stat  :: (path: *u8, mode: *u8) -> *void #foreign libc_for_tests "fopen";
    c_fread_for_stat  :: (data: *void, size: u64, count: u64, file: *void) -> u64 #foreign libc_for_tests "fread";
    c_fclose_for_stat :: (file: *void) -> s32 #foreign libc_for_tests "fclose";
    c_getrlimit       :: (what: s32, limits: *u64) -> s32 #foreign libc_for_tests "getrlimit";
    c_setrlimit       :: (what: s32, limits: *u64) -> s32 #foreign libc_for_tests "setrlimit";
}
c_posix_spawn                      :: (id: *s32, path: *u8, actions: *void, attributes: *void, arguments: **u8, environment: **u8) -> s32 #foreign libc_for_tests "posix_spawn";
c_posix_spawnp                     :: (id: *s32, name: *u8, actions: *void, attributes: *void, arguments: **u8, environment: **u8) -> s32 #foreign libc_for_tests "posix_spawnp";
c_posix_spawn_file_actions_init    :: (actions: *void) -> s32 #foreign libc_for_tests "posix_spawn_file_actions_init";
c_posix_spawn_file_actions_destroy :: (actions: *void) -> s32 #foreign libc_for_tests "posix_spawn_file_actions_destroy";
c_posix_spawn_file_actions_addopen :: (actions: *void, descriptor: s32, path: *u8, flags: s32, mode: u32) -> s32 #foreign libc_for_tests "posix_spawn_file_actions_addopen";
c_posix_spawn_file_actions_adddup2 :: (actions: *void, from: s32, to: s32) -> s32 #foreign libc_for_tests "posix_spawn_file_actions_adddup2";
c_lseek                            :: (file: s32, offset: s64, from: s32) -> s64 #foreign libc_for_tests "lseek";
c_read_printed                     :: (file: s32, data: *void, size: u64) -> s64 #foreign libc_for_tests "read";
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
