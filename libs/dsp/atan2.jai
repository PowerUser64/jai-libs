// The angle of a point, in float64. The standard library's atan2 isn't used, as it differs between compilers: on the
// official one it's inferred to be about 8.7e-8 off where x is negative, as if its pi were a float32.
//
// The method is table lookup with a correction, as in P. T. P. Tang, "Table-lookup algorithms for elementary functions
// and their error analysis" (1991), with the exact sums and products of T. J. Dekker (1971) and D. E. Knuth that
// double_double.jai has. Written for this library from the identity below, with no code copied:
//
//     atan(b/a) = atan(c) + atan((b - c a) / (a + c b)),   c = i/16, the nearest to b/a
//
// The second angle is at most about 1/32, where a short series is enough. Sums and quotients keep what they round off,
// so the last addition is the only rounding that matters. Only + - * / on float64 and operations on integers are used,
// so the bits are the same on every platform and in `#run`, **as long as the compiler makes no fused multiply-adds** out
// of the products and sums. If it did, the error and the bits would change, for few arguments: a C port was up to 1.93 units
// in the last place off with GCC's -mfma -ffp-contract=fast. The cases in tests/atan2.jai don't show it.
#scope_module

// The angle from the positive x axis to the point (x, y), in radians from -pi to pi. Within 0.51 units in the last place
// of the exact angle: that's measured, over millions of arguments, and not proved. Zeros and infinities with their signs
// are as C99's atan2 has them, and a NaN gives a NaN.
atan2_f64 :: (y: float64, x: float64) -> float64 {
    y_bits := atan2_bits(y);
    x_bits := atan2_bits(x);
    y_size := y_bits & ~ATAN2_SIGN;
    x_size := x_bits & ~ATAN2_SIGN;
    // As integers: the official compiler's comparisons of floats aren't reliable with a NaN.
    if y_size > ATAN2_INFINITY || x_size > ATAN2_INFINITY return atan2_float(ATAN2_NAN);

    angle: float64;
    if y_size == 0 || (x_size == ATAN2_INFINITY && y_size != ATAN2_INFINITY) {
        if x_bits == x_size return atan2_float(y_bits & ATAN2_SIGN); // A zero with y's sign
        angle = atan2_float(ATAN2_PI[0]);
    } else if x_size == 0 || (y_size == ATAN2_INFINITY && x_size != ATAN2_INFINITY) {
        angle = atan2_float(ATAN2_HALF_PI[0]);
    } else if y_size == ATAN2_INFINITY {
        angle = atan2_float(ifx x_bits == x_size then ATAN2_QUARTER_PI else ATAN2_THREE_QUARTERS_PI);
    } else {
        steep := y_size > x_size;
        a_exponent, a_fraction := atan2_split(ifx steep then y_size else x_size);
        b_exponent, b_fraction := atan2_split(ifx steep then x_size else y_size);
        apart := a_exponent - b_exponent;
        if apart > 60 {
            // Next to an axis. The angle from the axis is b/a to the last bit, and nothing beside pi or pi/2.
            if !steep && x_bits == x_size return y / x;
            angle = atan2_float(ifx steep then ATAN2_HALF_PI[0] else ATAN2_PI[0]);
        } else {
            // Scaled by a power of two, so that a is in 1..2 and nothing overflows or is subnormal.
            b_scaled := cast(u64) (1023 - apart);
            a := atan2_float(ATAN2_ONE | a_fraction);
            b := atan2_float((b_scaled << 52) | b_fraction);
            angle = atan2_scaled(a, b, steep, x_bits != x_size);
        }
    }
    return ifx y_bits != y_size then -angle else angle;
} @UseResult

#scope_file

ATAN2_SIGN              : u64 : 0x8000_0000_0000_0000;
ATAN2_INFINITY          : u64 : 0x7FF0_0000_0000_0000;
ATAN2_NAN               : u64 : 0x7FF8_0000_0000_0000;
ATAN2_ONE               : u64 : 0x3FF0_0000_0000_0000;
ATAN2_FRACTION          : u64 : 0x000F_FFFF_FFFF_FFFF;
ATAN2_QUARTER_PI        : u64 : 0x3FE9_21FB_5444_2D18;
ATAN2_THREE_QUARTERS_PI : u64 : 0x4002_D97C_7F33_21D2;

// Each of these is the float64 nearest to the value, and the one nearest to what's left, from tools/oracle/atan2.py. As
// bits, so that no compiler's reading of decimals can change them.
ATAN2_HALF_PI :: u64.[0x3FF921FB54442D18, 0x3C91A62633145C07];
ATAN2_PI      :: u64.[0x400921FB54442D18, 0x3CA1A62633145C07];

// atan(i / 16), for i from 0 to 16.
ATAN2_TABLE :: u64.[
    0x0000000000000000, 0x0000000000000000,
    0x3FAFF55BB72CFDEA, 0xBC3C934D86D23F1D,
    0x3FBFD5BA9AAC2F6E, 0xBC4CD37686760C17,
    0x3FC7B97B4BCE5B02, 0x3C5347B0B4F881CA,
    0x3FCF5B75F92C80DD, 0x3C68AB6E3CF7AFBD,
    0x3FD362773707EBCC, 0xBC6963A544B672D8,
    0x3FD6F61941E4DEF1, 0xBC7C63AAE6F6E918,
    0x3FDA64EEC3CC23FD, 0xBC724DEC1B50B7FF,
    0x3FDDAC670561BB4F, 0x3C7A2B7F222F65E2,
    0x3FE0657E94DB30D0, 0xBC7D5B495F6349E6,
    0x3FE1E00BABDEFEB4, 0xBC5928DF287A668F,
    0x3FE345F01CCE37BB, 0x3C81021137C71102,
    0x3FE4978FA3269EE1, 0x3C72419A87F2A458,
    0x3FE5D58987169B18, 0x3C60028E4BC5E7CA,
    0x3FE700A7C5784634, 0xBC78C34D25AADEF6,
    0x3FE819D0B7158A4D, 0xBC7BF76229D3B917,
    0x3FE921FB54442D18, 0x3C81A62633145C07,
];

// atan(r) = r - r^3 (1/3 - r^2/5 + r^4/7 - r^6/9 + r^8/11 - ...). The next term is under 2^-63 of r.
ATAN2_3RD  : float64 : 0.33333333333333333;
ATAN2_5TH  : float64 : 0.2;
ATAN2_7TH  : float64 : 0.14285714285714286;
ATAN2_9TH  : float64 : 0.11111111111111111;
ATAN2_11TH : float64 : 0.090909090909090909;

atan2_bits  :: inline (x: float64) -> u64 { y := x; return (cast(*u64) *y).*; }
atan2_float :: inline (x: u64) -> float64 { y := x; return (cast(*float64) *y).*; }

// A finite size that isn't zero, as 2^(exponent - 1023) times 1.fraction. Subnormal numbers go through an integer, so this
// step is also right where the processor is set to take them for zero (with_denormals_flushed). atan2_f64 as a whole isn't:
// for a point next to the positive x axis it divides y by x, which gives 0 there if y or the answer is subnormal.
atan2_split :: inline (size: u64) -> exponent: s64, fraction: u64 {
    if size > ATAN2_FRACTION return cast(s64) (size >> 52), size & ATAN2_FRACTION;
    whole := atan2_bits(cast(float64) cast(s64) size); // Exact, and 2^1074 times the number
    exponent := cast(s64) (whole >> 52);
    return exponent - 1074, whole & ATAN2_FRACTION;
}

// The angle for a in 1..2 and 0 < b <= a: atan(b/a), or for a steep one pi/2 less it, reflected for a negative x.
atan2_scaled :: (a: float64, b: float64, steep: bool, negative_x: bool) -> float64 {
    nearest := cast(s64) (b / a * 16.0 + 0.5);
    c := cast(float64) nearest * 0.0625;

    // n = b - c a and d = a + c b, each as a float64 (hi) and what it leaves (lo).
    ca := two_product(c, a);
    cb := two_product(c, b);
    n := two_sum(b, -ca.hi);
    n.lo -= ca.lo;
    d := two_sum(a, cb.hi);
    d.lo += cb.lo;

    // r = n/d, and what the division leaves.
    r := n.hi / d.hi;
    rd := two_product(r, d.hi);
    r_rest := (((n.hi - rd.hi) - rd.lo) + (n.lo - r * d.lo)) / d.hi;

    s := r * r;
    series := r * s * (ATAN2_3RD - s * (ATAN2_5TH - s * (ATAN2_7TH - s * (ATAN2_9TH - s * ATAN2_11TH))));
    table := atan2_float(ATAN2_TABLE[2 * nearest]);
    rest := atan2_float(ATAN2_TABLE[2 * nearest + 1]) + (r_rest - series);

    // The angle is base + table + r + rest, with the last three subtracted where it's measured back from the base.
    base, base_rest: float64;
    if steep {
        base = atan2_float(ATAN2_HALF_PI[0]);
        base_rest = atan2_float(ATAN2_HALF_PI[1]);
    } else if negative_x {
        base = atan2_float(ATAN2_PI[0]);
        base_rest = atan2_float(ATAN2_PI[1]);
    }
    if steep != negative_x {
        table = -table;
        r = -r;
        rest = -rest;
    }
    with_table := two_sum(base, table);
    with_r := two_sum(with_table.hi, r);
    return with_r.hi + (with_table.lo + with_r.lo + (base_rest + rest));
}
