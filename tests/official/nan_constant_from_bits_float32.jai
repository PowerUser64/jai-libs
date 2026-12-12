// Question: is a float32 constant that #run made from NaN's bits still NaN in the program?
#import "Basic";
#load "helpers/nan.jai";

ID :: "nan_constant_from_bits_float32";

NAN_CONSTANT :: #run float32_from(NAN32_BITS);

main :: () {
    x := NAN_CONSTANT;
    report_nan(ID, x);
}
