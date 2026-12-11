// Question: when a #run runs another program, prints one line and then calls exit(7), does the line arrive through a pipe?
// (The program is a shell that echoes a word; its own output is captured by the child and not counted.)
// Round 6, replacing run_exit_after_output, which couldn't tell lost output from a child that didn't compile.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "System";

ID :: "exit_program_print";

#load "helpers/exit_child.jai";

BODY :: #string END
    #if OS == .WINDOWS {
        result, output := run_command("cmd", "/c", "echo from-program", capture_and_return_output = true, timeout_ms = 20000);
    } else {
        result, output := run_command("sh", "-c", "echo from-program", capture_and_return_output = true, timeout_ms = 20000);
    }
    print("@@probe line 1: the program exited % after % bytes\n", result.exit_code, output.count);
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
