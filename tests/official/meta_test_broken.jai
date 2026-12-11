// Question: does the build prototype's "test delta" command report a library that doesn't compile as one FAIL line and still
// exit 0, because the failing compile is in a child compiler?
// Works on a copy of meta/ under .out/; the order of the lines is ignored. Starts this compiler again.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "System";

ID :: "meta_test_broken";

#load "helpers/meta_copy.jai";

#run {
    expected := string.[
        "FAIL test delta: fixture/delta/tests did not compile",
    ];
    check_meta(here(), expected, "test", "delta");
}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

main :: () {}
