// The exact sums and products that filter_design.jai, atan2.jai and pow.jai work with. Private to the module.
#scope_module

// Double-double numbers (Dekker, Knuth): an unevaluated sum hi + lo, good to about 32 digits.
Dd :: struct {
    hi, lo: float64;
}

// a + b, exactly.
two_sum :: (a: float64, b: float64) -> Dd {
    s := a + b;
    v := s - a;
    return .{ s, (a - (s - v)) + (b - v) };
}

// a b, exactly.
two_product :: (a: float64, b: float64) -> Dd {
    p := a * b;
    ah, al := split(a);
    bh, bl := split(b);
    return .{ p, ((ah * bh - p) + ah * bl + al * bh) + al * bl };
}

#scope_file

split :: (a: float64) -> float64, float64 {
    c := 134217729.0 * a; // 2^27 + 1
    hi := c - (c - a);
    return hi, a - hi;
}
