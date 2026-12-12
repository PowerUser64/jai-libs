// Question: which type does a variable get from a constant of 2^63 or more? If it is a u64, the ORM needs nothing else to tell one. constant_too_large's way, a value that isn't below zero
// though its s64 is, said "fits" of all (round 11). The ORM must not take such a constant for a negative number.
#import "Basic";

ID :: "constant_too_large_type";
TOP :: 0x8000_0000_0000_0000;
ALL :: 0xffff_ffff_ffff_ffff;
BELOW :: -5;

tell :: ($text: string, $call := #caller_code) -> string #expand {
    result := "a variable";
    #if is_constant(#insert,scope(call) text) {
        value := (#insert,scope(call) text);
        result = tprint("%", type_of(value));
    }
    return result;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    x := -5;
    large := tprint("% / % / %", tell("TOP;"), tell("(1 << 63);"), tell("ALL;"));
    small := tprint("% / % / % / %", tell("-5;"), tell("BELOW;"), tell("7;"), tell("x;"));
    print("INFO %: % and %\n", ID, large, small);
}
