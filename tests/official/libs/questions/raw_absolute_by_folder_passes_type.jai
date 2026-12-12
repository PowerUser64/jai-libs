// Question: a library imports its raw module with `#import,dir` and an absolute path made from #filepath. Imported by folder, with no import path that holds it: does its handle pass to the program's `#import,dir "deps/library/c"`?
#import "Basic";
#import,dir "deps/trial_raw_absolute";
Raw :: #import,dir "deps/trial_raw_absolute/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_absolute_by_folder_passes_type: %\n", Raw.read(*w.handle));
}
