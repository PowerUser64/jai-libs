// Question: a library imports its raw module with `#import,dir "c"`, relative to its own file. Does its handle pass to the program's own `#import "library/c"`, with both on the import path?
#import "Basic";
#import "trial_raw_dir";
Raw :: #import "trial_raw_dir/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_dir_passes_type: %\n", Raw.read(*w.handle));
}
