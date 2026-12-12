// helper/child.jai, the program that the tests run as a real process. It's compiled while the tests are: in a workspace of its
// own, by the compiler that's running already, so no test starts one. Its bytes are then part of the tests.
#import "Compiler";
#if OS == .WINDOWS #import "Windows"; else #import "POSIX";

// A copy of the child in this test's own folder, and its path.
build_child :: (t: *Test, name := "child") -> string {
    exe := tprint("%/%0%", scratch(t), name, ifx OS == .WINDOWS then ".exe" else "");
    // A test without it would only wait for what can't come.
    if !write_program(inside(exe), CHILD) { print("can't write %\n", exe, to_standard_error = true); exit(70); }
    return exe;
}

#scope_file

CHILD :: #run,stallable compile_child();

compile_child :: () -> string {
    // In target/, which isn't in git. The process has a folder of its own there, since `jacket test --interp` compiles in several at once.
    #if OS == .WINDOWS id := cast(int) GetCurrentProcessId(); else id := cast(int) getpid();
    folder := tprint("%../../target/child-%", #filepath, id);
    make_directory_if_it_does_not_exist(folder, recursive = true);
    w := compiler_create_workspace("child");
    options := get_build_options(w);
    options.output_executable_name = "child";
    options.output_path = folder;
    options.intermediate_path = folder;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_file(tprint("%child.jai", #filepath), w);
    ok := false;
    while true {
        message := compiler_wait_for_message();
        if !message || message.workspace != w || message.kind != .COMPLETE continue;
        ok = (cast(*Message_Complete) message).error_code == .NONE;
        break;
    }
    compiler_end_intercept(w);
    exe := tprint("%/child%", folder, ifx OS == .WINDOWS then ".exe" else "");
    bytes: string;
    if ok bytes, ok = read_entire_file(exe);
    if !ok compiler_report("the tests can't do without helper/child.jai, and it can't be compiled");
    // Only what was made here, and the folder only if that leaves it empty.
    file_delete(exe);
    delete_directory(folder);
    return bytes;
}
