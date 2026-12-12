// Question: when a #run prints 5000 lines (about 90 KB, more than a pipe holds) and then calls exit(7), do they all arrive?
// Round 6, replacing run_exit_after_output, which couldn't tell lost output from a child that didn't compile.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "System";

ID :: "exit_many_lines";

#load "helpers/exit_child.jai";

BODY :: #string END
    for 1..5000 print("@@probe line %\n", it);
END

#run check_exit_child(ID, scratch_dir(), BODY, 5000);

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
