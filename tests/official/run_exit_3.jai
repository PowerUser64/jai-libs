// Question: when a #run calls exit(3), what exit code does the process that started the compiler see? (BUILD_PLAN.md: the
// build reports failure this way.) Writes a two-line file and compiles it with a second run of this compiler.
#import "Basic";
#import "File";
#import "Process";
#import "System";

ID :: "run_exit_3";

#run {
    dir := scratch_dir();
    source := tprint("%/exits.jai", dir);
    write_entire_file(source, "#import \"Basic\";\n#run { exit(3); }\nmain :: () {}\n");
    result, output, error, timed_out := run_command(get_path_of_running_executable(), source, "-output_path", dir,
        "-exe", "exits", working_directory = dir, capture_and_return_output = true, timeout_ms = 60_000);
    if timed_out print("FAIL %: the child compiler was still running after 60 s\n", ID);
    else if result.exit_code == 3 print("PASS %: the child compiler exited 3\n", ID);
    else print("FAIL %: the child compiler exited % (signal %), not 3\n", ID, result.exit_code, result.signal);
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
