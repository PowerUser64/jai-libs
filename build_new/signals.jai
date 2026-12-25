// The only place in the build that can end a process by its ID, or a group of them. tests/build/writes.py fails if anything else sends a signal.
//
// kill(-1) ends every process that the user has, kill(0) ends this program's own group, and an ID that went to another process since ends that one. So an ID is never read from
// anywhere: it comes from starting the process (test_process.jai, in the test runner), and what may be done with it is decided by signal_target, which signals nothing and is tested by itself:
//
//   - this build started the process, as its own child;
//   - it hasn't been reaped. Until then its ID, which is its group's too, can't go to anyone else. The system is asked for that as well, right before;
//   - this program keeps children that have ended until it has asked about them, as is usual: see children_are_kept. Otherwise one could end right after that question, and its number go to another program;
//   - the ID is one that a process can have, and it's not this build's, its parent's, or the group of either;
//   - the group is signalled only if the process was started as the leader of one. Otherwise the process alone is.
//
// On Windows nothing is signalled: a test and what it starts are in a job, which ends them.

Own_Ids :: struct {
    process, parent, group, parent_group: int;
    keeps_children: bool;    // children_are_kept
}

// What the system does here when a child ends. A program gets "ignore it" from whoever started it, such as a shell with `trap '' CHLD`.
Child_Signal :: struct {
    known: bool;
    handler: u64;     // 0 is the usual, 1 is to ignore it, and anything else is a procedure, which could collect children itself
    flags: u32;
}

#if OS == .MACOS { CHILD_ENDED :: 20; NO_ENDED_CHILDREN :: 0x20; FLAGS_AT :: 3; }    // SIGCHLD, SA_NOCLDWAIT, and where struct sigaction has sa_flags, in fours of bytes
else             { CHILD_ENDED :: 17; NO_ENDED_CHILDREN :: 2;    FLAGS_AT :: 34; }

// Whether a child that has ended stays until this program has asked how, so that nobody else gets its number before.
children_are_kept :: (c: Child_Signal) -> bool { return c.known && c.handler == 0 && !(c.flags & NO_ENDED_CHILDREN); }

Started :: struct {
    id: int;            // 0: nothing was started
    leads_group: bool;  // it was the leader of a new group from its first moment
    reaped: bool;       // its ID may be somebody else's by now
}

#if OS == .MACOS LARGEST_ID :: 99_999;
else             LARGEST_ID :: 4_194_304;   // Linux's PID_MAX_LIMIT

// What a signal may be sent to: the negative ID for a group. 0 and why not, if it mayn't. Decides, and does nothing.
signal_target :: (p: Started, own: Own_Ids) -> target: int, why_not: string {
    if own.process < 1 || own.parent < 0 || own.group < 0 || own.parent_group < 0 return 0, "this build's own IDs aren't known";
    if !own.keeps_children return 0, "SIGCHLD isn't at its default in this program, so a child that has ended may be gone already, and its number another program's";
    if !p.id    return 0, "nothing was started";
    if p.reaped return 0, "it has been reaped, so its ID may be another's";
    if p.id < 2 || p.id > LARGEST_ID return 0, "that's no process's ID";
    if p.id == own.process || p.id == own.parent return 0, "that's this build or its parent";
    if p.id == own.group || p.id == own.parent_group return 0, "that's the group of this build or of its parent";
    return ifx p.leads_group then -p.id else p.id, "";
}

// What to end, in this order: the process as it was started, and then without its group, if it had one and is still running.
with_its_group :: (p: Started, running: bool) -> [..] Started {
    all: [..] Started;
    all.allocator = temp;
    array_add(*all, p);
    if running && p.leads_group {
        alone := p;
        alone.leads_group = false;
        array_add(*all, alone);
    }
    return all;
}

#if OS != .WINDOWS {

own_ids :: () -> Own_Ids {
    own: Own_Ids;
    own.process      = c_getpid();
    own.parent       = c_getppid();
    own.group        = c_getpgid(0);
    own.parent_group = c_getpgid(c_getppid());
    own.keeps_children = children_are_kept(child_signal());
    return own;
}

child_signal :: () -> Child_Signal {
    c: Child_Signal;
    now: [64] u32;     // a struct sigaction: 152 bytes on Linux, 16 on macOS
    c.known = c_sigaction(CHILD_ENDED, null, now.data) == 0;      // only asks
    c.handler = (cast(*u64) now.data).*;
    c.flags = now[FLAGS_AT];
    return c;
}

// This program's parent, by its ID. It's another one's when the parent has ended.
parent_process :: () -> int { return c_getppid(); }

// Ends a process that this program started, with its group. One that still runs is ended by its own ID as well, as it may have moved to another group since.
end_started :: (p: *Started) -> why_not: string {
    state := Child_State.NOT_OURS;
    if p.id && !p.reaped {
        state = state_of(p.id);
        if state == .NOT_OURS p.reaped = true;
    }
    for what: with_its_group(p.*, running = state == .RUNNING) {
        target, why_not := signal_target(what, own_ids());
        if why_not.count return why_not;
        send_kill(cast(s32) target);
    }
    return "";
}

Child_State :: enum { NOT_OURS; RUNNING; ENDED; }

// Asks about a child without reaping it: one that has ended keeps its ID.
state_of :: (id: int) -> Child_State {
    ONE_PROCESS :: 1;
    WITHOUT_WAITING :: 1;     // WNOHANG
    THAT_ENDED :: 4;          // WEXITED
    #if OS == .MACOS { LEAVE_IT :: 0x20;        WHOSE :: 3; }   // WNOWAIT, and where siginfo_t has si_pid, in fours of bytes
    else             { LEAVE_IT :: 0x0100_0000; WHOSE :: 4; }
    for 1..100 {
        information: [64] s32;   // siginfo_t is 128 bytes on Linux and 104 on macOS
        if c_waitid(ONE_PROCESS, cast(u32) id, information.data, WITHOUT_WAITING | THAT_ENDED | LEAVE_IT) == 0 return ifx information[WHOSE] == id then Child_State.ENDED else .RUNNING;
        INTERRUPTED :: 4;
        if Posix.errno() != INTERRUPTED return .NOT_OURS;
    }
    return .NOT_OURS;
}

// Whether there's a process with this ID. Signal 0 is none: the system only checks whether one could be sent.
process_is_there :: (id: int) -> bool {
    if id < 1 || id > 0x7fff_ffff return false;
    if c_kill(cast(s32) id, 0) == 0 return true;
    return Posix.errno() != Posix.ESRCH;
}

#scope_file

send_kill :: (target: s32) { c_kill(target, 9); }

libc_for_signals :: #system_library "libc";
c_kill    :: (target: s32, signal: s32) -> s32 #foreign libc_for_signals "kill";
c_getpid  :: () -> s32 #foreign libc_for_signals "getpid";
c_getppid :: () -> s32 #foreign libc_for_signals "getppid";
c_getpgid :: (process: s32) -> s32 #foreign libc_for_signals "getpgid";
c_sigaction :: (signal: s32, new: *void, now: *u32) -> s32 #foreign libc_for_signals "sigaction";
c_waitid  :: (kind: s32, id: u32, information: *s32, options: s32) -> s32 #foreign libc_for_signals "waitid";

}
