// Claimed difference 3.2 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: for a procedure with several return values, both compilers take a #modify that returns just the message.
// This is the form the list says the official compiler wants. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_modify_multi_official_form";

twice :: (x: $T) -> T, string
#modify {
    if T != int && T != float return false, tprint("%1%2: only int or float", "PROBE_SENT", "INEL_diff_modify_multi_official_form");
    return true;
}
{
    return x + x, "ok";
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    v, s := twice(21);
    if v == 42 && s == "ok" print("PASS %: twice(21)=% \"%\"\n", ID, v, s);
    else print("FAIL %: twice(21)=% \"%\"\n", ID, v, s);
}
