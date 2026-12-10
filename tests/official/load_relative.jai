// Question: does #load find a file by a path relative to the loading file, in a subfolder? (Entry 15; 423 files.)
#import "Basic";
#load "helpers/loaded.jai";

ID :: "load_relative";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    if probe_loaded_value() == 11 print("PASS %\n", ID);
    else print("FAIL %: wrong value\n", ID);
}
