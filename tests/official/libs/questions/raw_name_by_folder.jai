// Question: a library imports its raw module by name. Does it work imported by folder, with no import path that holds it?
#import "Basic";
#import,dir "deps/trial_raw_name";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_name_by_folder: %\n", value_of(*w));
}
