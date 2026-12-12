// Question: a library imports its raw module by name if the import path holds it, and by file otherwise. Does it work imported by folder, with no import path that holds it?
#import "Basic";
#import,dir "deps/trial_raw_find";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_find_by_folder: %\n", value_of(*w));
}
