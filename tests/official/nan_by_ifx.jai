// Question: does a NaN constant reach a struct's member through `ifx error.kind then NAN else value`, as ebur128 writes it?
// That's how it fills in a reading that its meter can't make. The enum is zero for no error.
#import "Basic";
#load "helpers/nan.jai";

ID :: "nan_by_ifx";

Kind :: enum { NONE; WRONG_MODE; }
Error :: struct { kind: Kind; code: int; }
Reading :: struct { momentary: float64; short_term: float64; }

NAN_CONSTANT :: #run -> float64 {
    zero := 0.0;
    return zero / zero;
};

measure :: (works: bool) -> float64, Error {
    if works return -23, .{};
    return 0, .{ .WRONG_MODE, 2 };
}

main :: () {
    bad, good: Reading;
    value, error := measure(false);
    bad.short_term = ifx error.kind then NAN_CONSTANT else value;
    value, error = measure(true);
    good.short_term = ifx error.kind then NAN_CONSTANT else value;
    text, right := describe(bad.short_term);
    if right && good.short_term == -23 print("PASS %: %\n", ID, text);
    else print("FAIL %: with an error: %; without one: %, expected -23\n", ID, text, good.short_term);
}
