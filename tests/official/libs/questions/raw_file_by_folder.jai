// Question: a library imports its raw module by file, as every binding does today. Does it work imported by folder, with no import path that holds it?
#import "Basic";
#import,dir "deps/trial_raw_file";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_file_by_folder: %\n", value_of(*w));
}
