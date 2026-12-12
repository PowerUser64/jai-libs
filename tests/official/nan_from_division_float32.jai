// Question: is 0/0 at run time a float32 NaN, and does it compare unequal to itself?
#import "Basic";
#load "helpers/nan.jai";

ID :: "nan_from_division_float32";

main :: () {
    zero: float32 = 0;
    report_nan(ID, zero / zero);
}
