// Question: does the BuildCpp module exist with build_cpp_static_lib, and can it build a one-function C file at
// #run? (Entry 26; the repository's build_libs scripts use it.) Needs a C compiler on the machine; a FAIL that
// compiled means the module is there but the build failed (for example, no C compiler).
#import "Basic";
#import "File";
#import "File_Utilities";
#import "BuildCpp";

ID :: "buildcpp";

#run {
    dir := scratch_dir();
    source := tprint("%/probe_add.c", dir);
    write_entire_file(source, "int probe_add(int a, int b) { return a + b; }\n");
    ok := build_cpp_static_lib(tprint("%/probe_add", dir), source);
    found := "none";
    for string.["probe_add.a", "libprobe_add.a", "probe_add.lib"] {
        if file_exists(tprint("%/%", dir, it)) { found = it; break; }
    }
    if ok && found != "none" print("PASS %\n", ID);
    else print("FAIL %: build_cpp_static_lib returned %, archive %\n", ID, ok, found);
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
