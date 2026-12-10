// Question: does file_open take a parameter named "for_writing", called by keyword as the repository does?
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";
#import "File";

ID :: "kw_file_open_for_writing";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    path := tprint("%/opened.txt", scratch_dir());
    file, ok := file_open(path, for_writing = true);
    if !ok { print("FAIL %: file_open failed\n", ID); return; }
    file_write(*file, "four");
    file_close(*file);
    text := read_entire_file(path);
    if text == "four" print("PASS %: wrote and read back % bytes\n", ID, text.count);
    else print("FAIL %: read back % bytes\n", ID, text.count);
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
