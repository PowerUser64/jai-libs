// Question: do #module_parameters work when a module is imported by name with arguments? (Entry 15;
// bindings/sqlite/orm/module.jai:52.) run_all.jai adds: -import_dir <this folder>/helpers/modules
#import "Basic";
#import "Probe_Params"(PROBE_FLAG = true, PROBE_LEVEL = 3);

ID :: "module_parameters";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    flag, level := probe_params();
    if flag && level == 3 print("PASS %\n", ID);
    else print("FAIL %: PROBE_FLAG=% PROBE_LEVEL=%\n", ID, flag, level);
}
