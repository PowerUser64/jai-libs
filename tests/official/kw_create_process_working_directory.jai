// Question: does create_process take a parameter named "working_directory", called by keyword as the repository does? Also uses get_process_result and deinit.
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";
#import "Process";
#import "File";

ID :: "kw_create_process_working_directory";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    dir := scratch_dir();
    process: Process;
    #if OS == .WINDOWS started := create_process(*process, "cmd", "/c", "echo kw-ok", working_directory = dir);
    else               started := create_process(*process, "sh", "-c", "echo kw-ok", working_directory = dir);
    if !started { print("FAIL %: create_process returned false\n", ID); return; }
    success, result := get_process_result(*process, 20000);
    deinit(*process);
    if success && result.exit_code == 0 print("PASS %: started and exited 0\n", ID);
    else print("FAIL %: success % exit %\n", ID, success, result.exit_code);
}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

// .out/<ID>/, made if missing.
scratch_dir :: () -> string {
    out := tprint("%.out", here());
    make_directory_if_it_does_not_exist(out);
    dir := tprint("%/%", out, ID);
    make_directory_if_it_does_not_exist(dir);
    return dir;
}
