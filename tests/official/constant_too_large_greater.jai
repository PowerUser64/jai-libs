// Question: can a macro tell by comparing it with 2^63 - 1 that what it was given is a constant of 2^63 or more? constant_too_large's way, a value that isn't below zero
// though its s64 is, said "fits" of all (round 11). The ORM must not take such a constant for a negative number.
#import "Basic";

ID :: "constant_too_large_greater";
TOP :: 0x8000_0000_0000_0000;
ALL :: 0xffff_ffff_ffff_ffff;
BELOW :: -5;

tell :: ($text: string, $call := #caller_code) -> string #expand {
    result := "a variable";
    #if is_constant(#insert,scope(call) text) {
        result = ifx (#insert,scope(call) text) > 0x7fff_ffff_ffff_ffff then "too large" else "fits";
    }
    return result;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    x := -5;
    large := tprint("% / % / %", tell("TOP;"), tell("(1 << 63);"), tell("ALL;"));
    small := tprint("% / % / % / %", tell("-5;"), tell("BELOW;"), tell("7;"), tell("x;"));
    good := large == "too large / too large / too large" && small == "fits / fits / fits / a variable";
    print("% %: % and %\n", ifx good then "PASS" else "FAIL", ID, large, small);
}
