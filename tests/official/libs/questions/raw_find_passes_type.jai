// Question: a library imports its raw module by name if the import path holds it, and by file otherwise. Does its handle pass to the program's own `#import "library/c"`, with both on the import path?
#import "Basic";
#import "trial_raw_find";
Raw :: #import "trial_raw_find/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_find_passes_type: %\n", Raw.read(*w.handle));
}
