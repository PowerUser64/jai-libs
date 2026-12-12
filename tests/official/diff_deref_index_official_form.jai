// Claimed difference 7.2 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: `state[0]` is the safe way to read through a pointer.
// This is the official (state[0] variant). A compile failure is itself the answer.
#import "Basic";

ID :: "diff_deref_index_official_form";

bump :: (state: *u64, value: u64) -> u64 {
    current: u64 = state[0];
    state[0] += value;
    return current;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    s: u64 = 5;
    old := bump(*s, 3);
    if old == 5 && s == 8 print("PASS %: old=% new=%\n", ID, old, s);
    else print("FAIL %: old=% new=%\n", ID, old, s);
}
