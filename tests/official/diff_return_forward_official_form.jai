// Claimed difference 2.1 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: the official compiler doesn't forward several return values through `return f();`.
// This is the form the list says the official compiler wants. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_return_forward_official_form";

pair :: () -> int, string { return 7, "seven"; }
forward :: () -> int, string { n, s := pair(); return n, s; }

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    n, s := forward();
    if n == 7 && s == "seven" print("PASS %: returned % and \"%\"\n", ID, n, s);
    else print("FAIL %: got % and \"%\"\n", ID, n, s);
}
