// Question: what does one workspace leave for the next in the same compiler run? Expected, as on Jacket: an import path, a
// module's parameters and a global changed at compile time don't carry over; the working folder does.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";

ID :: "ws_shared_state";

#load "helpers/ws_build.jai";

COUNTS :: "#assert COUNTED == 1;\nmain :: () {}\n";

#run,stallable {
    dir := scratch_dir();
    module := tprint("%/Probe_Shared", dir);
    make_directory_if_it_does_not_exist(module);
    write_entire_file(tprint("%/module.jai", module), "#module_parameters(N := 0);\nVALUE :: N;\nglobal := 0;\ncount :: () -> int { global += 1; return global; }\n");
    first  := build_text("probe_first",  tprint("#import \"Probe_Shared\"(N = 1);\n#assert VALUE == 1;\nCOUNTED :: #run count();\n%", COUNTS), "", dir);
    second := build_text("probe_second", tprint("#import \"Probe_Shared\"(N = 2);\n#assert VALUE == 2;\nCOUNTED :: #run count();\n%", COUNTS), "", dir);
    without_path := build_text("probe_third", "#import \"Probe_Shared\";\nmain :: () {}\n");

    before := copy_string(get_working_directory());
    build_text("probe_fourth", tprint("#import \"Basic\";\n#import \"File\";\n#run { set_working_directory(\"..\"); }\nmain :: () {}\n"));
    moved := get_working_directory() != before;
    set_working_directory(before);
    print("% %: parameters and compile-time globals start fresh: %; an import path carries over: %; a changed working folder carries over: %\n",
          ifx first && second && !without_path then "PASS" else "FAIL", ID, first && second, without_path, moved);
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
