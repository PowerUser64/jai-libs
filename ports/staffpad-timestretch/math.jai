// SPDX-License-Identifier: GPL-2.0-or-later
// Part of a port of Audacity 3.7.9, licensed under the GNU GPL, version 2 or later: see LICENSE and NOTICE.
//
// Elementary functions and the random generator the algorithm needs, in plain Jai so that every target gives the same
// bits: native builds on any OS, `-interp` and `#run`. C libraries round these slightly differently, so upstream's
// output already varies by a few units in the last place between platforms; see AGREEMENT.md for the measured effect.
//
// Each float32 function works in float64 and rounds once at the end, so the results are correctly rounded nearly
// always. They're meant for the ranges this algorithm uses: angles within a few turns.

#scope_module

sin_cos :: (x: float32) -> sin: float32, cos: float32 #no_context {
    PIO2_HI :: 1.5707963267341256e+00;
    PIO2_LO :: 6.0771005065061922e-11;
    TWO_OVER_PI :: 0.63661977236758134308;

    d := cast(float64) x;
    magnitude := ifx d < 0 then -d else d;
    if !(magnitude == magnitude && magnitude < 1.0e9) return x - x, x - x; // NaN, like sinf(infinity)

    v := d * TWO_OVER_PI;
    ki := cast(int) (v + (ifx v < 0 then -0.5 else 0.5));
    k := cast(float64) ki;
    r := d - k * PIO2_HI - k * PIO2_LO;
    z := r * r;
    s := r + r * z * (-1.6666666666666666e-01 + z * (8.3333333333333332e-03 + z * (-1.9841269841269841e-04 + z * (2.7557319223985893e-06 + z * (-2.5052108385441720e-08 + z * 1.6059043836821613e-10)))));
    c := 1.0 + z * (-0.5 + z * (4.1666666666666664e-02 + z * (-1.3888888888888889e-03 + z * (2.4801587301587302e-05 + z * (-2.7557319223985888e-07 + z * (2.0876756987868099e-09 + z * -1.1470745597729725e-11))))));

    q := ki & 3;
    if q == 0 return cast(float32) s, cast(float32) c;
    if q == 1 return cast(float32) c, cast(float32) -s;
    if q == 2 return cast(float32) -s, cast(float32) -c;
    return cast(float32) -c, cast(float32) s;
}

// C's atan2f, including what it does with signed zeros and infinities.
atan2_f32 :: (y: float32, x: float32) -> float32 #no_context {
    PI_64 :: 3.14159265358979323846;
    ATAN_EIGHTHS :: float64.[
        0.0,
        0.12435499454676144,
        0.24497866312686414,
        0.35877067027057222,
        0.46364760900080612,
        0.55859931534356244,
        0.64350110879328437,
        0.71882999962162453,
        0.78539816339744828,
    ];

    if !(x == x) || !(y == y) return x + y;

    y_bits := (cast(*u32) *y).*;
    x_bits := (cast(*u32) *x).*;
    negative_y := (y_bits >> 31) != 0;
    negative_x := (x_bits >> 31) != 0;
    y_mag := y_bits & 0x7fff_ffff;
    x_mag := x_bits & 0x7fff_ffff;
    INFINITY_BITS :: 0x7f80_0000;

    a: float64;
    if y_mag == 0 {
        a = ifx negative_x then PI_64 else 0.0;
    } else if x_mag == 0 {
        a = PI_64 / 2;
    } else if x_mag == INFINITY_BITS || y_mag == INFINITY_BITS {
        if x_mag == y_mag a = ifx negative_x then 3 * PI_64 / 4 else PI_64 / 4;
        else if y_mag == INFINITY_BITS a = PI_64 / 2;
        else a = ifx negative_x then PI_64 else 0.0;
    } else {
        ay := cast(float64) y;
        ax := cast(float64) x;
        if negative_y ay = -ay;
        if negative_x ax = -ax;
        swapped := ay > ax;
        t := ifx swapped then ax / ay else ay / ax;
        i := cast(int) (t * 8 + 0.5);
        c := (cast(float64) i) / 8.0;
        u := (t - c) / (1 + t * c);
        w := u * u;
        a = ATAN_EIGHTHS[i] + (u + u * w * (-1.0 / 3 + w * (1.0 / 5 + w * (-1.0 / 7 + w * (1.0 / 9)))));
        if swapped a = PI_64 / 2 - a;
        if negative_x a = PI_64 - a;
    }
    return cast(float32) (ifx negative_y then -a else a);
}

exp2_f32 :: (x: float32) -> float32 #no_context {
    if !(x == x) return x;
    if x >= 128 {
        infinity: u32 = 0x7f80_0000;
        return (cast(*float32) *infinity).*;
    }
    if x < -150 return 0;
    d := cast(float64) x;
    ki := cast(int) (d + (ifx d < 0 then -0.5 else 0.5));
    f := d - (cast(float64) ki);
    p := 1.0 + f * (6.9314718055994531e-01 + f * (2.4022650695910071e-01 + f * (5.5504108664821580e-02 + f * (9.6181291076284772e-03 + f * (1.3333558146428443e-03 + f * (1.5403530393381609e-04 + f * (1.5252733804059840e-05 + f * (1.3215486790144309e-06 + f * (1.0178086009239699e-07 + f * (7.0549116208011233e-09 + f * 4.4455382718708114e-10))))))))));
    bits := (cast(u64) (ki + 1023)) << 52;
    scale := (cast(*float64) *bits).*;
    return cast(float32) (p * scale);
}

// Audacity's FastLog2 from lib-utility/MathApprox.h: an approximation, used as is because the formant envelope
// depends on its exact error. Adapted there from https://stackoverflow.com/a/28730362.
fast_log2 :: (x: float32) -> float32 #no_context {
    bits := (cast(*u32) *x).*;
    log_2 := cast(float32) ((cast(s32) ((bits >> 23) & 255)) - 128);
    bits &= 0x807f_ffff;
    bits += 0x3f80_0000;
    val := (cast(*float32) *bits).*;
    log_2 += ((cast(float32) -0.3358287811) * val + 2.0) * val - (cast(float32) 0.65871759316667);
    return log_2;
}

// Rounds to the nearest integer with ties to even, like C's rint and SSE's cvtps2dq in upstream's unwrap. The trick
// relies on the default rounding mode and holds for |x| < 2^23; the phases passing through here are far smaller.
round_to_even :: inline (x: float32) -> float32 #no_context {
    TWO_23: float32 : 8388608;
    if x < 0 return (x - TWO_23) + TWO_23;
    return (x + TWO_23) - TWO_23;
}

round_to_even_f64 :: inline (x: float64) -> float64 #no_context {
    TWO_52: float64 : 4503599627370496;
    if x < 0 return (x - TWO_52) + TWO_52;
    return (x + TWO_52) - TWO_52;
}

// std::mt19937, with std::uniform_real_distribution and std::uniform_int_distribution as libstdc++ implements them.
// The C++ standard fixes the engine but not the distributions, so builds with libc++ or MSVC draw different phases.
Mt19937 :: struct {
    state: [624] u32;
    index: int;
}

seed :: (m: *Mt19937, value: u32) #no_context {
    m.state[0] = value;
    for i: 1..623 {
        previous := cast(u64) m.state[i - 1];
        m.state[i] = cast,trunc(u32) (1812433253 * (previous ^ (previous >> 30)) + (cast(u64) i));
    }
    m.index = 624;
}

next :: (m: *Mt19937) -> u32 #no_context {
    if m.index >= 624 {
        UPPER :: 0x8000_0000;
        LOWER :: 0x7fff_ffff;
        MATRIX :: 0x9908_b0df;
        for k: 0..623 {
            y := (m.state[k] & UPPER) | (m.state[(k + 1) % 624] & LOWER);
            value := m.state[(k + 397) % 624] ^ (y >> 1);
            if y & 1 value ^= MATRIX;
            m.state[k] = value;
        }
        m.index = 0;
    }
    y := m.state[m.index];
    m.index += 1;
    y ^= y >> 11;
    y ^= (y << 7) & 0x9d2c_5680;
    y ^= (y << 15) & 0xefc6_0000;
    y ^= y >> 18;
    return y;
}

uniform_float :: (m: *Mt19937, low: float32, high: float32) -> float32 #no_context {
    while true {
        // Divided by 2^32 in two steps, each exact: the official compiler makes `/ 4294967296.0` a float64.
        canonical := (cast(float32) next(m)) / 65536 / 65536;
        if canonical < 1 return canonical * (high - low) + low;
    }
    return 0;
}

// Uniform in [0, range).
uniform_below :: (m: *Mt19937, range: u32) -> int #no_context {
    wide := cast(u64) range;
    product := (cast(u64) next(m)) * wide;
    low := cast,trunc(u32) product;
    if low < range {
        threshold := (~range + 1) % range;
        while low < threshold {
            product = (cast(u64) next(m)) * wide;
            low = cast,trunc(u32) product;
        }
    }
    return cast(int) (product >> 32);
}
