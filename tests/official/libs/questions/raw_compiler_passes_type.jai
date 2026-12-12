// Question: a library imports its raw module by file on Jacket and by name elsewhere, with `#if #exists(BUILD_OS)`. Does its handle pass to the program's own `#import "library/c"`, with both on the import path?
#import "Basic";
#import "trial_raw_compiler";
Raw :: #import "trial_raw_compiler/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_compiler_passes_type: %\n", Raw.read(*w.handle));
}
