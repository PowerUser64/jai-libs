// Question: does #import,dir find a module folder relative to the importing file? (Entry 15; 29 files.)
#import "Basic";
#import,dir "helpers/modules/Probe_Dir";

ID :: "import_dir";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    if probe_dir_value() == 33 print("PASS %\n", ID);
    else print("FAIL %: wrong value\n", ID);
}
