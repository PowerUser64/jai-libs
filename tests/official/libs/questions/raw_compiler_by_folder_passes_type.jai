// Question: a library imports its raw module by file on Jacket and by name elsewhere, with `#if #exists(BUILD_OS)`. Imported by folder, with no import path that holds it: does its handle pass to the program's `#import,dir "deps/library/c"`?
#import "Basic";
#import,dir "deps/trial_raw_compiler";
Raw :: #import,dir "deps/trial_raw_compiler/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_compiler_by_folder_passes_type: %\n", Raw.read(*w.handle));
}
