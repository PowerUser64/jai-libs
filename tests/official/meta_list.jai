// Question: does the build prototype's "list" command, run on its own, print its 4 libraries and exit 0?
// Works on a copy of meta/ under .out/; the order of the lines is ignored. Starts this compiler again.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "System";

ID :: "meta_list";

#load "helpers/meta_copy.jai";

#run {
    expected := string.[
        "LIB alpha 0.1.0 needs -",
        "LIB beta 0.2.0 needs alpha",
        "LIB delta 0.1.0 needs -",
        "LIB gamma 0.1.0 needs -",
    ];
    check_meta(here(), expected, "list");
}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

main :: () {}
