// Question: The bindings' raw.jai imports a library's raw module by name if the import path has the same file, and by file otherwise. Does it work imported by its folder, with no import path that holds it?
#import "Basic";
#import,dir "deps/trial_raw";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("% raw_by_folder: the value is % (7 wanted), the raw module is version % (2 wanted), imported by %\n", ifx value_of(*w) == 7 && raw_version() == 2 then "PASS" else "FAIL", value_of(*w), raw_version(), ifx raw_by_name() then "name" else "file");
}
