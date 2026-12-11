// Claimed difference 11.1 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: on Jacket abs is available without importing Math; the official compiler needs the import.
// This is the form the list says the official compiler wants. A compile failure is itself the answer.
#import "Basic";
#import "Math";

ID :: "diff_math_abs_official_form";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    v := abs(-3);
    if v == 3 print("PASS %: abs(-3) = %\n", ID, v);
    else print("FAIL %: abs(-3) = %\n", ID, v);
}
