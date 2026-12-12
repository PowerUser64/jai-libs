// Question: is 0/0 at run time a float64 NaN, and does it compare unequal to itself?
#import "Basic";
#load "helpers/nan.jai";

ID :: "nan_from_division_float64";

main :: () {
    zero: float64 = 0;
    report_nan(ID, zero / zero);
}
