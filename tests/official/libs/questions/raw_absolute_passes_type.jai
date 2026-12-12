// Question: a library imports its raw module with `#import,dir` and an absolute path made from #filepath. Does its handle pass to the program's own `#import "library/c"`, with both on the import path?
#import "Basic";
#import "trial_raw_absolute";
Raw :: #import "trial_raw_absolute/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_absolute_passes_type: %\n", Raw.read(*w.handle));
}
