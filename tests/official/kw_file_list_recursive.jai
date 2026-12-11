// Question: does file_list take a parameter named "recursive", called by keyword as the repository does?
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";
#import "File";
#import "File_Utilities";

ID :: "kw_file_list_recursive";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    dir := tprint("%/tree", scratch_dir());  // a folder of its own: the probe's executable sits in .out/<id>/
    make_directory_if_it_does_not_exist(dir);
    make_directory_if_it_does_not_exist(tprint("%/sub", dir));
    write_entire_file(tprint("%/top.txt", dir), "1");
    write_entire_file(tprint("%/sub/deep.txt", dir), "2");
    files := file_list(dir, recursive = true);
    if files.count == 2 print("PASS %: % files\n", ID, files.count);
    else print("FAIL %: % files\n", ID, files.count);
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
