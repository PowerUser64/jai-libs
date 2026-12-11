// Question: when a #run prints one line and then calls exit(7), does the line reach a program reading the compiler's output
// through a pipe?
// Round 6, replacing run_exit_after_output, which couldn't tell lost output from a child that didn't compile.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "System";

ID :: "exit_print";

#load "helpers/exit_child.jai";

BODY :: #string END
    print("@@probe line 1\n");
END

#run check_exit_child(ID, scratch_dir(), BODY, 1);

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
