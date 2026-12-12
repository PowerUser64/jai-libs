// dsp's own atan2, through the public procedures that use it. The expected angles come from tools/oracle/atan2.py, which
// computes them with 120 digits. They're compared as integers, in units in the last place.

#import "Basic";
#import "Extensions/Testing";
#import "dsp";
#load "golden/atan2.jai";

#scope_file

PI_BITS      : u64 : 0x400921fb54442d18;
HALF_PI_BITS : u64 : 0x3ff921fb54442d18;

float_of :: (bits: u64) -> float64 { b := bits; return (cast(*float64) *b).*; }
bits_of  :: (x: float64) -> u64 { y := x; return (cast(*u64) *y).*; }

angle_bits :: (y: u64, x: u64) -> u64 {
    return bits_of(phase(Complex64.{ float_of(x), float_of(y) }));
}

// How many float64s apart two numbers are, counting -0 and 0 as one apart. A NaN is far from everything.
apart :: (a: u64, b: u64) -> u64 {
    SIGN : u64 : 0x8000_0000_0000_0000;
    if a == b return 0;
    if (a & ~SIGN) > 0x7ff0_0000_0000_0000 || (b & ~SIGN) > 0x7ff0_0000_0000_0000 return 0xffff_ffff_ffff_ffff;
    if (a ^ b) & SIGN return (a & ~SIGN) + (b & ~SIGN) + 1;
    return ifx a > b then a - b else b - a;
}

hex :: (bits: u64) -> string { return tprint("0x%", formatInt(bits, base = 16, minimum_digits = 16)); }

// The same arguments as random_arguments in tools/oracle/atan2.py, whose angles are in GOLDEN_ATAN2_RANDOM.
random_arguments :: (state: *u64, i: int) -> y: u64, x: u64 {
    draw :: (state: *u64) -> u64 {
        state.* = state.* * 6364136223846793005 + 1442695040888963407;
        return state.* >> 11;
    }
    FRACTION : u64 : 0x000f_ffff_ffff_ffff;
    y := draw(state);
    x := draw(state);
    scale := draw(state);
    ratio := draw(state);
    signs := draw(state);
    spreads := u64.[2, 8, 70, 600];
    spread := spreads[i % 4];
    ex := 1023 + (scale >> 20) % 801 - 400;
    ey := ex + (ratio >> 20) % (2 * spread + 1) - spread;
    y_sign := (signs >> 40) & 1;
    x_sign := (signs >> 41) & 1;
    return (y_sign << 63) | (ey << 52) | (y & FRACTION), (x_sign << 63) | (ex << 52) | (x & FRACTION);
}

Worst :: struct {
    apart: u64;
    y, x, got: u64;
}

note :: (worst: *Worst, y: u64, x: u64, wanted: u64) {
    got := angle_bits(y, x);
    d := apart(got, wanted);
    if d > worst.apart worst.* = .{ d, y, x, got };
}

// The worst of the chosen and the random arguments in each quadrant, numbered from x > 0, y > 0 anticlockwise.
worst_by_quadrant :: () -> [4] Worst {
    worst: [4] Worst;
    quadrant :: (y: u64, x: u64) -> int {
        if y >> 63 return ifx x >> 63 then 2 else 3;
        return ifx x >> 63 then 1 else 0;
    }
    for i: 0..GOLDEN_ATAN2_CHOSEN.count / 3 - 1 {
        y, x := GOLDEN_ATAN2_CHOSEN[3 * i], GOLDEN_ATAN2_CHOSEN[3 * i + 1];
        note(*worst[quadrant(y, x)], y, x, GOLDEN_ATAN2_CHOSEN[3 * i + 2]);
    }
    state: u64 = 12345;
    for wanted, i: GOLDEN_ATAN2_RANDOM {
        y, x := random_arguments(*state, i);
        note(*worst[quadrant(y, x)], y, x, wanted);
    }
    return worst;
}

Special :: struct { y, x, angle: u64; }

ZERO     : u64 : 0x0000000000000000;
ONE      : u64 : 0x3ff0000000000000;
TINY     : u64 : 0x0000000000000001;
HUGE     : u64 : 0x7fefffffffffffff;
INFINITE : u64 : 0x7ff0000000000000;
MINUS    : u64 : 0x8000000000000000;

// C99's table (annex F.9.1.4), for y not negative. A negative y gives the same with the other sign.
SPECIAL :: Special.[
    .{ ZERO, ZERO, ZERO }, .{ ZERO, ZERO | MINUS, PI_BITS },
    .{ ZERO, ONE, ZERO }, .{ ZERO, ONE | MINUS, PI_BITS },
    .{ ZERO, TINY, ZERO }, .{ ZERO, TINY | MINUS, PI_BITS },
    .{ ZERO, HUGE, ZERO }, .{ ZERO, HUGE | MINUS, PI_BITS },
    .{ ZERO, INFINITE, ZERO }, .{ ZERO, INFINITE | MINUS, PI_BITS },
    .{ ONE, ZERO, HALF_PI_BITS }, .{ ONE, ZERO | MINUS, HALF_PI_BITS },
    .{ TINY, ZERO, HALF_PI_BITS }, .{ TINY, ZERO | MINUS, HALF_PI_BITS },
    .{ HUGE, ZERO, HALF_PI_BITS }, .{ HUGE, ZERO | MINUS, HALF_PI_BITS },
    .{ INFINITE, ZERO, HALF_PI_BITS }, .{ INFINITE, ZERO | MINUS, HALF_PI_BITS },
    .{ ONE, INFINITE, ZERO }, .{ ONE, INFINITE | MINUS, PI_BITS },
    .{ HUGE, INFINITE, ZERO }, .{ HUGE, INFINITE | MINUS, PI_BITS },
    .{ INFINITE, ONE, HALF_PI_BITS }, .{ INFINITE, ONE | MINUS, HALF_PI_BITS },
    .{ INFINITE, HUGE, HALF_PI_BITS }, .{ INFINITE, HUGE | MINUS, HALF_PI_BITS },
    .{ INFINITE, INFINITE, 0x3fe921fb54442d18 }, .{ INFINITE, INFINITE | MINUS, 0x4002d97c7f3321d2 },
];

// How many of the special values come out wrong, with y as it is and negative. These have to be exact.
wrong_specials :: () -> int {
    wrong := 0;
    for SPECIAL {
        if angle_bits(it.y, it.x) != it.angle wrong += 1;
        if angle_bits(it.y | MINUS, it.x) != (it.angle | MINUS) wrong += 1;
    }
    return wrong;
}

// How many of the pairs with a NaN don't give one.
wrong_nans :: () -> int {
    wrong := 0;
    nans := u64.[0x7ff8000000000000, 0xfff8000000000000, 0x7ff8000000000001, 0x7fffffffffffffff];
    others := u64.[ZERO, ZERO | MINUS, ONE, ONE | MINUS, TINY, HUGE, INFINITE, INFINITE | MINUS, 0x7ff8000000000000];
    for nan: nans for other: others {
        if (angle_bits(nan, other) & ~MINUS) <= INFINITE wrong += 1;
        if (angle_bits(other, nan) & ~MINUS) <= INFINITE wrong += 1;
    }
    return wrong;
}

// How many of the random arguments' angles aren't the float64 nearest to the exact one. The bound is half a unit and
// 1/100, so one in some hundred could be the other neighbour, and none of these is: any difference is a platform's own.
different_bits :: () -> int {
    different := 0;
    state: u64 = 12345;
    for wanted, i: GOLDEN_ATAN2_RANDOM {
        y, x := random_arguments(*state, i);
        if angle_bits(y, x) != wanted different += 1;
    }
    return different;
}

WORST_WHILE_COMPILING          :: #run worst_by_quadrant();
WRONG_SPECIALS_WHILE_COMPILING :: #run wrong_specials();
WRONG_NANS_WHILE_COMPILING     :: #run wrong_nans();
DIFFERENT_WHILE_COMPILING      :: #run different_bits();

expect_within_one :: (worst: [4] Worst) {
    for worst {
        expect(it.apart <= 1, tprint("quadrant %: atan2(%, %) is %, % units in the last place off", it_index + 1, hex(it.y), hex(it.x), hex(it.got), it.apart));
    }
}

#scope_export

atan2_is_within_one_unit_in_the_last_place_in_every_quadrant :: (t: *Test) {
    expect_within_one(worst_by_quadrant());
} @test

atan2_is_within_one_unit_while_compiling :: (t: *Test) {
    expect_within_one(WORST_WHILE_COMPILING);
} @test

atan2_of_zeros_and_infinities_is_c99s :: (t: *Test) {
    for SPECIAL {
        up := angle_bits(it.y, it.x);
        down := angle_bits(it.y | MINUS, it.x);
        expect(up == it.angle, tprint("atan2(%, %) is %, not %", hex(it.y), hex(it.x), hex(up), hex(it.angle)));
        expect(down == (it.angle | MINUS), tprint("atan2(%, %) is %, not %", hex(it.y | MINUS), hex(it.x), hex(down), hex(it.angle | MINUS)));
    }
    expect_equal(WRONG_SPECIALS_WHILE_COMPILING, 0);
} @test

// Each form of response_at has a call of its own. The responses are exact: see RESPONSES in tools/oracle/atan2.py.
phases_of_responses_are_within_one_unit :: (t: *Test) {
    check :: (form: string, phase: float64, b0: float64, b1: float64, wanted: u64) {
        d := apart(bits_of(phase), wanted);
        expect(d <= 1, tprint("%: the phase of % + % z^-1 is %, % units in the last place off", form, b0, b1, hex(bits_of(phase)), d));
    }
    for i: 0..GOLDEN_ATAN2_RESPONSES.count / 3 - 1 {
        b0, b1 := float_of(GOLDEN_ATAN2_RESPONSES[3 * i]), float_of(GOLDEN_ATAN2_RESPONSES[3 * i + 1]);
        wanted := GOLDEN_ATAN2_RESPONSES[3 * i + 2];
        section := Biquad_Coefficients.{ b0, b1, 0, 0, 0 };
        cascade: Sos;
        cascade.sections[0] = section;
        cascade.count = 1;
        _, of_section := response_at(section, 1, 4);
        _, of_cascade := response_at(cascade, 1, 4);
        _, of_polynomials := response_at(float64.[b0, b1], float64.[1], 1, 4);
        check("a section", of_section, b0, b1, wanted);
        check("a cascade", of_cascade, b0, b1, wanted);
        check("polynomials", of_polynomials, b0, b1, wanted);
    }
} @test

// The float32 form works in float64 and rounds once.
phase_of_a_complex32_is_rounded_from_float64 :: (t: *Test) {
    for y: float32.[0.75, -0.75] for x: float32.[0.5, -0.5] {
        expect_equal(phase(Complex32.{ x, y }), cast(float32) phase(Complex64.{ cast(float64) x, cast(float64) y }));
    }
} @test

atan2_of_a_nan_is_a_nan :: (t: *Test) {
    expect_equal(wrong_nans(), 0);
    expect_equal(WRONG_NANS_WHILE_COMPILING, 0);
} @test

atan2_has_the_same_bits_everywhere :: (t: *Test) {
    expect_equal(different_bits(), 0);
    expect_equal(DIFFERENT_WHILE_COMPILING, 0);
} @test
