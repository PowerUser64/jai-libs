// Question: a library imports its raw module with `#import,dir "./c"`. Does its handle pass to the program's own `#import "library/c"`, with both on the import path?
#import "Basic";
#import "trial_raw_dot";
Raw :: #import "trial_raw_dot/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_dot_passes_type: %\n", Raw.read(*w.handle));
}
