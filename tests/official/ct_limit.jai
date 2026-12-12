// Question: does compile-time execution have a limit? (Entry 34, UNKNOWN for the official compiler.)
// This metaprogram writes a small file whose #run counts up to 2,000,000,000, stopping itself after 30 seconds, and
// compiles it with a second run of the same compiler (get_path_of_running_executable). Every 10 million steps the loop
// writes its count to .out/ct_limit/progress.txt. When the child compiler exits, this file reads the
// count back and reports the child's exit code, so a limit shows up as a line instead of a failed compile.
// Jacket stops a #run after 10^9 interpreter steps: child exit 1, progress near 990000000.
#import "Basic";
#import "File";
#import "Process";
#import "System";

ID :: "ct_limit";

LOOP :: #string END
#import "Basic";
#import "File";
#run {
    start := seconds_since_init();
    i: s64 = 0;
    acc: u64 = 0;
    stopped_by_time := false;
    while i < 2_000_000_000 {
        acc ^= cast(u64) i;
        acc += 1;
        i += 1;
        if i % 10_000_000 == 0 {
            write_entire_file(PROGRESS, tprint("%", i));
            if seconds_since_init() - start > 30.0 { stopped_by_time = true; break; }
        }
    }
    elapsed := seconds_since_init() - start;
    write_entire_file(PROGRESS, tprint("% done % %", i, ifx stopped_by_time then "time" else "limit", cast(int) elapsed));
}
main :: () {}
END

#run {
    dir := scratch_dir();
    progress := tprint("%/progress.txt", dir);
    if file_exists_here(progress) file_delete(progress);
    source := tprint("%/loop.jai", dir);
    write_entire_file(source, tprint("PROGRESS :: \"%\";\n%", progress, LOOP));
    start := seconds_since_init();
    result, output, error, timed_out := run_command(get_path_of_running_executable(), source, "-output_path", dir,
        "-exe", "ct_limit_loop", working_directory = dir, capture_and_return_output = true, timeout_ms = 180_000);
    seconds := cast(int)(seconds_since_init() - start);
    text, ok := read_entire_file(progress);
    if !ok text = "nothing";
    print("INFO %: child compile exit %%, after about % s; progress file: %\n", ID, result.exit_code,
          ifx timed_out then " (timed out)" else "", seconds, text);
}

file_exists_here :: (path: string) -> bool {
    text, ok := read_entire_file(path);
    return ok;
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
