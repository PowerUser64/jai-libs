// Question: does make_directory_if_it_does_not_exist take a parameter named "recursive", called by keyword as the repository does?
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";
#import "File";
#import "File_Utilities";

ID :: "kw_make_directory_if_it_does_not_exist_recursive";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    deep := tprint("%/a/b", scratch_dir());
    made := make_directory_if_it_does_not_exist(deep, recursive = true);
    if made && file_exists(deep) print("PASS %: made a/b in one call\n", ID);
    else print("FAIL %: returned %\n", ID, made);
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
