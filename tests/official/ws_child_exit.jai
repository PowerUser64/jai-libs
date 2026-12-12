// Question: when a #run inside a workspace calls exit(0), does the whole compiler end there, with exit code 0? On Jacket it
// does, so a build could end early and look like a success. "ended early" is the NOLINE answer: the metaprogram writes
// progress.txt before the workspace and prints its line only if it gets past it.
#import "Basic";
#import "Compiler";
#import "File";

ID :: "ws_child_exit";

#load "helpers/ws_build.jai";

#run,stallable {
    write_entire_file(tprint("%/progress.txt", scratch_dir()), "about to build a workspace whose #run calls exit(0)");
    built := build_text("probe_exits", "#import \"Basic\";\n#run exit(0);\nmain :: () {}\n");
    print("INFO %: the metaprogram went on after the workspace (built: %)\n", ID, built);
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
