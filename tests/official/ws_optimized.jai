// Question: does set_optimization(*options, .OPTIMIZED) work on a workspace's options, and does the program it builds run? The
// two compilers share no command-line flag for an optimized build (Jacket -o, official -release).
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";

ID :: "ws_optimized";

#run,stallable {
    dir := scratch_dir();
    w := compiler_create_workspace("probe_optimized");
    options := get_build_options(w);
    options.output_executable_name = "optimized";
    options.output_path = dir;
    set_optimization(*options, .OPTIMIZED);
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_string("#import \"Basic\";\nmain :: () { total := 0; for 1..1000 total += it; print(\"%\", total); }\n", w);
    built := false;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == .COMPLETE {
            complete := cast(*Message_Complete) message;
            built = complete.error_code == .NONE;
            break;
        }
    }
    compiler_end_intercept(w);
    if !built { print("FAIL %: the optimized workspace didn't build\n", ID); return; }
    exe := tprint("%/optimized", dir);
    if !file_exists(exe) exe = tprint("%/optimized.exe", dir);
    run, output := run_command(exe, capture_and_return_output = true, timeout_ms = 20_000);
    if run.exit_code == 0 && output == "500500" print("PASS %: built, and it printed 500500\n", ID);
    else print("FAIL %: built, but running it gave exit % and % bytes\n", ID, run.exit_code, output.count);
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
