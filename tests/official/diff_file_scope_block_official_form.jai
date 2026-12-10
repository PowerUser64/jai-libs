// Claimed difference 6.1 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: `name :: { x: int = 5; }` at file scope works on Jacket; the official compiler wants `name :: struct { ... }`.
// This is the form the list says the official compiler wants. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_file_scope_block_official_form";

my_values :: struct {
    x: int = 5;
    y: float = 3.5;
}

main :: () {
    v: my_values;
    print("PASS %: x=% y=%\n", ID, v.x, v.y);
}
