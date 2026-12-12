// Question: does run_command in #run stop a program that runs past timeout_ms, and say so? The build gives every test a
// timeout. The program would write late.txt after 4 s; with a 1 s timeout it must never appear.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";

ID :: "run_timeout";

#run {
    #if OS == .WINDOWS {
        print("INFO %: not this platform (uses sh), skipped on %\n", ID, OS);
    } else {
        dir := scratch_dir();
        late := tprint("%/late.txt", dir);
        if file_exists(late) file_delete(late);
        start := seconds_since_init();
        result, output, error, timed_out := run_command("sh", "-c", "sleep 4; echo late > late.txt", working_directory = dir,
            capture_and_return_output = true, timeout_ms = 1000);
        seconds := seconds_since_init() - start;
        sleep_milliseconds(5000);
        wrote := file_exists(late);
        good := timed_out && seconds < 3.5 && !wrote;
        print("% %: timeout_reached %, returned before the program would have ended: %, the program went on to finish: %\n",
              ifx good then "PASS" else "FAIL", ID, timed_out, seconds < 3.5, wrote);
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
