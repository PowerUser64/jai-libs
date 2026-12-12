// Question: a library imports its raw module by file on Jacket and by name elsewhere, with `#if #exists(BUILD_OS)`. Does it work imported by folder, with no import path that holds it?
#import "Basic";
#import,dir "deps/trial_raw_compiler";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_compiler_by_folder: %\n", value_of(*w));
}
