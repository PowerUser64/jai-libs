// Question: does the build prototype's "test alpha" command, run on its own, give alpha's 3 results and exit 0? (One of its
// tests fails on purpose.)
// Works on a copy of meta/ under .out/; the order of the lines is ignored. Starts this compiler again.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "System";

ID :: "meta_test";

#load "helpers/meta_copy.jai";

#run {
    expected := string.[
        "PASS test alpha.adds_small_numbers",
        "PASS test alpha.greets_by_name",
        "FAIL test alpha.deliberately_wrong_sum: 2 + 2 is 4, expected 5",
    ];
    check_meta(here(), expected, "test", "alpha");
}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

main :: () {}
