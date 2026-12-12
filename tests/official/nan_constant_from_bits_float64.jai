// Question: is a float64 constant that #run made from NaN's bits still NaN in the program?
#import "Basic";
#load "helpers/nan.jai";

ID :: "nan_constant_from_bits_float64";

NAN_CONSTANT :: #run float64_from(NAN64_BITS);

main :: () {
    x := NAN_CONSTANT;
    report_nan(ID, x);
}
