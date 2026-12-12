// Question: does an environment variable set in #run reach a program started with run_command? BUILD_PLAN.md question 2: the
// build would hand its compiler's path to tests in JAI_LIBS_COMPILER. Uses our own #foreign setenv.
#import "Basic";
#import "File";
#import "Process";

ID :: "run_setenv";

#if OS != .WINDOWS {
    libc_for_env :: #system_library "libc";
    our_setenv :: (name: *u8, value: *u8, overwrite: s32) -> s32 #foreign libc_for_env "setenv";
}

#run {
    #if OS == .WINDOWS {
        print("INFO %: not this platform (uses sh), skipped on %\n", ID, OS);
    } else {
        set := our_setenv("JAI_LIBS_PROBE_VARIABLE".data, "handed-down".data, 1);
        result, output, error, timed_out := run_command("sh", "-c", "printf %s \"$JAI_LIBS_PROBE_VARIABLE\"",
            working_directory = scratch_dir(), capture_and_return_output = true, timeout_ms = 20_000);
        if set == 0 && output == "handed-down" print("PASS %: the program saw the variable\n", ID);
        else print("FAIL %: setenv returned %; the program saw % bytes\n", ID, set, output.count);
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
