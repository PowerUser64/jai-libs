// Question: does a float32 constant that's converted to float64 keep the literal's own value, or the float32's? 0.1 as a float32 is 3fb99999a0000000 as a
// float64, and 0.1 itself 3fb999999999999a. Each way is asked as a constant, in the program and in #run. staffpad-timestretch depended on the first.
#import "Basic";
#load "helpers/math_bits.jai";

ID :: "math_float32_constants";

NAMED : float32 : 0.1;
BY_CAST :: cast(float32) 0.1;

CONSTANT_OF_LITERAL :: cast(float64) (cast(float32) 0.1);
CONSTANT_OF_NAMED   :: cast(float64) NAMED;
CONSTANT_OF_BY_CAST :: cast(float64) BY_CAST;
TYPED_CONSTANT : float64 : NAMED;

Ways :: struct { of_literal, of_named, of_by_cast, widened, times_one, of_variable, of_variable_from_named: u64; }

ask :: () -> Ways {
    w: Ways;
    w.of_literal = bits_of(cast(float64) (cast(float32) 0.1));
    w.of_named   = bits_of(cast(float64) NAMED);
    w.of_by_cast = bits_of(cast(float64) BY_CAST);
    widened: float64 = NAMED;
    w.widened = bits_of(widened);
    one: float64 = 1;
    w.times_one = bits_of(one * NAMED);
    v: float32 = 0.1;
    w.of_variable = bits_of(cast(float64) v);
    n := NAMED;
    w.of_variable_from_named = bits_of(cast(float64) n);
    return w;
}

IN_RUN :: #run ask();

says :: (bits: u64) -> string {
    if bits == 0x3fb9_9999_a000_0000 return "float32's";
    if bits == 0x3fb9_9999_9999_999a return "literal's";
    return tprint("neither, %", formatInt(bits, base = 16));
}

describe :: (w: Ways) -> string {
    return tprint("literal %, named %, named by cast %, widened %, times a float64 %, variable %, variable from named %",
        says(w.of_literal), says(w.of_named), says(w.of_by_cast), says(w.widened), says(w.times_one), says(w.of_variable), says(w.of_variable_from_named));
}

main :: () {
    print("INFO %: constants: literal %, named %, named by cast %, typed %; in the program: %; in #run: %\n", ID,
        says(bits_of(CONSTANT_OF_LITERAL)), says(bits_of(CONSTANT_OF_NAMED)), says(bits_of(CONSTANT_OF_BY_CAST)), says(bits_of(TYPED_CONSTANT)), describe(ask()), describe(IN_RUN));
}
