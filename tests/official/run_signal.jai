// Question: when a program is ended by a signal, does run_command in #run report it in Process_Result.signal? The build tells
// a crashed test from one that exits non-zero this way. The program is a shell that sends itself signal 9 (no core file).
#import "Basic";
#import "File";
#import "Process";

ID :: "run_signal";

#run {
    #if OS == .WINDOWS {
        print("INFO %: not this platform (uses sh), skipped on %\n", ID, OS);
    } else {
        result, output, error, timed_out := run_command("sh", "-c", "kill -9 $$", working_directory = scratch_dir(),
            capture_and_return_output = true, timeout_ms = 20_000);
        if result.signal == 9 print("PASS %: signal 9, exit_code %\n", ID, result.exit_code);
        else print("FAIL %: signal %, exit_code %, timed out %\n", ID, result.signal, result.exit_code, timed_out);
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
