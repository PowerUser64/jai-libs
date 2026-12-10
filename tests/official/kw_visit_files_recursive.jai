// Question: does visit_files take a parameter named "recursive", called by keyword as the repository does? Also names user_data and proc, so all of the call is by keyword.
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";
#import "File";
#import "File_Utilities";

ID :: "kw_visit_files_recursive";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    dir := tprint("%/tree", scratch_dir());  // a folder of its own: the probe's executable sits in .out/<id>/
    make_directory_if_it_does_not_exist(dir);
    make_directory_if_it_does_not_exist(tprint("%/sub", dir));
    write_entire_file(tprint("%/top.txt", dir), "1");
    write_entire_file(tprint("%/sub/deep.txt", dir), "2");
    Counts :: struct { files: int; dirs: int; }
    counts: Counts;
    visitor :: (info: *File_Visit_Info, counts: *Counts) { if info.is_directory counts.dirs += 1; else counts.files += 1; }
    visit_files(dir, recursive = false, user_data = *counts, proc = visitor);
    if counts.files == 1 print("PASS %: % file at the top level only\n", ID, counts.files);
    else print("FAIL %: % files\n", ID, counts.files);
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
