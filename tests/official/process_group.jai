// Question: can a program lead a process group of its own, with setpgid declared by #foreign, and can #run then end it and what it started with kill on the
// negative ID? build_new.jai stops a test's children so when it times out. What it signals is the group of a process that it started, and only after the checks below.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";

ID :: "process_group";

#if OS != .WINDOWS {
    libc_for_groups :: #system_library "libc";
    our_setpgid :: (process: s32, group: s32) -> s32 #foreign libc_for_groups "setpgid";
    our_getpgid :: (process: s32) -> s32 #foreign libc_for_groups "getpgid";
    our_getpid  :: () -> s32 #foreign libc_for_groups "getpid";
    our_getppid :: () -> s32 #foreign libc_for_groups "getppid";
    our_kill    :: (process: s32, signal: s32) -> s32 #foreign libc_for_groups "kill";
}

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

// The number that `text` is, or -1 if it's anything but that: digits only, no leading zero, at most 7 of them.
exact_number :: (text: string) -> s64 {
    if text.count < 1 || text.count > 7 || text[0] == #char "0" return -1;
    value: s64 = 0;
    for i: 0..text.count-1 {
        if text[i] < #char "0" || text[i] > #char "9" return -1;
        value = value * 10 + cast(s64) (text[i] - #char "0");
    }
    return value;
}

// The group to signal, and why not if it may not be. `member_group` is the group that the second shell is in now, or -1.
group_to_signal :: (text: string, member_group: s64, own: Own) -> id: s64, reason: string {
    id := exact_number(text);
    if id < 0 return 0, "the file isn't exactly a process ID";
    reason := refusal(id, own);
    if reason.count return 0, reason;
    if member_group != id return 0, "the shell that was started there isn't running in that group";
    return id, "";
}

group_guard_works :: () -> bool {
    if !guard_works() return false;
    own := Own.{1000, 900, 800, 700};
    for string.["", "0", "1", "-1", "-5000", "1000", "900", "800", "700", "4194305", "4294967297", "05000", "5000 ", " 5000", "5000\n", "5000x", "+5000", "5e3", "99999999999999999999"] {
        for group: s64.[-1, 0, 1, 1000, 5000, exact_number(it)] {
            id, reason := group_to_signal(it, group, own);
            if id != 0 || !reason.count return false;
        }
    }
    for s64.[-1, 0, 1, 800, 5001] { id, reason := group_to_signal("5000", it, own); if id != 0 || !reason.count return false; }
    id, reason := group_to_signal("5000", 5000, own);
    return id == 5000 && !reason.count;
}

main :: () {
    #if OS == .WINDOWS {
        print("INFO %: not this platform, skipped on %\n", ID, OS);
    } else {
        args := get_command_line_arguments();
        dir := scratch_dir();
        if args.count == 3 && args[1] == "child" {
            // Only as the leader of a group of its own does it say its ID, and start the shell.
            me := our_getpid();
            if our_setpgid(0, 0) != 0 || our_getpgid(0) != me return;
            write_entire_file(args[2], tprint("%", formatInt(me)));
            // A shell that starts another and waits. The second says its ID, and would leave a file behind after 3 seconds. Whatever ends this program or the first
            // shell, as Jacket's run_command does, doesn't reach the second: only the group's signal does.
            run_command("sh", "-c", tprint("sh -c 'echo $$ > \"%1.shell\"; sleep 3; echo late > \"%1.late\"' & wait", args[2]));
            return;
        }
        print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
        if !group_guard_works() { print("FAIL %: nothing was signalled: the check of process IDs lets a bad one through here\n", ID); return; }
        n := 1;
        while file_exists(tprint("%/try_%", dir, n)) n += 1;
        file := tprint("%/try_%", dir, n);
        result, output, error, timed_out := run_command(args[0], "child", file, capture_and_return_output = true, timeout_ms = 1000);
        own: Own;
        own.process = our_getpid();
        own.parent = our_getppid();
        own.group = our_getpgid(0);
        own.parent_group = our_getpgid(our_getppid());
        id: s64 = 0;
        reason := "the child didn't run until its time was up";
        if timed_out {
            text, shell_text: string;
            if file_exists(file)                   text = read_entire_file(file);
            if file_exists(tprint("%.shell", file)) shell_text = read_entire_file(tprint("%.shell", file));
            if shell_text.count && shell_text[shell_text.count-1] == #char "\n" shell_text.count -= 1;
            shell := exact_number(shell_text);
            member_group: s64 = -1;
            if shell >= 2 && shell <= LARGEST_ID member_group = our_getpgid(cast(s32) shell);
            id, reason = group_to_signal(text, member_group, own);
        }
        if reason.count { print("FAIL %: timed out %, and nothing was signalled: %\n", ID, timed_out, reason); return; }
        ended := our_kill(cast(s32) -id, 9) == 0;
        sleep_milliseconds(4000);
        late := file_exists(tprint("%.late", file));
        print("% %: timed out %, the group was signalled %, what its child would have written later is there: % (false wanted)\n", ifx timed_out && ended && !late then "PASS" else "FAIL", ID, timed_out, ended, late);
    }
}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

scratch_dir :: () -> string {
    out := tprint("%.out", here());
    make_directory_if_it_does_not_exist(out);
    dir := tprint("%/%", out, ID);
    make_directory_if_it_does_not_exist(dir);
    return dir;
}
