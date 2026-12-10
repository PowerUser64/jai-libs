// Question: does visit_files take parameters named visit_directories and follow_directory_symlinks, and give
// File_Visit_Info.short_name and .is_directory? (Entry 26: names inferred; build.jai lists folders this way.)
#import "Basic";
#import "File";
#import "File_Utilities";

ID :: "file_visit_names";

Counts :: struct { files: int; dirs: int; }

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    dir := scratch_dir();
    make_directory_if_it_does_not_exist(tprint("%/sub", dir));
    write_entire_file(tprint("%/sub/one.txt", dir), "1");
    counts: Counts;
    visit_files(dir, true, *counts, (info: *File_Visit_Info, counts: *Counts) {
        if info.is_directory { if info.short_name == "sub" counts.dirs += 1; }
        else if info.short_name == "one.txt" counts.files += 1;
    }, visit_directories = true, follow_directory_symlinks = false);
    if counts.files == 1 && counts.dirs == 1 print("PASS %\n", ID);
    else print("FAIL %: files % dirs %\n", ID, counts.files, counts.dirs);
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
