// Claimed difference 1.1 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: Jacket takes #assert(expr, "msg"); the official compiler only #assert expr "msg".
// This is the form the list says the official compiler wants. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_assert_parens_official_form";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    #assert size_of(u32) == 4 "PROBE_SENTINEL_diff_assert_parens_official_form";
    print("PASS %: size_of(u32)=%\n", ID, size_of(u32));
}
