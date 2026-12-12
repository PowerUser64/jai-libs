// Question: the bindings' raw.jai imports a library's raw module by name if the import path leads to the library's own folder, and by file otherwise. Both it and its raw module are imported by folder, and that same folder is on the import path. It then goes by name, and we expect that its handle doesn't pass: this says what that choice costs.
// Setup: its own folder on the import path
#import "Basic";
#import,dir "deps/trial_raw";
Raw :: #import,dir "deps/trial_raw/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    value := Raw.read(*w.handle);
    print("% raw_by_folder_and_on_the_path: the value is % (7 wanted), the raw module is version % (2 wanted)\n", ifx value == 7 && raw_version() == 2 then "PASS" else "FAIL", value, raw_version());
}
