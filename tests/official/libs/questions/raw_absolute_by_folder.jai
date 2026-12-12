// Question: a library imports its raw module with `#import,dir` and an absolute path made from #filepath. Does it work imported by folder, with no import path that holds it?
#import "Basic";
#import,dir "deps/trial_raw_absolute";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_absolute_by_folder: %\n", value_of(*w));
}
