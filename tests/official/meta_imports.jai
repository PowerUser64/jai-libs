// Question: does the build prototype's "imports" command, run on its own, give its 2 PASS and 2 FAIL lines and exit 0? (The
// fixture fails on purpose: gamma imports alpha undeclared, and delta doesn't compile.)
// Works on a copy of meta/ under .out/; the order of the lines is ignored. Starts this compiler again.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "System";

ID :: "meta_imports";

#load "helpers/meta_copy.jai";

#run {
    expected := string.[
        "PASS imports alpha",
        "PASS imports beta",
        "FAIL imports delta: fixture/delta/examples/broken.jai did not compile",
        "FAIL imports gamma: imports alpha without declaring it",
    ];
    check_meta(here(), expected, "imports");
}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

main :: () {}
