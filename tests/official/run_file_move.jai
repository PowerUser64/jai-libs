// Question: does file_move in #run rename a folder with a file in it? The build moves unpacked archives and locks into place
// this way.
#import "Basic";
#import "File";
#import "File_Utilities";

ID :: "run_file_move";

#run {
    dir := scratch_dir();
    n := 1;
    while file_exists(tprint("%/to_%/inside.txt", dir, n)) n += 1;  // a new name each run: nothing is deleted
    from := tprint("%/from_%", dir, n);
    to := tprint("%/to_%", dir, n);
    make_directory_if_it_does_not_exist(from);
    write_entire_file(tprint("%/inside.txt", from), "moved");
    moved := file_move(from, to);
    text, ok := read_entire_file(tprint("%/inside.txt", to), log_errors = false);
    gone := !file_exists(tprint("%/inside.txt", from));
    if moved && ok && text == "moved" && gone print("PASS %\n", ID);
    else print("FAIL %: file_move returned %, the file is there %, gone from the old place %\n", ID, moved, ok && text == "moved", gone);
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

main :: () {}
