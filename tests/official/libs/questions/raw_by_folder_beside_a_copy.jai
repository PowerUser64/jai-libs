// Question: the bindings' raw.jai imports a library's raw module by name if the import path leads to the library's own folder, and by file otherwise. The same with an identical copy of the library on the import path.
// Setup: an identical copy on the import path
#import "Basic";
#import,dir "deps/trial_raw";
Raw :: #import,dir "deps/trial_raw/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    value := Raw.read(*w.handle);
    print("% raw_by_folder_beside_a_copy: the value is % (7 wanted), the raw module is version % (2 wanted)\n", ifx value == 7 && raw_version() == 2 then "PASS" else "FAIL", value, raw_version());
}
