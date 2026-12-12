// Question: which type has a fraction of two literals, `1.0 / 5`?
#import "Basic";
#load "helpers/math_bits.jai";

ID :: "math_literals_fraction";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    print("INFO %: types: 1.0/5 %\n", ID, type_of(1.0 / 5));
}
