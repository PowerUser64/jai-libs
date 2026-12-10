// Claimed difference 6.2 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: a runtime `if` at file scope works on Jacket, not on the official compiler (which wants #if).
// This is the form the list says Jacket accepts. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_file_scope_if_jacket_form";

level := 1;
if level == 1 { level = 2; }

main :: () {
    print("PASS %: compiled; level=%\n", ID, level);
}
