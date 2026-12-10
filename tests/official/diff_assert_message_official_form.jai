// Claimed difference 1.2 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: an #assert with a message is not allowed at module level on the official compiler, only in procedure bodies.
// This is the form the list says the official compiler wants. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_assert_message_official_form";

main :: () {
    #assert size_of(u16) == 2 "PROBE_SENTINEL_diff_assert_message_official_form";
    print("PASS %: #assert with a message in a procedure compiled; size_of(u16)=%\n", ID, size_of(u16));
}
