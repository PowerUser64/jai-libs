// Question: a library imports its raw module with `#import,dir "./c"`. Does it work imported by folder, with no import path that holds it?
#import "Basic";
#import,dir "deps/trial_raw_dot";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_dot_by_folder: %\n", value_of(*w));
}
