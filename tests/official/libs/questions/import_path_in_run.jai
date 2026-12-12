// Question: does #run see the folders given with -import_dir, in Build_Options.import_path? The bindings' raw.jai looks for its own folder there. This program gets two: questions/modules, and
// one that holds our test module. Prints only whether each is there, and how many folders there are in all. Jacket 0.45.0 shows neither.
#import "Basic";
#import "Compiler";
#import "File_Utilities";
Seen :: struct { modules, testing: bool; absolute, count: int; }
look :: () -> Seen {
    s: Seen;
    for get_build_options().import_path {
        s.count += 1;
        if it.count && it[0] == #char "/" s.absolute += 1;
        if file_exists(tprint("%/trial_raw/raw.jai", it)) s.modules = true;
        if file_exists(tprint("%/jai_libs_testing/module.jai", it)) s.testing = true;
    }
    return s;
}
SEEN :: #run look();
main :: () {
    print("INFO import_path_in_run: the first is seen %, the second %; % folders in all, % of them absolute\n", SEEN.modules, SEEN.testing, SEEN.count, SEEN.absolute);
}
