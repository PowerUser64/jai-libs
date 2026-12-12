// Question: does visit_files take a parameter named "visit_directories", called by keyword as the repository does?
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";
#import "File";
#import "File_Utilities";

ID :: "kw_visit_files_visit_directories";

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
    visit_files(dir, true, *counts, visitor, visit_directories = true);
    if counts.dirs >= 1 && counts.files == 2 print("PASS %: % files, % folders\n", ID, counts.files, counts.dirs);
    else print("FAIL %: % files, % folders\n", ID, counts.files, counts.dirs);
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
