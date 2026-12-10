// Question: does #import,file find a file relative to the importing file? (Entry 15; 30 files.)
#import "Basic";
#import,file "helpers/Probe_File.jai";

ID :: "import_file";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    if probe_file_value() == 22 print("PASS %\n", ID);
    else print("FAIL %: wrong value\n", ID);
}
