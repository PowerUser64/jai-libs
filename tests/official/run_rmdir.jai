// Question: does our own #foreign rmdir delete an empty folder in #run, and refuse one with a file in it? The build's lock is a
// folder, and the official File_Utilities has no delete_directory_tree. Touches only a folder it has just made, in
// .out/run_rmdir/.
#import "Basic";
#import "File";
#import "File_Utilities";

ID :: "run_rmdir";

#if OS == .WINDOWS {
    crt :: #system_library "msvcrt";
    our_rmdir :: (path: *u8) -> s32 #foreign crt "_rmdir";
} else {
    crt :: #system_library "libc";
    our_rmdir :: (path: *u8) -> s32 #foreign crt "rmdir";
}

#run {
    n := 1;
    while file_exists(tprint("%/folder_%", scratch_dir(), n)) n += 1;
    folder := tprint("%/folder_%", scratch_dir(), n);
    make_directory_if_it_does_not_exist(folder);
    file := tprint("%/file.txt", folder);
    write_entire_file(file, "x");
    with_file := our_rmdir(temp_c_string(folder));
    kept := file_exists(file);
    file_delete(file);
    empty := our_rmdir(temp_c_string(folder));
    gone := !file_exists(folder);
    good := with_file != 0 && kept && empty == 0 && gone;
    print("% %: with a file in it: refused %, file kept %; empty: removed %\n", ifx good then "PASS" else "FAIL", ID, with_file != 0, kept, empty == 0 && gone);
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
