// Question: a library imports its raw module by name. Does its handle pass to the program's own `#import "library/c"`, with both on the import path?
#import "Basic";
#import "trial_raw_name";
Raw :: #import "trial_raw_name/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_name_passes_type: %\n", Raw.read(*w.handle));
}
