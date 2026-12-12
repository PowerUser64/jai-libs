// Claimed difference 7.2 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: `*state` reads through a pointer on Jacket. (In Jai `*x` takes an address, so this is the list's example as written.)
// This is the form the list says Jacket accepts. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_deref_star_jacket_form";

bump :: (state: *u64, value: u64) -> u64 {
    current: u64 = *state;
    *state += value;
    return current;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    s: u64 = 5;
    old := bump(*s, 3);
    if old == 5 && s == 8 print("PASS %: old=% new=%\n", ID, old, s);
    else print("FAIL %: old=% new=%\n", ID, old, s);
}
