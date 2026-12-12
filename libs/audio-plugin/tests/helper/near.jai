// Comparisons for tests that a NaN fails, on both compilers. On the official one `x < y` with a NaN is true wherever its value
// is handed on, as in `expect(abs(x - 1) < 1.0e-6)`; it's false, as it should be, only as the whole condition of an `if`.
// And on both, max(worst, x) forgets a NaN at the next sample, and `if abs(x - want) > limit` never sees one.

below :: (x: float64, limit: float64) -> bool {
    if x < limit return true;
    return false;
}

above :: (x: float64, limit: float64) -> bool {
    if x > limit return true;
    return false;
}

// a == b handed on, which is false with a NaN. `if a == b` by itself is true with one on the official compiler.
equals :: (a: float64, b: float64) -> bool {
    return a == b;
}

// The larger of the two, or a NaN if either is one: for the worst of many, which then stays a NaN.
worse :: (a: $T, b: T) -> T {
    if !(a == a) return a;
    if !(b == b) return b;
    if b > a return b;
    return a;
}
