// Question: The bindings' raw.jai imports a library's raw module by name if the import path has the same file, and by file otherwise. The same with the library in a folder `modules` beside the program, and no import path given.
// Setup: modules beside
#import "Basic";
#import "trial_raw";
Raw :: #import "trial_raw/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("% raw_modules_beside: the value is % (7 wanted), the raw module is version % (2 wanted), imported by %\n", ifx Raw.read(*w.handle) == 7 && raw_version() == 2 then "PASS" else "FAIL", Raw.read(*w.handle), raw_version(), ifx raw_by_name() then "name" else "file");
}
