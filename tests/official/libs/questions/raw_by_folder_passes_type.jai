// Question: The bindings' raw.jai imports a library's raw module by name if the import path has the same file, and by file otherwise. Imported by its folder, with no import path that holds it: does its handle pass to the program's `#import,dir "deps/trial_raw/c"`?
#import "Basic";
#import,dir "deps/trial_raw";
Raw :: #import,dir "deps/trial_raw/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("% raw_by_folder_passes_type: the value is % (7 wanted), the raw module is version % (2 wanted), imported by %\n", ifx Raw.read(*w.handle) == 7 && raw_version() == 2 then "PASS" else "FAIL", Raw.read(*w.handle), raw_version(), ifx raw_by_name() then "name" else "file");
}
