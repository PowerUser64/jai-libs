// Question: a library imports its raw module by name. Imported by folder, with no import path that holds it: does its handle pass to the program's `#import,dir "deps/library/c"`?
#import "Basic";
#import,dir "deps/trial_raw_name";
Raw :: #import,dir "deps/trial_raw_name/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_name_by_folder_passes_type: %\n", Raw.read(*w.handle));
}
