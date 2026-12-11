// Question: can a #run inside a workspace create and build a workspace of its own? audio-plugin's plugin build scripts do
// that, and the in-process build would compile those scripts in workspaces.
// Asked again in round 7: in round 6 it failed on the official compiler only because the folder for object files wasn't there. That
// folder is .build/ beside the workspace's source, and for text added by a program in it, .build/ inside that. Here the outer program is
// a file in .out/ws_nested/, and both folders are made first.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";

ID :: "ws_nested";

OUTER :: #string END
#import "Basic";
#import "Compiler";
#run,stallable {
    w := compiler_create_workspace("probe_inner");
    options := get_build_options(w);
    options.output_executable_name = "inner";
    options.output_path = FOLDER;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_string("#import \"Basic\";\nmain :: () { print(\"inner ran\"); }\n", w);
    while true {
        message := compiler_wait_for_message();
        if message.workspace == w && message.kind == .COMPLETE break;
    }
    compiler_end_intercept(w);
}
main :: () {}
END

#run,stallable {
    dir := scratch_dir();
    make_directory_if_it_does_not_exist(tprint("%/.build", dir));
    make_directory_if_it_does_not_exist(tprint("%/.build/.build", dir));
    source := tprint("%/outer.jai", dir);
    write_entire_file(source, tprint("FOLDER :: \"%\";\n%", forward_slashes(dir), OUTER));
    w := compiler_create_workspace("probe_outer");
    options := get_build_options(w);
    options.output_type = .NO_OUTPUT;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_file(source, w);
    outer := false;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w || message.kind != .COMPLETE continue;
        outer = (cast(*Message_Complete) message).error_code == .NONE;
        break;
    }
    compiler_end_intercept(w);
    exe := tprint("%/inner", dir);
    if !file_exists(exe) exe = tprint("%/inner.exe", dir);
    if !file_exists(exe) { print("FAIL %: outer built: %, the inner program wasn't written\n", ID, outer); return; }
    run, output := run_command(exe, capture_and_return_output = true, timeout_ms = 20_000);
    if outer && output == "inner ran" print("PASS %\n", ID);
    else print("FAIL %: outer built: %, the inner program gave exit % and % bytes\n", ID, outer, run.exit_code, output.count);
}

forward_slashes :: (path: string) -> string {
    copy := copy_string(path);
    for * copy if it.* == #char "\\" it.* = #char "/";
    return copy;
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
