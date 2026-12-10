// Claimed difference 8.1 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: Jacket is more lenient with constants made from non-constant expressions.
// This is the form the list says Jacket accepts. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_constant_nonconstant_jacket_form";

counter := 5;
DERIVED :: counter + 1;

main :: () {
    print("PASS %: compiled; DERIVED=%\n", ID, DERIVED);
}
