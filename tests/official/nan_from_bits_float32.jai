// Question: does a float32 NaN made from its bits at run time compare unequal to itself? No arithmetic and no constant is involved, so only the comparison is asked.
#import "Basic";
#load "helpers/nan.jai";

ID :: "nan_from_bits_float32";

main :: () {
    bits := NAN32_BITS;
    report_nan(ID, float32_from(bits));
}
