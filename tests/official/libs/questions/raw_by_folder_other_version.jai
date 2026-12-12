// Question: the bindings' raw.jai imports a library's raw module by name if the import path leads to the library's own folder, and by file otherwise. Imported by its folder, with another version of it on the import path: does it use its own raw module?
// Setup: another version on the import path
#import "Basic";
#import,dir "deps/trial_raw";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    value := value_of(*w);
    print("% raw_by_folder_other_version: the value is % (7 wanted), the raw module is version % (2 wanted)\n", ifx value == 7 && raw_version() == 2 then "PASS" else "FAIL", value, raw_version());
}
