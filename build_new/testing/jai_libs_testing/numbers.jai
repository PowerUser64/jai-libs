// Checks of numbers that a NaN fails, on both compilers: `assert_that(error, less_than(0.01))`. They have the names of those in Jacket's `Extensions/Testing`, and
// the meaning, except for whole numbers: they're compared as float64s here, so above 2^53 two that differ can count as equal. Use expect_equal, or `expect(a < b)`, which is right for whole numbers.
//
// `expect(error < 0.01)` doesn't do for floats: on the official compiler a comparison with a NaN by <, <=, > or >= is true as an argument (rounds 8 and 9). It's right as the whole
// condition of an `if`, so each comparison here is one. `if a == b` is true there with a NaN (round 11), so is_nan asks the bits.

// What [assert_that] wants of a number. Made by [less_than], [at_most], [greater_than] and [at_least].
Matcher :: struct {
    kind: enum { LESS; AT_MOST; GREATER; AT_LEAST; };
    limit: float64;
}

less_than    :: (limit: $T) -> Matcher { return .{.LESS,     cast(float64) limit}; }
at_most      :: (limit: $T) -> Matcher { return .{.AT_MOST,  cast(float64) limit}; }
greater_than :: (limit: $T) -> Matcher { return .{.GREATER,  cast(float64) limit}; }
at_least     :: (limit: $T) -> Matcher { return .{.AT_LEAST, cast(float64) limit}; }

// Checks a number, as a float64. Returns whether it's as wanted. A limit written as a sum of plain numbers, such as `1 + 1.0e-12`, is a float32 and so rounded: write
// `cast(float64) 1 + 1.0e-12`.
assert_that :: (value: $T, matcher: Matcher, loc := #caller_location) -> bool {
    v := cast(float64) value;
    limit := matcher.limit;
    holds := false;
    words := "";
    if matcher.kind == {
        case .LESS;     words = "less than";    if v < limit  holds = true;
        case .AT_MOST;  words = "at most";      if v <= limit holds = true;
        case .GREATER;  words = "greater than"; if v > limit  holds = true;
        case .AT_LEAST; words = "at least";     if v >= limit holds = true;
    }
    if is_nan(v)     holds = false;     // by its bits, whatever the comparisons say
    if is_nan(limit) holds = false;
    if !holds record_failure(tprint("got %, expected % %", v, words, limit), loc);
    return holds;
}

#scope_module

// By its bits, as whole numbers: no comparison of floats.
is_nan :: (x: float64) -> bool {
    value := x;
    bits := (cast(*u64) *value).*;
    return (bits & 0x7fff_ffff_ffff_ffff) > 0x7ff0_0000_0000_0000;
}
