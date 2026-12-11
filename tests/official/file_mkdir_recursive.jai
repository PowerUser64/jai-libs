// Question: does make_directory_if_it_does_not_exist take a parameter named "recursive"? (Entry 26: name inferred.)
#import "Basic";
#import "File";
#import "File_Utilities";

ID :: "file_mkdir_recursive";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    deep := tprint("%/a/b/c", scratch_dir());
    made := make_directory_if_it_does_not_exist(deep, recursive = true);
    if made && file_exists(deep) print("PASS %\n", ID);
    else print("FAIL %: returned %\n", ID, made);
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
