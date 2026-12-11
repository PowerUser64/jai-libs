// Question: does a float64 NaN made from its bits at run time compare unequal to itself? No arithmetic and no constant is involved, so only the comparison is asked.
#import "Basic";
#load "helpers/nan.jai";

ID :: "nan_from_bits_float64";

main :: () {
    bits := NAN64_BITS;
    report_nan(ID, float64_from(bits));
}
