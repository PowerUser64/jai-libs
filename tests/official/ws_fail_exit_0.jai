// Question: a workspace fails, the metaprogram handles that, and its last act is exit(0). Does the compiler exit 0?
// Without the exit it exits 1 (ws_fail_exit). THE ANSWER IS THE COMPILE EXIT CODE, which run_all.jai prints as "compile N". It
// decides how a build checks that a program is rejected, as it should be. The line may be lost (exit_print), so the same
// text is also written to .out/ws_fail_exit_0/progress.txt.
#import "Basic";
#import "Compiler";
#import "File";

ID :: "ws_fail_exit_0";

#load "helpers/ws_build.jai";

#run,stallable {
    broken := build_text("probe_broken", "main :: () { x: int = \"not an int\"; }\n");
    good   := build_text("probe_good",   "main :: () {}\n");
    line := tprint("INFO %: before exit(0), broken built: %, good built: % (the answer is the compile exit code)\n", ID, broken, good);
    write_entire_file(tprint("%/progress.txt", scratch_dir()), line);
    print("%", line);
    exit(0);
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
