// Question: can a build run several programs at once in #run, with create_process, and look at each in turn without waiting? It decides whether
// build_new.jai can run tests in parallel itself. Four shells sleep 1 second each and print 100,000 bytes, more than a pipe holds, on each stream. All
// four must end well, with all their output, in clearly less than 4 seconds. A fifth, which would sleep for 20 seconds, is stopped with kill_process,
// if it started, is seen running, and has an ID that may be signalled. Otherwise it runs to its end.
#import "Basic";
#import "Process";

ID :: "run_parallel";

// ---- May this process ID be signalled? ----
//
// An ID of 0, 1 or less, or one of this program's own, would end processes that aren't this probe's. So the decision is a procedure by itself, and the probe tries it on
// bad IDs first. It signals nothing if one of them isn't refused.

LARGEST_ID :: 4_194_304;  // Linux's, PID_MAX_LIMIT

Own :: struct { process, parent, group, parent_group: s64; }

// Why not, or "" if it may.
refusal :: (id: s64, own: Own) -> string {
    if own.process < 1 || own.parent < 0 || own.group < 0 || own.parent_group < 0 return "this program's own IDs aren't known";
    if id < 2          return "the ID is under 2";
    if id > LARGEST_ID return "the ID is over the largest there is";
    if id == own.process || id == own.parent           return "the ID is this program's or its parent's";
    if id == own.group   || id == own.parent_group     return "the ID is the group of this program or of its parent";
    return "";
}

guard_works :: () -> bool {
    own := Own.{1000, 900, 800, 700};
    for s64.[0, 1, -1, -2, -1000, 1000, 900, 800, 700, 4_194_305, 4_294_967_296, 4_294_967_297, 4_294_967_298, -4_294_967_295, 0x7FFF_FFFF_FFFF_FFFF] if !refusal(it, own).count return false;
    for s64.[2, 1001, 4_194_304] if refusal(it, own).count return false;
    if !refusal(5000, .{-1, 900, 800, 700}).count || !refusal(5000, .{1000, -1, 800, 700}).count return false;
    return refusal(5000, .{1000, 900, -1, 700}).count > 0 && refusal(5000, .{1000, 900, 800, -1}).count > 0;
}

#if OS != .WINDOWS {
    libc_for_ids :: #system_library "libc";
    our_getpid  :: () -> s32 #foreign libc_for_ids "getpid";
    our_getppid :: () -> s32 #foreign libc_for_ids "getppid";
    our_getpgid :: (process: s32) -> s32 #foreign libc_for_ids "getpgid";
}

// The process's ID, if this compiler's Process has a whole number called `pid`.
id_of :: (process: *Process) -> id: s64, offered: bool {
    for (cast(*Type_Info_Struct) type_info(Process)).members {
        if it.name != "pid" || it.type.type != .INTEGER continue;
        at := cast(*u8) process + it.offset_in_bytes;
        if it.type.runtime_size == 4 return (cast(*s32) at).*, true;
        if it.type.runtime_size == 8 return (cast(*s64) at).*, true;
    }
    return 0, false;
}

// Why the process may not be stopped, or "" if it may.
stop_refusal :: (started: bool, running: bool, id: s64, offered: bool, own: Own) -> string {
    if !started return "it didn't start";
    if !running return "it wasn't seen running";
    if offered return refusal(id, own);
    return "";
}

stop_guard_works :: () -> bool {
    if !guard_works() return false;
    own := Own.{1000, 900, 800, 700};
    if !stop_refusal(false, true, 5000, true, own).count || !stop_refusal(false, true, 0, false, own).count return false;
    if !stop_refusal(true, false, 5000, true, own).count || !stop_refusal(true, false, 0, false, own).count return false;
    for s64.[0, 1, -1, 1000, 900, 800, 700, 4_194_305] if !stop_refusal(true, true, it, true, own).count return false;
    return !stop_refusal(true, true, 5000, true, own).count && !stop_refusal(true, true, 0, false, own).count;
}

Child :: struct { process: Process; started: bool; ended: bool; code: s32; out: int; err: int; }

#run,stallable {
    #if OS == .WINDOWS {
        print("INFO %: not this platform (uses sh), skipped on %\n", ID, OS);
    } else {
        COUNT :: 4;
        children: [COUNT] Child;
        start := seconds_since_init();
        for * children it.started = create_process(*it.process, "sh", "-c", "sleep 1; i=0; while [ $i -lt 1000 ]; do printf '%0100d' 7; printf '%0100d' 7 >&2; i=$((i+1)); done; exit 3", capture_and_return_output = true);
        looks := 0;
        running := COUNT;
        while running && seconds_since_init() - start < 15 {
            running = 0;
            looks += 1;
            for * children if it.started && !it.ended {
                out_space, err_space: [4096] u8;
                ok, out_count, err_count := read_from_process(*it.process, out_space, err_space, 1);
                it.out += out_count;
                it.err += err_count;
                known, result := get_process_result(*it.process, 0);
                // What's left in the pipes comes after the end.
                if known && result.type == .EXITED && !out_count && !err_count { it.ended = true; it.code = result.exit_code; }
                else running += 1;
            }
        }
        took := seconds_since_init() - start;
        good := 0;
        for children if it.started && it.ended && it.code == 3 && it.out == 100_000 && it.err == 100_000 good += 1;

        long: Process;
        still_running, killed := false;
        reason := "the check of process IDs lets a bad one through here";
        id_offered := false;
        if stop_guard_works() {
            long_started := create_process(*long, "sleep", "20", capture_and_return_output = true);
            before := seconds_since_init();
            id: s64 = 0;
            own: Own;
            if long_started {
                known, early := get_process_result(*long, 0);
                still_running = known && early.type != .EXITED && early.type != .SIGNALED;
                id, id_offered = id_of(*long);
                own.process = our_getpid();
                own.parent = our_getppid();
                own.group = our_getpgid(0);
                own.parent_group = our_getpgid(our_getppid());
            }
            reason = stop_refusal(long_started, still_running, id, id_offered, own);
            if !reason.count {
                kill_process(*long);
                known2, late := get_process_result(*long, 5000);
                killed = known2 && late.type == .SIGNALED && seconds_since_init() - before < 5;
            }
            if long_started deinit(*long);
        }
        for * children if it.started deinit(*it.process);
        at_once := took < 3;
        print("% %: % of % ended well with all their output, together in % ms (% looks); one that runs on: seen running %, killed % (its ID could be checked: %)%\n", ifx good == COUNT && at_once && still_running && killed then "PASS" else "FAIL",
              ID, good, COUNT, cast(int) (took * 1000), looks, still_running, killed, id_offered, ifx reason.count then tprint("; not stopped: %", reason) else "");
        for children if !it.started || !it.ended || it.code != 3 || it.out != 100_000 || it.err != 100_000
            print("INFO %: one of them: started %, ended %, exit %, % and % bytes\n", ID, it.started, it.ended, it.code, it.out, it.err);
    }
}

main :: () {}
