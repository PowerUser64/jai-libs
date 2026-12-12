// Question: can a workspace write its program and object files to an open folder, named as /proc/<this process>/fd/<number>? On Linux build_new.jai gives the compiler that path, so that a link put in
// the folder's place can't send them elsewhere.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";
#if OS != .WINDOWS  Posix :: #import "POSIX";

ID :: "ws_output_to_open_folder";

#if OS == .LINUX {
    libc_for_open :: #system_library "libc";
    our_open  :: (path: *u8, flags: s32) -> s32 #foreign libc_for_open "open";
}

#run,stallable {
    #if OS != .LINUX {
        print("INFO %: not this platform, skipped on %\n", ID, OS);
    } else {
        dir := scratch_dir();
        n := 1;
        while file_exists(tprint("%/try_%", dir, n)) n += 1;
        base := tprint("%/try_%", dir, n);
        for string.["", "/out", "/out/i"] make_directory_if_it_does_not_exist(tprint("%1%2", base, it));
        folder := our_open(temp_c_string(tprint("%/out", base)), 0);
        given := tprint("/proc/%/fd/%", Posix.getpid(), folder);

        w := compiler_create_workspace("probe_open_folder");
        options := get_build_options(w);
        options.output_executable_name = "hello";
        options.output_path = given;
        options.intermediate_path = tprint("%/i", given);
        set_build_options(options, w);
        compiler_begin_intercept(w);
        add_build_string("#import \"Basic\";\nmain :: () { print(\"built\\n\"); }\n", w);
        good := false;
        while true {
            message := compiler_wait_for_message();
            if message.workspace != w continue;
            if message.kind == .COMPLETE { good = (cast(*Message_Complete) message).error_code == .NONE; break; }
        }
        compiler_end_intercept(w);
        exe := tprint("%/out/hello", base);
        there := file_exists(exe);
        output := "";
        if there { result, out := run_command(exe, capture_and_return_output = true, timeout_ms = 20_000); output = out; }
        print("% %: built %, the program is in the folder %, ran %\n", ifx good && there && output == "built\n" then "PASS" else "FAIL", ID, good, there, output == "built\n");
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

main :: () {}
