// Question: does run_command in #run return all of a program's output when it is larger than a pipe holds (64 KB), on both
// streams? The build captures compilers' and tests' output. The program writes 300,000 bytes to standard error, then
// 300,000 to standard output; a reader that empties only one of them would hang until the timeout.
#import "Basic";
#import "File";
#import "Process";

ID :: "run_large_output";

// Each awk prints 30,000 lines of 10 bytes.
LINES_30000 :: "awk 'BEGIN { for (i = 0; i < 30000; i++) print 123456789 }' >&2; awk 'BEGIN { for (i = 0; i < 30000; i++) print 123456789 }'";

#run {
    #if OS == .WINDOWS {
        print("INFO %: not this platform (uses sh), skipped on %\n", ID, OS);
    } else {
        result, output, error, timed_out := run_command("sh", "-c", LINES_30000,
            working_directory = scratch_dir(), capture_and_return_output = true, timeout_ms = 20_000);
        good := !timed_out && result.exit_code == 0 && output.count == 300_000 && error.count == 300_000;
        print("% %: % bytes of output and % of error arrived, of 300000 each; exit %, timed out %\n",
              ifx good then "PASS" else "FAIL", ID, output.count, error.count, result.exit_code, timed_out);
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
