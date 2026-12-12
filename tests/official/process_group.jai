// Question: can a program lead a process group of its own, with setpgid declared by #foreign, and can #run then end it and what it started with kill on the
// negative ID? build_new.jai stops a test's children so when it times out. The program is a shell started by this one; nothing else is signalled.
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
    our_kill    :: (process: s32, signal: s32) -> s32 #foreign libc_for_groups "kill";
}

main :: () {
    #if OS == .WINDOWS {
        print("INFO %: not this platform, skipped on %\n", ID, OS);
    } else {
        args := get_command_line_arguments();
        dir := scratch_dir();
        if args.count == 3 && args[1] == "child" {
            our_setpgid(0, 0);
            write_entire_file(args[2], tprint("%", our_getpid()));
            // A shell that would leave a file behind after 3 seconds, and this program waiting for it.
            run_command("sh", "-c", tprint("sleep 3; echo late > '%.late'", args[2]));
            return;
        }
        print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
        n := 1;
        while file_exists(tprint("%/try_%", dir, n)) n += 1;
        file := tprint("%/try_%", dir, n);
        result, output, error, timed_out := run_command(args[0], "child", file, capture_and_return_output = true, timeout_ms = 1000);
        text, ok := read_entire_file(file);
        id, parsed := string_to_int(text);
        ended := false;
        if ok && parsed && id > 1 && our_getpgid(our_getpid()) != cast(s32) id ended = our_kill(cast(s32) -id, 9) == 0;
        sleep_milliseconds(4000);
        late := file_exists(tprint("%.late", file));
        print("% %: timed out %, the group % was signalled %, what its child would have written later is there: % (false wanted)\n", ifx timed_out && ended && !late then "PASS" else "FAIL", ID, timed_out, ifx id > 1 then "named" else "not named", ended, late);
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
