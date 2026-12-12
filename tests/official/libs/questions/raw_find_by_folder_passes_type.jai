// Question: a library imports its raw module by name if the import path holds it, and by file otherwise. Imported by folder, with no import path that holds it: does its handle pass to the program's `#import,dir "deps/library/c"`?
#import "Basic";
#import,dir "deps/trial_raw_find";
Raw :: #import,dir "deps/trial_raw_find/c";
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_find_by_folder_passes_type: %\n", Raw.read(*w.handle));
}
