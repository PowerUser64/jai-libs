// Question: does read_entire_file take a parameter named "log_errors", called by keyword as the repository does?
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";
#import "File";

ID :: "kw_read_entire_file_log_errors";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    path := tprint("%/present.txt", scratch_dir());
    write_entire_file(path, "abc");
    text, ok := read_entire_file(path, log_errors = false);
    missing, missing_ok := read_entire_file(tprint("%/absent.txt", scratch_dir()), log_errors = false);
    if ok && text == "abc" && !missing_ok print("PASS %: read 3 bytes; a missing file reported not ok\n", ID);
    else print("FAIL %: ok=% missing_ok=%\n", ID, ok, missing_ok);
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
