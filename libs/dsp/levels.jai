// Decibels and linear amplitude. Both take and return `float32` or `float64`; any other number is taken as `float32`.

// Decibels to linear amplitude: -6.0206 dB is 0.5, 0 dB is 1, 20 dB is 10.
//
// ```jai
// #import "Math";
// assert(db_to_amplitude(0) == 1);
// assert(abs(db_to_amplitude(-6.0206) - 0.5) < 1.0e-6);
// ```
db_to_amplitude :: (db: $T) -> T
#modify {
    return float_or_float32(*T, "db_to_amplitude");
}

{
    return cast(T) pow_f64(10, cast(float64) db / 20.0);
} @UseResult

// Linear amplitude to decibels: 0.5 is -6.0206 dB. 0 gives -infinity; a negative amplitude gives NaN.
amplitude_to_db :: (amplitude: $T) -> T
#modify {
    return float_or_float32(*T, "amplitude_to_db");
}

{
    return cast(T) (20.0 * log(cast(float64) amplitude) / LN_10);
} @UseResult

#scope_module

LN_10 :: 2.302585092994045684;

// For #modify: keeps float64, turns any other number into float32, and rejects the rest.
float_or_float32 :: (T: *Type, name: string) -> bool, string {
    if T.* == float64 return true, "";
    info := cast(*Type_Info) T.*;
    if info.type == .INTEGER || info.type == .FLOAT {
        T.* = float32;
        return true, "";
    }
    return false, tprint("dsp.%: takes a float32 or float64, not %", name, T.*);
}
