// Claimed difference 11.1 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: on Jacket exp is available without importing Math; the official compiler needs the import.
// This is the form the list says the official compiler wants. A compile failure is itself the answer.
#import "Basic";
#import "Math";

ID :: "diff_math_exp_official_form";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    v := exp(0.0);
    if v == 1 print("PASS %: exp(0.0) = %\n", ID, v);
    else print("FAIL %: exp(0.0) = %\n", ID, v);
}
