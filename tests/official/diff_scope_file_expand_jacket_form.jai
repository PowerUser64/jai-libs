// Claimed difference 5.2 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: the official compiler rejects #scope_file inside an #expand body.
// This is the form the list says Jacket accepts. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_scope_file_expand_jacket_form";

add_three :: (x: *int) #expand {
    #scope_file
    x.* += 3;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    v := 4;
    add_three(*v);
    if v == 7 print("PASS %: v=%\n", ID, v);
    else print("FAIL %: v=%\n", ID, v);
}
