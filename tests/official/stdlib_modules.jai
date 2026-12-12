// Question: which of the standard modules the repository imports exist? Each is imported alone in its own workspace
// with an empty main; the line lists the ones that failed. (Entry 26.) On Jacket a failed workspace also makes the
// whole compile exit 1 (see ws_fail_exit), so read this line, not the exit code.
#import "Basic";
#import "Compiler";
#import "File";

ID :: "stdlib_modules";

MODULES :: string.["Basic", "String", "File", "File_Utilities", "Process", "Thread", "Sort", "Hash_Table", "Compiler",
                   "Math", "System", "Atomics", "Random", "Bindings_Generator", "BuildCpp", "Jai_Lexer"];

#run,stallable {
    dir := scratch_dir();
    missing: [..] string;
    names: [..] string;
    for MODULES array_add(*names, it);
    #if OS == .WINDOWS array_add(*names, "Windows_Utf8"); else array_add(*names, "POSIX");
    for names {
        w := compiler_create_workspace(tprint("probe_module_%", it));
        options := get_build_options(w);
        options.output_executable_name = tprint("module_%", it);
        options.output_path = dir;
        set_build_options(options, w);
        compiler_begin_intercept(w);
        add_build_string(tprint("#import \"%\";\nmain :: () {}\n", it), w);
        ok := false;
        while true {
            message := compiler_wait_for_message();
            if message.workspace != w continue;
            if message.kind == .COMPLETE { ok = (cast(*Message_Complete) message).error_code == .NONE; break; }
        }
        compiler_end_intercept(w);
        if !ok array_add(*missing, it);
    }
    if missing.count == 0 print("PASS %\n", ID);
    else {
        b: String_Builder;
        for missing { if it_index > 0 append(*b, ","); append(*b, it); }
        print("FAIL %: % of % failed: %\n", ID, missing.count, names.count, builder_to_string(*b));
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
