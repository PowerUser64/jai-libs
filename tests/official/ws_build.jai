// Question: does the workspace pattern BUILD_PLAN.md's build_program uses work: compiler_create_workspace,
// get_build_options(w), set_build_options, compiler_begin_intercept, add_build_file, a compiler_wait_for_message loop
// ending at Message_Complete with error_code == .NONE, then the executable on disk?
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";

ID :: "ws_build";

#run,stallable {
    dir := scratch_dir();
    w := compiler_create_workspace("probe_ws_hello");
    options := get_build_options(w);
    options.output_executable_name = "ws_hello";
    options.output_path = dir;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_file(tprint("%helpers/ws_hello.jai", here()), w);
    result := "no COMPLETE message";
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == .COMPLETE {
            complete := cast(*Message_Complete) message;
            result = ifx complete.error_code == .NONE then "NONE" else "FAILED";
            break;
        }
    }
    compiler_end_intercept(w);
    exe := file_exists(tprint("%/ws_hello", dir)) || file_exists(tprint("%/ws_hello.exe", dir));
    if result == "NONE" && exe print("PASS %\n", ID);
    else print("FAIL %: Message_Complete %, executable % in the output_path\n", ID, result, ifx exe then "found" else "not found");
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
