// Question: what does the compiler say of a constant of 2^63 or more that a macro gets as text? constant_too_large found no difference from a small one
// (round 11). Each way of asking prints what it gives, for 2^63 by name and by shift, 2^63 - 1, -5, and -2^63. A way is good if the first two, and only they, differ.
#import "Basic";

ID :: "constant_too_large_ways";
TOP :: 0x8000_0000_0000_0000;
MOST :: 0x7fff_ffff_ffff_ffff;
LEAST :: -0x7fff_ffff_ffff_ffff - 1;

tell :: ($text: string, $call := #caller_code) -> string #expand {
    value := #insert,scope(call) text;                               // the type that it gets by itself
    below := (#insert,scope(call) text) < 0;
    over := (#insert,scope(call) text) > 0x7fff_ffff_ffff_ffff;
    half := (#insert,scope(call) text) / 2;                          // at 2^63 and above it's positive only if the constant is unsigned
    signed := cast,no_check(s64) (#insert,scope(call) text);
    return tprint("% is % %, below 0 %, over 2^63-1 %, half below 0 %, as an s64 below 0 %", text, type_of(value), value, below, over, half < 0, signed < 0);
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    print("INFO %: % / % / % / % / %\n", ID, tell("TOP"), tell("(1 << 63)"), tell("MOST"), tell("-5"), tell("LEAST"));
}
