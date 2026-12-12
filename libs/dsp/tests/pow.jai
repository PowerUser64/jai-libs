// dsp's own pow. Most of it can't be reached from outside the module, so its file is loaded here too, and is the same code.
// The expected powers come from tools/oracle/pow.py, which computes them with 120 digits. They're compared as integers,
// in units in the last place.

#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "dsp";
#load "../double_double.jai";
#load "../pow.jai";
#load "golden/pow.jai";

#scope_file

float_of :: (bits: u64) -> float64 { b := bits; return (cast(*float64) *b).*; }
bits_of  :: (x: float64) -> u64 { y := x; return (cast(*u64) *y).*; }

power_bits :: (x: u64, y: u64) -> u64 { return bits_of(pow_f64(float_of(x), float_of(y))); }

MINUS    : u64 : 0x8000000000000000;
ZERO     : u64 : 0x0000000000000000;
TINY     : u64 : 0x0000000000000001;
HALF     : u64 : 0x3fe0000000000000;
BELOW_1  : u64 : 0x3fefffffffffffff;
ONE      : u64 : 0x3ff0000000000000;
ABOVE_1  : u64 : 0x3ff0000000000001;
TWO      : u64 : 0x4000000000000000;
THREE    : u64 : 0x4008000000000000;
ODD_HUGE : u64 : 0x433fffffffffffff; // 2^53 - 1
EVEN_HUGE: u64 : 0x4340000000000000; // 2^53
HUGE     : u64 : 0x7fefffffffffffff;
INFINITE : u64 : 0x7ff0000000000000;
NAN_BITS : u64 : 0x7ff8000000000000;

// How many float64s apart two numbers are. An infinity is one past the largest number. A NaN is far from everything.
apart :: (a: u64, b: u64) -> u64 {
    if a == b return 0;
    if (a & ~MINUS) > INFINITE || (b & ~MINUS) > INFINITE return 0xffff_ffff_ffff_ffff;
    if (a ^ b) & MINUS return (a & ~MINUS) + (b & ~MINUS) + 1;
    return ifx a > b then a - b else b - a;
}

hex :: (bits: u64) -> string { return tprint("0x%", formatInt(bits, base = 16, minimum_digits = 16)); }

// The same arguments as random_arguments in tools/oracle/pow.py, whose powers are in GOLDEN_POW_RANDOM.
random_powers :: (state: *u64, i: int) -> x: u64, y: u64 {
    draw :: (state: *u64) -> u64 {
        state.* = state.* * 6364136223846793005 + 1442695040888963407;
        return state.* >> 11;
    }
    FRACTION : u64 : 0x000f_ffff_ffff_ffff;
    a := draw(state);
    b := draw(state);
    c := draw(state);
    d := draw(state);
    sign := ((c >> 45) & 1) << 63;
    scale := d >> 20;
    x, y: u64;
    if i % 4 == 0 {
        x = 0x4024000000000000; // 10
        y = sign | ((1013 + scale % 15) << 52) | (b & FRACTION);
    } else if i % 4 == 1 {
        x = ((1003 + scale % 41) << 52) | (a & FRACTION);
        y = sign | ((1013 + (c >> 20) % 18) << 52) | (b & FRACTION);
    } else if i % 4 == 2 {
        shift := scale % 50;
        off := (a & FRACTION) >> shift;
        x = ifx (c >> 44) & 1 then ONE - off else ONE + off;
        y = sign | ((1021 + shift + (c >> 20) % 12) << 52) | (b & FRACTION);
    } else {
        x = (((c >> 44) & 1) << 63) | ((1019 + scale % 8) << 52) | (a & FRACTION);
        y = bits_of(cast(float64) (cast(s64) ((b >> 20) % 801) - 400));
    }
    return x, y;
}

Result :: struct {
    chosen: Worst; // The furthest from GOLDEN_POW_CHOSEN
    random: [4] Worst; // and from GOLDEN_POW_RANDOM, for each kind of argument
    chosen_others: Others;
    random_others: Others;
}

// Which powers aren't the float64 nearest to the exact one, up to 32 of them.
Others :: struct {
    at: [32] int;
    count: int;
}

Worst :: struct {
    distance: u64;
    x, y, got: u64;
}

note :: (worst: *Worst, others: *Others, i: int, x: u64, y: u64, wanted: u64) {
    got := power_bits(x, y);
    d := apart(got, wanted);
    if d > worst.distance worst.* = .{ d, x, y, got };
    if d == 0 return;
    if others.count < others.at.count others.at[others.count] = i;
    others.count += 1;
}

compare :: () -> Result {
    result: Result;
    for i: 0..GOLDEN_POW_CHOSEN.count / 3 - 1 {
        note(*result.chosen, *result.chosen_others, i, GOLDEN_POW_CHOSEN[3 * i], GOLDEN_POW_CHOSEN[3 * i + 1], GOLDEN_POW_CHOSEN[3 * i + 2]);
    }
    state: u64 = 54321;
    for wanted, i: GOLDEN_POW_RANDOM {
        x, y := random_powers(*state, i);
        note(*result.random[i % 4], *result.random_others, i, x, y, wanted);
    }
    return result;
}

Special :: struct { x, y, power: u64; }

// C99's table (annex F.9.4.4), and where a whole y stops being odd.
SPECIAL :: Special.[
    // A zero
    .{ ZERO, ONE | MINUS, INFINITE }, .{ ZERO | MINUS, ONE | MINUS, INFINITE | MINUS },
    .{ ZERO | MINUS, ODD_HUGE | MINUS, INFINITE | MINUS }, .{ ZERO | MINUS, EVEN_HUGE | MINUS, INFINITE },
    .{ ZERO, TWO | MINUS, INFINITE }, .{ ZERO | MINUS, TWO | MINUS, INFINITE },
    .{ ZERO | MINUS, HALF | MINUS, INFINITE }, .{ ZERO | MINUS, INFINITE | MINUS, INFINITE }, .{ ZERO, INFINITE | MINUS, INFINITE },
    .{ ZERO, THREE, ZERO }, .{ ZERO | MINUS, THREE, ZERO | MINUS }, .{ ZERO | MINUS, ODD_HUGE, ZERO | MINUS },
    .{ ZERO, TWO, ZERO }, .{ ZERO | MINUS, TWO, ZERO }, .{ ZERO | MINUS, HALF, ZERO }, .{ ZERO | MINUS, EVEN_HUGE, ZERO }, .{ ZERO | MINUS, INFINITE, ZERO },
    // 1 and -1, and to the power of 0, NaN included
    .{ ONE | MINUS, INFINITE, ONE }, .{ ONE | MINUS, INFINITE | MINUS, ONE },
    .{ ONE, NAN_BITS, ONE }, .{ ONE, INFINITE, ONE }, .{ ONE, INFINITE | MINUS, ONE }, .{ ONE, HUGE, ONE },
    .{ NAN_BITS, ZERO, ONE }, .{ NAN_BITS, ZERO | MINUS, ONE }, .{ NAN_BITS | MINUS, ZERO, ONE },
    .{ ZERO, ZERO, ONE }, .{ ZERO | MINUS, ZERO | MINUS, ONE }, .{ INFINITE, ZERO, ONE }, .{ INFINITE | MINUS, ZERO | MINUS, ONE }, .{ TWO | MINUS, ZERO, ONE },
    // To the power of an infinity
    .{ BELOW_1, INFINITE | MINUS, INFINITE }, .{ HALF | MINUS, INFINITE | MINUS, INFINITE }, .{ ABOVE_1, INFINITE | MINUS, ZERO }, .{ TWO | MINUS, INFINITE | MINUS, ZERO },
    .{ BELOW_1, INFINITE, ZERO }, .{ HALF | MINUS, INFINITE, ZERO }, .{ ABOVE_1, INFINITE, INFINITE }, .{ TWO | MINUS, INFINITE, INFINITE },
    .{ INFINITE, INFINITE, INFINITE }, .{ INFINITE | MINUS, INFINITE | MINUS, ZERO }, .{ INFINITE | MINUS, INFINITE, INFINITE },
    // An infinity
    .{ INFINITE | MINUS, THREE | MINUS, ZERO | MINUS }, .{ INFINITE | MINUS, TWO | MINUS, ZERO }, .{ INFINITE | MINUS, HALF | MINUS, ZERO },
    .{ INFINITE | MINUS, THREE, INFINITE | MINUS }, .{ INFINITE | MINUS, TWO, INFINITE }, .{ INFINITE | MINUS, HALF, INFINITE },
    .{ INFINITE, TINY | MINUS, ZERO }, .{ INFINITE, HALF, INFINITE },
];

wrong_specials :: () -> int {
    wrong := 0;
    for SPECIAL if power_bits(it.x, it.y) != it.power wrong += 1;
    return wrong;
}

// How many of these don't give a NaN: one with a NaN, and a negative number to a power that isn't whole.
wrong_nans :: () -> int {
    wrong := 0;
    nans := u64.[NAN_BITS, NAN_BITS | MINUS, 0x7ff8000000000001, 0x7fffffffffffffff];
    others := u64.[TINY, HALF, HALF | MINUS, ONE | MINUS, TWO, HUGE, INFINITE, INFINITE | MINUS, NAN_BITS];
    for nan: nans {
        for other: others {
            if (power_bits(nan, other) & ~MINUS) <= INFINITE wrong += 1;
            if (power_bits(other, nan) & ~MINUS) <= INFINITE wrong += 1;
        }
        if (power_bits(nan, ONE) & ~MINUS) <= INFINITE wrong += 1;
        if (power_bits(ZERO, nan) & ~MINUS) <= INFINITE wrong += 1;
    }
    for x: u64.[TINY, HALF, ONE, TWO, HUGE] for y: u64.[TINY, HALF, HALF | MINUS, 0x3ff8000000000000, 0x432fffffffffffff] {
        if (power_bits(x | MINUS, y) & ~MINUS) <= INFINITE wrong += 1;
    }
    return wrong;
}

WHILE_COMPILING                :: #run compare();
WRONG_SPECIALS_WHILE_COMPILING :: #run wrong_specials();
WRONG_NANS_WHILE_COMPILING     :: #run wrong_nans();

expect_within_one :: (r: Result) {
    check :: (name: string, w: Worst) {
        expect(w.distance <= 1, tprint("%: pow(%, %) is %, % units in the last place off", name, hex(w.x), hex(w.y), hex(w.got), w.distance));
    }
    check("chosen", r.chosen);
    names := string.["10 to a power", "any base and exponent", "a base near 1", "a whole exponent"];
    for names check(it, r.random[it_index]);
}

#scope_export

pow_is_within_one_unit_in_the_last_place :: (t: *Test) {
    expect_within_one(compare());
} @test

pow_is_within_one_unit_while_compiling :: (t: *Test) {
    expect_within_one(WHILE_COMPILING);
} @test

pow_of_zeros_ones_and_infinities_is_c99s :: (t: *Test) {
    for SPECIAL {
        got := power_bits(it.x, it.y);
        expect(got == it.power, tprint("pow(%, %) is %, not %", hex(it.x), hex(it.y), hex(got), hex(it.power)));
    }
    expect_equal(WRONG_SPECIALS_WHILE_COMPILING, 0);
} @test

pow_gives_a_nan_where_it_should :: (t: *Test) {
    expect_equal(wrong_nans(), 0);
    expect_equal(WRONG_NANS_WHILE_COMPILING, 0);
} @test

// About one power in 500 lies so close to the middle between two float64s that pow gives the further one, and an exact tie
// may go to the odd one. With the tests above, which ones these are says what every bit is. The lists are from the same
// arithmetic done in Python.
//
// This is also the test of the compiler. pow needs products and sums to be rounded one by one. If this fails, and "a base
// near 1" in the tests above is hundreds of units off, the compiler has most likely fused some into multiply-adds: a C port
// built that way gets 647 of the 4000 random powers differently, and is up to 293 units off.
pow_has_the_same_bits_everywhere :: (t: *Test) {
    CHOSEN_OTHERS :: int.[23, 239, 269, 270, 271];
    RANDOM_OTHERS :: int.[19, 698, 772, 875, 1680, 3085, 3319, 3441, 3510, 3591, 3919];
    check :: (name: string, got: Others, wanted: [] int) {
        if !expect_equal(got.count, wanted.count, name) return;
        for wanted expect_equal(got.at[it_index], it, name);
    }
    r := compare();
    check("chosen", r.chosen_others, CHOSEN_OTHERS);
    check("random", r.random_others, RANDOM_OTHERS);
    check("chosen, while compiling", WHILE_COMPILING.chosen_others, CHOSEN_OTHERS);
    check("random, while compiling", WHILE_COMPILING.random_others, RANDOM_OTHERS);
} @test

// The public procedures that a power goes through with only + - * / and sqrt around it, exactly.
pow_in_public_procedures :: (t: *Test) {
    at := 0;
    for name, use: GOLDEN_POW_USE_NAMES for 1..GOLDEN_POW_USE_COUNTS[use] {
        argument := float_of(GOLDEN_POW_USES[at]);
        wanted := GOLDEN_POW_USES[at + 1];
        at += 2;
        got: float64;
        if use == {
            case 0; got = db_to_amplitude(argument);
            case 1; got = mel_to_hz(argument, htk = true);
            case 2; got = rbj_q_from_slope(0.7, argument);
            case 3; got = kaiser_beta(argument);
            case 4;
                c := design_rbj(.PEAKING, 1, 4, 2, argument);
                got = c.b0;
            case 5;
                // A pulse where the window is 1 has the same size in every bin.
                x: [8] float64;
                x[4] = argument;
                s := spectrogram(x, Stft_Options.{ n_fft = 8, hop = 8, center = false }, power = 3);
                defer free_frames(*s);
                got = s.data[0];
        }
        expect(bits_of(got) == wanted, tprint("% of % is %, not %", name, argument, hex(bits_of(got)), hex(wanted)));
    }
    expect_equal(at, GOLDEN_POW_USES.count);
} @test
