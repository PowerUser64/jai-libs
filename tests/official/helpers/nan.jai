// What the nan_* probes share: whether a value is NaN by its bits alone, and what each comparison of a value with itself says.

NAN64_BITS : u64 : 0x7ff8_0000_0000_0000;
NAN32_BITS : u32 : 0x7fc0_0000;

bits_of :: (x: float64) -> u64 { y := x; return (cast(*u64) *y).*; }
bits_of :: (x: float32) -> u32 { y := x; return (cast(*u32) *y).*; }

float64_from :: (bits: u64) -> float64 { b := bits; return (cast(*float64) *b).*; }
float32_from :: (bits: u32) -> float32 { b := bits; return (cast(*float32) *b).*; }

// The exponent is all ones, and the fraction isn't zero.
nan_by_bits :: (x: float64) -> bool { return (bits_of(x) & 0x7fff_ffff_ffff_ffff) > 0x7ff0_0000_0000_0000; }
nan_by_bits :: (x: float32) -> bool { return (bits_of(x) & 0x7fff_ffff) > 0x7f80_0000; }

// "bits 7ff8000000000000, NaN by bits true; x!=x true, x==x false, ...". `right` is whether it's a NaN that compares as IEEE 754 says: only != is true.
describe :: (x: $T) -> text: string, right: bool {
    by_if := false;
    if x != x by_if = true;
    not_equal := x != x;
    equal     := x == x;
    negated   := !(x == x);
    less      := x < x;
    at_most   := x <= x;
    over      := x > x;
    at_least  := x >= x;
    is_nan := nan_by_bits(x);
    text := tprint("bits %, NaN by bits %; x!=x %, if x!=x %, x==x %, !(x==x) %, x<x %, x<=x %, x>x %, x>=x %",
        formatInt(bits_of(x), base = 16), is_nan, not_equal, by_if, equal, negated, less, at_most, over, at_least);
    right := is_nan && not_equal && by_if && !equal && negated && !less && !at_most && !over && !at_least;
    return text, right;
}

report_nan :: (id: string, x: $T) {
    text, right := describe(x);
    if right print("PASS %: %\n", id, text);
    else     print("FAIL %: %\n", id, text);
}
