// Claimed difference 7.1 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: `z: u64 := value;` works on Jacket only; the official compiler wants `z: u64 = value;`.
// This is the form the list says the official compiler wants. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_typed_colon_equals_official_form";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    value: u64 = 9;
    z: u64 = value;
    print("PASS %: z=%\n", ID, z);
}
