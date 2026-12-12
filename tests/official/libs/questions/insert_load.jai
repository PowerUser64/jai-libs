// Question: can text inserted at the top level hold a `#load` of a full path, whose file imports a module by name and exports a procedure? The
// one line that exports a plugin, `#insert #run export_plugin(...)`, is that.
#import "Basic";
#import "trial_insert";
Thing :: struct { EXTRA :: 2; }
#insert #run load_line();
main :: () {
    if trial_exported(80) == 42 print("PASS insert_load\n");
    else print("FAIL insert_load: %\n", trial_exported(80));
}
