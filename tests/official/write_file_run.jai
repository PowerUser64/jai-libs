// Question: can #run write a file, read it back and delete it (write_entire_file, read_entire_file, file_delete)?
// The new build.jai's fetch and lock code does file work at compile time.
#import "Basic";
#import "File";

ID :: "write_file_run";

#run {
    path := tprint("%/written.txt", scratch_dir());
    wrote := write_entire_file(path, "probe content\n");
    text, read_ok := read_entire_file(path);
    deleted := file_delete(path);
    if wrote && read_ok && text == "probe content\n" && deleted print("PASS %\n", ID);
    else print("FAIL %: wrote=% read=% same=% deleted=%\n", ID, wrote, read_ok, text == "probe content\n", deleted);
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
