// Question: which type does `ifx` with two plain numbers have where an unsigned one is wanted? midi writes the first two forms, and
// its code no longer has the third, which the official compiler rejects (round 6).
#import "Basic";
pick :: (yes: bool) -> u8 { return ifx yes then 2 else 0; }
main :: () {
    yes := get_command_line_arguments().count > 0;
    a: u32 = ifx yes then 2 else 1;
    b: u32 = 8;
    b |= ifx yes then cast(u32) 1 else 0;
    if a == 2 && b == 9 && pick(yes) == 2 print("PASS ifx_literals\n");
    else print("FAIL ifx_literals: % % %\n", a, b, pick(yes));
}
