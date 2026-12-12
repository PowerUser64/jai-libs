// Question: does `cast,force(u32)` of a float32 give its bits, or its value? Round 11: 0 for 0.1, in llvm-faust's tests.
#import "Basic";

ID :: "cast_force_float";

main :: () {
    count := get_command_line_arguments().count;   // 1, so that nothing is worked out when compiling
    small := cast(float32) count + 1.5;
    large := cast(float64) count + 1.5;
    zero := -0.0 * cast(float64) count;
    of_small := cast,force(u32) small;
    of_large := cast,force(u64) large;
    of_zero := cast,force(u64) zero;
    through := (cast(*u64) *zero).*;
    print("INFO %: 2.5 as float32 gives %, as float64 %, and -0.0 gives %, through a pointer %\n", ID, of_small, of_large, of_zero, through);
}
