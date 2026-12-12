// Question: the bindings' raw.jai imports a library's raw module by name if the import path leads to the library's own folder, and by file otherwise. The same with the library in a folder `modules` beside the program, and no import path given.
// Setup: modules beside
#import "Basic";
#import "trial_raw";
Raw :: #import "trial_raw/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    value := Raw.read(*w.handle);
    print("% raw_modules_beside: the value is % (7 wanted), the raw module is version % (2 wanted)\n", ifx value == 7 && raw_version() == 2 then "PASS" else "FAIL", value, raw_version());
}
