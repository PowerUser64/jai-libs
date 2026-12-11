// Question: does #library,no_dll link a static library beside the source, with no shared one there? Every binding's tests and
// examples do. Builds a one-function C archive with BuildCpp in #run (needs a C compiler, as buildcpp does), then compiles a
// program that calls it with a second run of this compiler, and runs it.
#import "Basic";
#import "BuildCpp";
#import "File";
#import "File_Utilities";
#import "Process";
#import "System";

ID :: "library_no_dll";

PROGRAM :: #string END
#import "Basic";
probe_static :: #library,no_dll "libprobe_static";
probe_add :: (a: s32, b: s32) -> s32 #foreign probe_static;
main :: () { print("%", probe_add(40, 2)); }
END

#run {
    dir := scratch_dir();
    c_source := tprint("%/probe_static.c", dir);
    write_entire_file(c_source, "int probe_add(int a, int b) { return a + b; }\n");
    if !build_cpp_static_lib(tprint("%/libprobe_static", dir), c_source) { print("FAIL %: the C archive didn't build\n", ID); return; }
    source := tprint("%/uses_static.jai", dir);
    write_entire_file(source, PROGRAM);
    result, output, error, timed_out := run_command(get_path_of_running_executable(), source, "-output_path", dir,
        "-exe", "uses_static", working_directory = dir, capture_and_return_output = true, timeout_ms = 60_000);
    exe := tprint("%/uses_static", dir);
    if !file_exists(exe) exe = tprint("%/uses_static.exe", dir);
    archive := file_exists(tprint("%/libprobe_static.a", dir)) || file_exists(tprint("%/libprobe_static.lib", dir));
    if result.exit_code != 0 || !file_exists(exe) {
        print("FAIL %: the program didn't build (child compile exit %; archive under the name it asks for: %)\n", ID, result.exit_code, archive);
        return;
    }
    ran, text := run_command(exe, capture_and_return_output = true, timeout_ms = 20_000);
    if ran.exit_code == 0 && text == "42" print("PASS %: the call into the static library gave 42\n", ID);
    else print("FAIL %: built, but running it gave exit % and % bytes\n", ID, ran.exit_code, text.count);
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
