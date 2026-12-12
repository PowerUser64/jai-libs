// Question: does a workspace write its object files to Build_Options.intermediate_path when that folder is there, and then build without a .build folder
// beside the source? build_new.jai sets it for every program. The source is in a new folder that holds nothing else.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";

ID :: "ws_intermediate_path";

#run,stallable {
    dir := scratch_dir();
    n := 1;
    while file_exists(tprint("%/try_%", dir, n)) n += 1;
    base := tprint("%/try_%", dir, n);
    for string.["", "/source", "/out", "/intermediate"] make_directory_if_it_does_not_exist(tprint("%1%2", base, it));
    source := tprint("%/source/hello.jai", base);
    write_entire_file(source, "#import \"Basic\";\nmain :: () { print(\"built\\n\"); }\n");

    w := compiler_create_workspace("probe_intermediate");
    options := get_build_options(w);
    options.output_executable_name = "hello";
    options.output_path = tprint("%/out", base);
    options.intermediate_path = tprint("%/intermediate", base);
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_file(source, w);
    add_build_string("added_to_it :: 1;\n", w);
    good := false;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == .COMPLETE { good = (cast(*Message_Complete) message).error_code == .NONE; break; }
    }
    compiler_end_intercept(w);

    exe := tprint("%/out/hello", base);
    if !file_exists(exe) exe = tprint("%.exe", exe);
    output := "";
    if file_exists(exe) { result, out := run_command(exe, capture_and_return_output = true, timeout_ms = 20_000); output = out; }
    ran := output.count >= 5;
    print("% %: built %, ran %; a .build folder beside the source: %\n", ifx good && ran then "PASS" else "FAIL", ID, good, ran, file_exists(tprint("%/source/.build", base)));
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
