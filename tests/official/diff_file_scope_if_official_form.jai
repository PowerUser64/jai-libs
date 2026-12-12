// Claimed difference 6.2 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: a runtime `if` at file scope works on Jacket, not on the official compiler (which wants #if).
// This is the form the list says the official compiler wants. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_file_scope_if_official_form";

#if size_of(int) == 8 { level := 2; } else { level := 1; }

main :: () {
    print("PASS %: level=%\n", ID, level);
}
