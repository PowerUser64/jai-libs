// Question: which type has an ifx of two float literals, and of two whole ones?
#import "Basic";
#load "helpers/math_bits.jai";

ID :: "math_literals_ifx";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    yes := true;
    types := tprint("ifx of 1.0 and -1.0 %, ifx of 1 and -1 %", type_of(ifx yes then 1.0 else -1.0), type_of(ifx yes then 1 else -1));
    print("INFO %: types: %\n", ID, types);
}
