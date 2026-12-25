// The effects and filters against SciPy and against reference versions in Python written from the definitions
// (golden data from tools/oracle/blocks.py): compressor, limiter, chorus and flanger, phaser, Linkwitz-Riley
// crossovers and the ladder.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "dsp";

#load "golden/blocks.jai";

// The largest difference between two signals, which doesn't lose a NaN.
worst_difference :: (got: [] $T, want: [] float64) -> float64 {
    worst: float64;
    for want worst = max_or_nan(worst, abs(cast(float64) got[it_index] - it));
    return worst;
}

compressor_matches_the_reference :: (t: *Test) {
    for c: GOLDEN_COMPRESSOR {
        // In float64 to the reference's rounding; in float32 to what float32 allows.
        for float64_pass: bool.[true, false] {
            worst: float64;
            if float64_pass {
                worst = run_compressor(float64, c);
                if !assert_that(worst, less_than(1.0e-12)) print("%, float64: off by %\n", c.name, worst);
            } else {
                worst = run_compressor(float32, c);
                if !assert_that(worst, less_than(2.0e-6)) print("%, float32: off by %\n", c.name, worst);
            }
        }
    }
} @test

run_compressor :: ($T: Type, c: Golden_Compressor_Case) -> float64 {
    comp: Compressor(T);
    init(*comp, 48000, c.attack_ms, c.release_ms, channels = 1, lookahead_ms = cast(float64) c.lookahead / 48);
    defer close(*comp);
    comp.threshold_db = c.threshold_db;
    comp.ratio = c.ratio;
    comp.knee_db = c.knee_db;
    comp.makeup_db = c.makeup_db;
    x := NewArray(GOLDEN_DYNAMICS_INPUT.count, T,, temp);
    key := NewArray(x.count, T,, temp);
    for GOLDEN_DYNAMICS_INPUT x[it_index] = cast(T) it;
    for GOLDEN_DYNAMICS_KEY key[it_index] = cast(T) it;
    y := NewArray(x.count, T,, temp);
    if c.sidechain process(*comp, x, y, key);
    else process(*comp, x, y);
    // float32's input differs from the reference's by its rounding: compare with the reference's output rounded alike,
    // scaled by the signal.
    if T == float32 {
        worst: float64;
        for c.output worst = max_or_nan(worst, abs(cast(float64) y[it_index] - it) / max(abs(it), 1.0));
        return worst;
    }
    return worst_difference(y, c.output);
}

limiter_matches_the_reference :: (t: *Test) {
    l: Limiter(float64);
    init(*l, 48000, ceiling_db = -6, lookahead_ms = 0.5, release_ms = 10);
    defer close(*l);
    // The golden ceiling is exactly 0.5, which -6 dB isn't.
    l.ceiling = 0.5;
    y := NewArray(GOLDEN_DYNAMICS_INPUT.count, float64,, temp);
    process(*l, GOLDEN_DYNAMICS_INPUT, y);
    worst := worst_difference(y, GOLDEN_LIMITER);
    if !assert_that(worst, less_than(1.0e-12)) print("limiter: off by %\n", worst);
    expect_equal(limiter_latency(l), 24);
} @test

chorus_matches_the_reference :: (t: *Test) {
    for c: GOLDEN_CHORUS {
        ch: Chorus(float64);
        init(*ch, 48000, channels = 1, rate_hz = c.rate_hz, max_delay_ms = 50);
        defer close(*ch);
        ch.delay_ms = c.delay_ms;
        ch.depth_ms = c.depth_ms;
        ch.feedback = c.feedback;
        ch.mix = c.mix;
        y := NewArray(c.output.count, float64,, temp);
        process(*ch, array_view(GOLDEN_DYNAMICS_INPUT, 0, y.count), y);
        worst := worst_difference(y, c.output);
        if !assert_that(worst, less_than(1.0e-12)) print("chorus % ms, feedback %: off by %\n", c.delay_ms, c.feedback, worst);
    }
} @test

// With the sweep stopped, the response against the transfer function, evaluated at GOLDEN_FREQUENCIES. The
// response is measured as the transform of a long impulse response, which has decayed by its end.
phaser_matches_its_transfer_function :: (t: *Test) {
    for c: GOLDEN_PHASER_STATIC {
        p: Phaser(float64);
        init(*p, 48000, rate_hz = 1);
        p.low_hz = c.corner;
        p.high_hz = c.corner;
        p.stages = c.stages;
        p.feedback = c.feedback;
        p.mix = c.mix;
        y := NewArray(IMPULSE_LENGTH, float64,, temp);
        y[0] = 1;
        process(*p, y, y);
        worst := worst_response_difference(y, c.response);
        if !assert_that(worst, less_than(1.0e-12)) print("phaser at % Hz, % stages: off by %\n", c.corner, c.stages, formatFloat(worst, mode = .SCIENTIFIC));
    }
} @test

// Swept, against the reference sample by sample.
phaser_matches_the_reference :: (t: *Test) {
    p: Phaser(float64);
    init(*p, 48000, rate_hz = 2);
    p.low_hz = 200;
    p.high_hz = 4000;
    p.stages = 6;
    p.feedback = 0.6;
    y := NewArray(GOLDEN_PHASER_SWEPT.count, float64,, temp);
    process(*p, array_view(GOLDEN_DYNAMICS_INPUT, 0, y.count), y);
    worst := worst_difference(y, GOLDEN_PHASER_SWEPT);
    if !assert_that(worst, less_than(1.0e-11)) print("swept phaser: off by %\n", worst);
} @test

crossover_matches_scipy :: (t: *Test) {
    for c: GOLDEN_CROSSOVER {
        x: Crossover(float64);
        init(*x, c.order, c.frequency, 48000);
        low := NewArray(c.low.count, float64,, temp);
        high := NewArray(c.low.count, float64,, temp);
        impulse := NewArray(c.low.count, float64,, temp);
        impulse[0] = 1;
        process(*x, impulse, low, high);
        worst := max_or_nan(worst_difference(low, c.low), worst_difference(high, c.high));
        if !assert_that(worst, less_than(1.0e-12)) print("LR% at % Hz: off by %\n", c.order, c.frequency, worst);
        // float32, to its precision.
        x32: Crossover(float32);
        init(*x32, c.order, c.frequency, 48000);
        worst32: float64;
        for c.low {
            l, h := tick(*x32, ifx it_index == 0 then 1.0 else 0.0);
            worst32 = max_or_nan(worst32, max_or_nan(abs(l - it), abs(h - c.high[it_index])));
        }
        if !assert_that(worst32, less_than(2.0e-6)) print("LR% at % Hz, float32: off by %\n", c.order, c.frequency, worst32);
    }
} @test

// The ladder's response against the analog ladder's, through the bilinear transform, at GOLDEN_FREQUENCIES.
ladder_matches_its_transfer_function :: (t: *Test) {
    for c: GOLDEN_LADDER {
        f: Ladder(float64);
        init(*f, c.mode, c.cutoff, 48000, c.resonance);
        y := NewArray(IMPULSE_LENGTH, float64,, temp);
        y[0] = 1;
        process(*f, y);
        worst := worst_response_difference(y, c.response);
        if !assert_that(worst, less_than(1.0e-12)) print("ladder % at % Hz, resonance %: off by %\n", c.mode, c.cutoff, c.resonance, formatFloat(worst, mode = .SCIENTIFIC));
        f32: Ladder(float32);
        init(*f32, c.mode, c.cutoff, 48000, c.resonance);
        y32 := NewArray(IMPULSE_LENGTH, float32,, temp);
        y32[0] = 1;
        process(*f32, y32);
        worst32 := worst_response_difference(y32, c.response);
        if !assert_that(worst32, less_than(1.0e-4)) print("ladder % at % Hz, float32: off by %\n", c.mode, c.cutoff, formatFloat(worst32, mode = .SCIENTIFIC));
    }
} @test

#scope_file

IMPULSE_LENGTH :: 32768;

// The largest difference between the transform of `impulse` at GOLDEN_FREQUENCIES and `want`, relative to the
// largest size of `want`.
worst_response_difference :: (impulse: [] $T, want: [] Complex64) -> float64 {
    peak: float64;
    for want peak = max_or_nan(peak, abs(it));
    worst: float64;
    for frequency, k: GOLDEN_FREQUENCIES {
        w := TAU64 * frequency / 48000;
        re, im: float64;
        for impulse {
            re += it * cos(w * it_index);
            im -= it * sin(w * it_index);
        }
        worst = max_or_nan(worst, sqrt((re - want[k].re) * (re - want[k].re) + (im - want[k].im) * (im - want[k].im)) / peak);
    }
    return worst;
}
