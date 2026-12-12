// Question: does run_command take a parameter named "working_directory", called by keyword as the repository does? Runs "pwd" (Windows: cmd /c cd) in .out/<id>/; prints no path.
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";
#import "Process";
#import "File";

ID :: "kw_run_command_working_directory";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    dir := scratch_dir();
    #if OS == .WINDOWS {
        result, output := run_command("cmd", "/c", "cd", working_directory = dir, capture_and_return_output = true);
    } else {
        result, output := run_command("pwd", working_directory = dir, capture_and_return_output = true);
    }
    ok := false;
    for i: 0..output.count - ID.count {
        match := true;
        for j: 0..ID.count-1 if output[i + j] != ID[j] { match = false; break; }
        if match ok = true;
    }
    if result.exit_code == 0 && ok print("PASS %: the child ran in .out/%\n", ID, ID);
    else print("FAIL %: exit %, the child's folder doesn't end in this probe's name\n", ID, result.exit_code);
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
