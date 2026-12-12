// Question: does a float64 NaN compare unequal to itself in #run? The answer is worked out while compiling.
#import "Basic";
#load "helpers/nan.jai";

ID :: "nan_compared_in_run_float64";

ANSWER :: #run -> string {
    text, right := describe(float64_from(NAN64_BITS));
    return tprint("%1 %2: %3", ifx right then "PASS" else "FAIL", ID, text);
};

main :: () { print("%\n", ANSWER); }
