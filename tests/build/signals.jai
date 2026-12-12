// Tests build_new/signals.jai, the only code in the build that can end a process by its ID. It sends no signal:
//
//     jaic tests/build/signals.jai       what it decides, on IDs that may and mayn't be signalled
//
// In check.py's copy of the build, whose one call that sends a signal has been replaced by one that records it, it also starts processes and looks at what would be signalled.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";
#load "../../build_new/text.jai";
#load "../../build_new/disk.jai";
#load "../../build_new/signals.jai";

#run {
    set_build_options_dc(.{do_output = false});
    decisions();
    #if OS != .WINDOWS && #exists(SIGNALS_ARE_RECORDED) really();
    print("DONE signals: % checks, % failed\n", checks, failures);
    if failures compiler_report("checks failed");
}

checks, failures: int;

check :: (ok: bool, what: string, args: ..Any) {
    checks += 1;
    if ok return;
    failures += 1;
    print("FAIL ");
    print(what, ..args);
    print("\n");
}

decisions :: () {
    own := Own_Ids.{process = 1000, parent = 900, group = 800, parent_group = 700, keeps_children = true};
    for leads: bool.[true, false] {
        for int.[0, 1, -1, -2, -1000, -5000, 1000, 900, 800, 700, LARGEST_ID + 1, 0x7fff_ffff, 0x8000_0000, 0xffff_ffff, 0x1_0000_0000, 0x1_0000_0001, 0x1_0000_1388, -0xffff_ffff, 0x7fff_ffff_ffff_ffff] {
            target, why := signal_target(.{it, leads, false}, own);
            check(target == 0 && why.count > 0, "% isn't signalled: %", it, target);
        }
        for int.[2, 699, 701, 5000, LARGEST_ID] {
            target, why := signal_target(.{it, leads, false}, own);
            check(target == (ifx leads then -it else it) && !why.count, "% is, with its group only if it leads one (%): %", it, leads, target);
            target, why = signal_target(.{it, leads, true}, own);
            check(target == 0 && why.count > 0, "% isn't once it's reaped, as that may be another's", it);
        }
        for Own_Ids.[.{0, 900, 800, 700, true}, .{-1, 900, 800, 700, true}, .{1000, -1, 800, 700, true}, .{1000, 900, -1, 700, true}, .{1000, 900, 800, -1, true}] {
            target, why := signal_target(.{5000, leads, false}, it);
            check(target == 0 && why.count > 0, "nothing is when the build's own IDs aren't known");
        }
    }
    for leads: bool.[true, false] for running: bool.[true, false] {
        p := Started.{5000, leads, false};
        all := with_its_group(p, running);
        targets: [..] int;
        for all { target := signal_target(it, own); array_add(*targets, target); }
        if leads && running check(targets.count == 2 && targets[0] == -5000 && targets[1] == 5000, "one that still runs is ended with its group, and then by itself, as it may have left that: %", targets);
        else                check(targets.count == 1 && targets[0] == (ifx leads then -5000 else 5000), "leads a group %, running %: one signal: %", leads, running, targets);
    }
    // When this program doesn't keep children that have ended, not even its own child is signalled.
    forgets := own;
    forgets.keeps_children = false;
    for leads: bool.[true, false] for int.[2, 5000, LARGEST_ID] {
        target, why := signal_target(.{it, leads, false}, forgets);
        check(target == 0 && holds(why, "SIGCHLD"), "% isn't signalled then (leads a group: %): % %", it, leads, target, why);
    }
    check(children_are_kept(.{true, 0, 0}) && children_are_kept(.{true, 0, 0x1000_0000}), "the default keeps them, whatever other flags there are");
    for Child_Signal.[.{false, 0, 0}, .{true, 1, 0}, .{true, 0x7fff_1234, 0}, .{true, 0, NO_ENDED_CHILDREN}, .{true, 0, NO_ENDED_CHILDREN | 0x1000_0000}, .{true, 1, NO_ENDED_CHILDREN}]
        check(!children_are_kept(it), "nothing else does: %", it);
    nothing: Started;
    target, why := signal_target(nothing, own);
    check(target == 0 && why.count > 0, "nothing is when nothing was started");
    #if OS != .WINDOWS {
        mine := own_ids();
        check(child_signal().known, "what happens here when a child ends can be asked");
        check(mine.process == this_process() && mine.process > 0 && mine.parent >= 0 && mine.group >= 0 && mine.parent_group >= 0, "the build knows its own IDs: %", mine);
        for int.[mine.process, mine.parent, mine.group, mine.parent_group] { target, why = signal_target(.{it, true, false}, mine); check(target == 0 && why.count > 0, "and none of them is signalled: %", it); }
        check(process_is_there(mine.process) && !process_is_there(0) && !process_is_there(-1) && !process_is_there(0x1_0000_0001), "asking whether a process is there");
        for int.[mine.process, mine.parent, 1, 0] if it != 0 check(state_of(it) == .NOT_OURS, "% isn't a child of this build", it);
    }
}

#if OS != .WINDOWS && #exists(SIGNALS_ARE_RECORDED) {
    libc_here :: #system_library "libc";
    environ_here: **u8 #elsewhere libc_here "environ";
    c_posix_spawn_here :: (id: *s32, path: *u8, actions: *void, attributes: *void, arguments: **u8, environment: **u8) -> s32 #foreign libc_here "posix_spawn";
    c_waitpid_here     :: (id: s32, status: *s32, options: s32) -> s32 #foreign libc_here "waitpid";

    really :: () {
        mine := own_ids();
        for int.[0, 1, mine.process, mine.parent, mine.group, mine.parent_group, LARGEST_ID] for leads: bool.[true, false] {
            p := Started.{it, leads, false};
            why := end_started(*p);
            check(why.count > 0 && !recorded_signals.count, "ending % signals nothing: %", it, recorded_signals);
        }
        // Somebody else's process: Jacket's Process has one of its own between this build and what it starts.
        another: Process;
        check(create_process(*another, "sleep", "1"), "starting another");
        p := Started.{another.pid, true, false};
        why := end_started(*p);
        check(why.count > 0 && p.reaped && !recorded_signals.count, "a process that isn't this build's own child isn't signalled: %", recorded_signals);
        deinit(*another);

        // This build's own child, with no group of its own.
        arguments: [4] *u8;
        arguments[0] = temp_c_string("/bin/sh"); arguments[1] = temp_c_string("-c"); arguments[2] = temp_c_string("sleep 1");
        id: s32;
        check(c_posix_spawn_here(*id, arguments[0], null, null, arguments.data, environ_here) == 0 && state_of(id) == .RUNNING, "a child of this build runs");
        p = .{id, false, false};
        why = end_started(*p);
        check(!why.count && recorded_signals.count == 1 && recorded_signals[0] == id, "without a group of its own, only the child is signalled: %", recorded_signals);
        for 1..300 { if state_of(id) != .RUNNING break; sleep_milliseconds(10); }
        check(state_of(id) == .ENDED && state_of(id) == .ENDED, "it has ended, and looking doesn't reap it");
        why = end_started(*p);
        check(!why.count && recorded_signals.count == 2 && recorded_signals[1] == id, "until it's reaped its ID is its own");
        status: s32;
        check(c_waitpid_here(id, *status, 0) == id && state_of(id) == .NOT_OURS, "then it's reaped");
        why = end_started(*p);
        check(why.count > 0 && p.reaped && recorded_signals.count == 2, "and not signalled any more, though nobody said so");
    }
}

main :: () {}
