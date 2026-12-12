// Question: can a macro tell that what it was given is a constant of 2^63 or more, which is a negative number once it is in an s64? The ORM
// looks with is_constant, and for a constant that isn't below zero though its s64 is.
#import "Basic";

ID :: "constant_too_large";
TOP :: 0x8000_0000_0000_0000;

tell :: ($text: string, $call := #caller_code) -> string #expand {
    result := "a variable";
    #if is_constant(#insert,scope(call) text) {
        value := cast,no_check(s64) (#insert,scope(call) text);
        below := (#insert,scope(call) text) < 0;
        result = ifx value < 0 && !below then "too large" else "fits";
    }
    return result;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    x := -5;
    got := tprint("% / % / % / % / %", tell("TOP;"), tell("(1 << 63);"), tell("-5;"), tell("7;"), tell("x;"));
    if got == "too large / too large / fits / fits / a variable" print("PASS %\n", ID); else print("FAIL %: %\n", ID, got);
}
