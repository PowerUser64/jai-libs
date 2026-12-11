// Claimed difference 4.1 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: the official compiler doesn't allow ..Any on a #c_call procedure.
// This variant spreads an array into the #c_call procedure (the error the list quotes is about spreading). A compile failure is itself the answer.
#import "Basic";

ID :: "diff_c_call_any_spread_form";

count_args :: (first: s32, args: ..Any) -> s32 #c_call {
    return first + 3;  // the arguments themselves aren't read: the question is whether this compiles
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    extra: [3] Any = .[1, "two", 3.0];
    n := count_args(10, ..extra);
    if n == 13 print("PASS %: called with 3 extra arguments, returned %\n", ID, n);
    else print("FAIL %: got %\n", ID, n);
}
