// Question: is a fraction of two literals, where a float64 is wanted, worked out in float32 first? And is a literal, or a constant that is one?
#import "Basic";
#load "helpers/math_bits.jai";

ID :: "math_literals_values";

TENTH :: 0.1;
FIFTH :: 1.0 / 5;

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    // 1/5 and 0.1 as float64s end in 999a. Rounded to float32 first, they end in 0000.
    one: float64 = 1;
    wanted: float64 = 1.0 / 5;
    values := tprint("1.0/5 for a float64 %, one * (1.0/5) %, one * 0.1 %, one * TENTH %, one * FIFTH %, cast(float64) TENTH %, one + (1.0/5) * one %",
        formatInt(bits_of(wanted), base = 16), formatInt(bits_of(one * (1.0 / 5)), base = 16), formatInt(bits_of(one * 0.1), base = 16), formatInt(bits_of(one * TENTH), base = 16),
        formatInt(bits_of(one * FIFTH), base = 16), formatInt(bits_of(cast(float64) TENTH), base = 16), formatInt(bits_of(one + (1.0 / 5) * one), base = 16));
    print("INFO %: values: %\n", ID, values);
}
