// Question: does a float32 NaN compare unequal to itself in #run? The answer is worked out while compiling.
#import "Basic";
#load "helpers/nan.jai";

ID :: "nan_compared_in_run_float32";

ANSWER :: #run -> string {
    text, right := describe(float32_from(NAN32_BITS));
    return tprint("%1 %2: %3", ifx right then "PASS" else "FAIL", ID, text);
};

main :: () { print("%\n", ANSWER); }
