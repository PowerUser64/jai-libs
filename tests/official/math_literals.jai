// Question: which type do float literals have, and expressions of them? `float32 / 2147483648.0` is a float64 there (round 10), and `/ 8388608.0` seems not to be.
// And is a fraction of two literals, where a float64 is wanted, worked out in float32 first?
#import "Basic";
#load "helpers/math_bits.jai";

ID :: "math_literals";

TENTH :: 0.1;
FIFTH :: 1.0 / 5;

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    yes := true;
    types := tprint("0.1 %, 0.12345678 %, 3.14159265358979 %, 8388608.0 %, 16777216.0 %, 16777217.0 %, 1000000000.0 %, 2147483648.0 %, 4294967296.0 %, 1.0e10 %, 1.0e-12 %, 1.0/5 %, ifx of 1.0 and -1.0 %, ifx of 1 and -1 %",
        type_of(0.1), type_of(0.12345678), type_of(3.14159265358979), type_of(8388608.0), type_of(16777216.0), type_of(16777217.0), type_of(1000000000.0), type_of(2147483648.0), type_of(4294967296.0),
        type_of(1.0e10), type_of(1.0e-12), type_of(1.0 / 5), type_of(ifx yes then 1.0 else -1.0), type_of(ifx yes then 1 else -1));

    // 1/5 and 0.1 as float64s end in 999a. Rounded to float32 first, they end in 0000.
    one: float64 = 1;
    wanted: float64 = 1.0 / 5;
    values := tprint("1.0/5 for a float64 %, one * (1.0/5) %, one * 0.1 %, one * TENTH %, one * FIFTH %, cast(float64) TENTH %, one + (1.0/5) * one %",
        formatInt(bits_of(wanted), base = 16), formatInt(bits_of(one * (1.0 / 5)), base = 16), formatInt(bits_of(one * 0.1), base = 16), formatInt(bits_of(one * TENTH), base = 16),
        formatInt(bits_of(one * FIFTH), base = 16), formatInt(bits_of(cast(float64) TENTH), base = 16), formatInt(bits_of(one + (1.0 / 5) * one), base = 16));
    print("INFO %: types: %; values: %\n", ID, types, values);
}
