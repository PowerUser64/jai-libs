// Linkwitz-Riley crossovers and the ladder, against closed forms; the comparisons with SciPy are in
// blocks_golden.jai.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "dsp";

// The sum of the bands has a flat magnitude everywhere, each band is -6.02 dB at the crossover, and the sum is what
// tick_allpass gives.
crossover_bands_sum_flat :: (t: *Test) {
    for order: int.[2, 4] for frequency: float64.[100, 1000, 10000] {
        x, a: Crossover(float64);
        init(*x, order, frequency, 48000);
        init(*a, order, frequency, 48000);
        N :: 16384;
        low := NewArray(N, float64,, temp);
        high := NewArray(N, float64,, temp);
        impulse := NewArray(N, float64,, temp);
        impulse[0] = 1;
        process(*x, impulse, low, high);
        worst_sum: float64;
        for impulse worst_sum = max_or_nan(worst_sum, abs(low[it_index] + high[it_index] - tick_allpass(*a, it)));
        name := tprint("LR% at % Hz", order, frequency);
        if !assert_that(worst_sum, less_than(1.0e-14)) print("%: tick_allpass off by %\n", name, worst_sum);
        // Magnitudes, by the transform of the impulse responses.
        for f: float64.[20, 50, 100, 300, 1000, 3000, 10000, 20000, frequency] {
            ls, hs := at(low, f), at(high, f);
            sum := abs_complex(ls.re + hs.re, ls.im + hs.im);
            if !assert_that(abs(sum - 1), less_than(1.0e-9)) print("%: the sum at % Hz is %\n", name, f, sum);
        }
        l, h := at(low, frequency), at(high, frequency);
        assert_that(abs(abs_complex(l.re, l.im) - 0.5), less_than(1.0e-9));
        assert_that(abs(abs_complex(h.re, h.im) - 0.5), less_than(1.0e-9));
    }
} @test

// Resonance 1 oscillates for ever at the cutoff; prewarping puts it there exactly.
ladder_self_oscillates_at_its_cutoff :: (t: *Test) {
    for cutoff: float64.[440, 2000, 9000] {
        f: Ladder(float64);
        init(*f, .LOWPASS_24, cutoff, 48000, 1);
        y := tick(*f, 1);
        // Count zero crossings over 4 seconds after the first.
        last := y;
        crossings := 0;
        first, final := -1, -1;
        peak: float64;
        for n: 1..4 * 48000 {
            y = tick(*f, 0);
            if (y >= 0) != (last >= 0) {
                crossings += 1;
                if first < 0 first = n;
                final = n;
            }
            last = y;
            if n > 3 * 48000 peak = max_or_nan(peak, abs(y));
        }
        measured := (crossings - 1) / 2.0 / ((final - first) / 48000.0);
        if !assert_that(abs(measured / cutoff - 1), less_than(1.0e-3)) print("% Hz oscillates at %\n", cutoff, measured);
        assert_that(peak, greater_than(1.0e-6)); // Still going
        assert_that(peak, less_than(1.0));
    }
} @test

// A cutoff that jumps anywhere from 20 Hz to 20 kHz every sample, at high resonance, stays bounded.
ladder_stays_bounded_under_modulation :: (t: *Test) {
    f: Ladder;
    init(*f, .LOWPASS_24, 1000, 48000, 0.95);
    noise: White_Noise;
    init(*noise, 11);
    peak: float64;
    for 0..199999 {
        r := tick(*noise);
        set_cutoff(*f, 20 * exp(6.9 * (0.5 + 0.5 * r)));
        peak = max_or_nan(peak, abs(cast(float64) tick(*f, tick(*noise))));
    }
    if !assert_that(peak, less_than(10.0)) print("peak %\n", peak);
    // And the other modes at DC: the highpasses and the bandpass pass none, the 12 dB lowpass 1 / (1 + 4r).
    for mode: Dsp_Ladder_Mode.[.LOWPASS_12, .BANDPASS_12, .HIGHPASS_12, .HIGHPASS_24] {
        g: Ladder(float64);
        init(*g, mode, 1000, 48000, 0.25);
        y: float64;
        for 1..48000 y = tick(*g, 1);
        want: float64 = 0;
        if mode == .LOWPASS_12 want = 0.5;
        if !assert_that(abs(y - want), less_than(1.0e-9)) print("% at DC: %\n", mode, y);
    }
} @test

#scope_file

Re_Im :: struct { re: float64; im: float64; }

at :: (x: [] float64, frequency: float64) -> Re_Im {
    w := TAU64 * frequency / 48000;
    r: Re_Im;
    for x {
        r.re += it * cos(w * it_index);
        r.im -= it * sin(w * it_index);
    }
    return r;
}

abs_complex :: (re: float64, im: float64) -> float64 { return sqrt(re * re + im * im); }
