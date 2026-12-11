// Claimed difference 9.1 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: the official compiler rejects #module_parameters inside #if. The module is in helpers/modules (run_all.jai adds -import_dir).
// This is the form the list says the official compiler wants. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_module_params_if_official_form";

#import "Probe_Params"(PROBE_FLAG = true, PROBE_LEVEL = 3);

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    flag, level := probe_params();
    if flag && level == 3 print("PASS %: PROBE_FLAG=% PROBE_LEVEL=%\n", ID, flag, level);
    else print("FAIL %: PROBE_FLAG=% PROBE_LEVEL=%\n", ID, flag, level);
}
