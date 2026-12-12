// Claimed difference 8.1 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: Jacket is more lenient with constants made from non-constant expressions.
// This is the form the list says the official compiler wants. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_constant_nonconstant_official_form";

counter := 5;

main :: () {
    derived := counter + 1;
    print("PASS %: derived=%\n", ID, derived);
}
