// Question: can a workspace be told where to keep its object files, with `options.intermediate_path`? The official compiler puts them in
// .build/ beside the source and doesn't make that folder, so a build from a folder that can't be written to needs this.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";

ID :: "ws_intermediate_path";

#run,stallable {
    dir := scratch_dir();
    intermediate := tprint("%/objects", dir);
    make_directory_if_it_does_not_exist(intermediate);
    w := compiler_create_workspace("probe_intermediate");
    options := get_build_options(w);
    options.output_executable_name = "built";
    options.output_path = dir;
    options.intermediate_path = intermediate;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_string("#import \"Basic\";\nmain :: () { print(\"built ran\"); }\n", w);
    good := false;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w || message.kind != .COMPLETE continue;
        good = (cast(*Message_Complete) message).error_code == .NONE;
        break;
    }
    compiler_end_intercept(w);
    exe := tprint("%/built", dir);
    if !file_exists(exe) exe = tprint("%/built.exe", dir);
    files := file_list(intermediate).count;
    if !good || !file_exists(exe) { print("FAIL %: built: %, files in the folder: %\n", ID, good, files); return; }
    run, output := run_command(exe, capture_and_return_output = true, timeout_ms = 20_000);
    if output == "built ran" print("PASS %: built; files in the folder we named: %\n", ID, files);
    else print("FAIL %: built, but the program gave exit % and % bytes\n", ID, run.exit_code, output.count);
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
