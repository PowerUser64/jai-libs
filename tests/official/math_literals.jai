// Question: which type do float literals have? `float32 / 2147483648.0` is a float64 there (round 10), and `/ 8388608.0` seems not to be. The forms that may not compile have files of
// their own: math_literals_ifx, math_literals_fraction and math_literals_values.
#import "Basic";
#load "helpers/math_bits.jai";

ID :: "math_literals";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    types := tprint("0.1 %, 0.12345678 %, 3.14159265358979 %, 8388608.0 %, 16777216.0 %, 16777217.0 %, 1000000000.0 %, 2147483648.0 %, 4294967296.0 %, 1.0e10 %, 1.0e-12 %",
        type_of(0.1), type_of(0.12345678), type_of(3.14159265358979), type_of(8388608.0), type_of(16777216.0), type_of(16777217.0), type_of(1000000000.0), type_of(2147483648.0), type_of(4294967296.0), type_of(1.0e10), type_of(1.0e-12));
    print("INFO %: types: %\n", ID, types);
}
