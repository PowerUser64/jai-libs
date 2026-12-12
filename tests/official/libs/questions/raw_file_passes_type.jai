// Question: a library imports its raw module by file, as every binding does today. Does its handle pass to the program's own `#import "library/c"`, with both on the import path?
#import "Basic";
#import "trial_raw_file";
Raw :: #import "trial_raw_file/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_file_passes_type: %\n", Raw.read(*w.handle));
}
