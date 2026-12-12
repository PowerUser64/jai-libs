// Question: does read_entire_file take a parameter named "log_errors", and report a missing file as not ok?
// (Entry 26: name inferred.)
#import "Basic";
#import "File";

ID :: "file_read_log_errors";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    text, ok := read_entire_file("this-file-does-not-exist.probe", log_errors = false);
    if !ok print("PASS %\n", ID);
    else print("FAIL %: reading a missing file said ok\n", ID);
}
