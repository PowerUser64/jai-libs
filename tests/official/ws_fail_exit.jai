// Question: when a metaprogram builds a workspace that fails to compile, and handles that, does the whole compile
// still exit non-zero? (OFFICIAL_JAI_COMPATIBILITY.md entry 13, UNKNOWN.) Jacket exits 1.
// The line below only shows what the metaprogram saw. The answer is the compiler's exit code for this probe, which
// run_all.jai reports as "compile N".
#import "Basic";
#import "Compiler";
#import "File";

ID :: "ws_fail_exit";

#run,stallable {
    broken := build_one("probe_broken", "main :: () { x: int = \"not an int\"; }\n");
    good   := build_one("probe_good",   "main :: () {}\n");
    print("INFO %: metaprogram saw broken=% good=% (the answer is the compile exit code)\n", ID, broken, good);
}

build_one :: (name: string, source: string) -> string {
    w := compiler_create_workspace(name);
    options := get_build_options(w);
    options.output_executable_name = name;
    options.output_path = scratch_dir();
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_string(source, w);
    result := "no-COMPLETE-message";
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
    return result;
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
