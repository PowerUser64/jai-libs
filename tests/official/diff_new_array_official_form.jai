// Claimed difference 13.3 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: the official compiler may not take NewArray's `initialized` by name.
// This is the form the list says the official compiler wants. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_new_array_official_form";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    a := NewArray(4, int, false);
    for * a it.* = it_index * 2;
    if a.count == 4 && a[3] == 6 print("PASS %: count=% last=%\n", ID, a.count, a[3]);
    else print("FAIL %: count=%\n", ID, a.count);
}
