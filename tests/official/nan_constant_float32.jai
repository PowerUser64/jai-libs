// Question: is a float32 constant that #run made as 0/0 still NaN in the program? This is how ebur128 makes its FLOAT64_NAN.
#import "Basic";
#load "helpers/nan.jai";

ID :: "nan_constant_float32";

NAN_CONSTANT :: #run -> float32 {
    zero: float32 = 0;
    return zero / zero;
};

main :: () {
    x := NAN_CONSTANT;
    report_nan(ID, x);
}
