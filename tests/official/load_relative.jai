// Question: does #load find a file by a path relative to the loading file, in a subfolder? (Entry 15; 423 files.)
#import "Basic";
#load "helpers/loaded.jai";

ID :: "load_relative";

main :: () {
    if probe_loaded_value() == 11 print("PASS %\n", ID);
    else print("FAIL %: wrong value\n", ID);
}
