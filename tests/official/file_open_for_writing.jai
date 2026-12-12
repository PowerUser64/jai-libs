// Question: does file_open take a parameter named "for_writing", with file_write and file_close? (Entry 26: name
// inferred.)
#import "Basic";
#import "File";

ID :: "file_open_for_writing";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    path := tprint("%/opened.txt", scratch_dir());
    file, ok := file_open(path, for_writing = true);
    if !ok { print("FAIL %: file_open failed\n", ID); return; }
    file_write(*file, "xyz");
    file_close(*file);
    text, read_ok := read_entire_file(path);
    if read_ok && text == "xyz" print("PASS %\n", ID);
    else print("FAIL %: read back % bytes\n", ID, text.count);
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
