// Claimed difference 13.2 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: the official compiler rejects #scope_file inside a for_expansion.
// This is the form the list says the official compiler wants. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_scope_file_for_expansion_official_form";

Three :: struct { values: [3] int = .[1, 2, 3]; }

for_expansion :: (t: *Three, body: Code, flags: For_Flags) #expand {
    for i: 0..2 {
        `it := t.values[i];
        `it_index := i;
        #insert body;
    }
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    t: Three;
    sum := 0;
    for t sum += it;
    if sum == 6 print("PASS %: sum=%\n", ID, sum);
    else print("FAIL %: sum=%\n", ID, sum);
}
