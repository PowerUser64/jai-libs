// The signal measurements, against closed forms: a sine's RMS is A/sqrt(2), a pure delay correlates exactly at its
// lag, a known error energy gives a known SNR, and floats' classes come from their bits. Signals are made here with
// `sin` and a fixed-seed generator, not with signal_sine, except where signal_sine itself is checked.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";

RATE :: 48000.0;

tone :: (count: s64, frequency: float64, amplitude: float64, phase: float64 = 0, offset: float64 = 0) -> [] float64 {
    result := NewArray(count, float64,, temp);
    for *result it.* = offset + amplitude * sin(TAU64 * frequency * cast(float64) it_index / RATE + phase);
    return result;
}

// White noise in [-1, 1) from a fixed-seed LCG (Numerical Recipes' constants).
noise :: (count: s64, seed: u32 = 1) -> [] float64 {
    result := NewArray(count, float64,, temp);
    state := seed;
    for *result {
        state = state * 1664525 + 1013904223;
        it.* = cast(float64) state / 2147483648.0 - 1;
    }
    return result;
}

signal_sine_is_the_formula :: (t: *Test) {
    made := signal_sine(100, 1000, RATE, amplitude = 0.5, phase = 0.25);
    defer array_free(made);
    want := tone(100, 1000, 0.5, 0.25);
    for made expect_close(it, cast(float32) want[it_index], .{ ulps = 1 }, tprint("sample %", it_index));

    wide := signal_sine(10, 440, RATE, T = float64);
    defer array_free(wide);
    expect_equal(wide[3], sin(TAU64 * 440 * 3 / RATE));
} @test

levels_of_a_sine :: (t: *Test) {
    // 1 kHz at 48 kHz has 48 samples per period: 100 whole periods.
    x := tone(4800, 1000, 0.5, offset = 0.125);
    expect_close(signal_dc_offset(x), 0.125, .{ absolute = 1.0e-12 });
    expect_close(signal_peak(x), 0.625, .{ absolute = 1.0e-12 }); // sample 12 is the crest: 1000 * 12 / 48000 = 1/4 period

    y := tone(4800, 1000, 0.5);
    expect_close(signal_rms(y), 0.5 / sqrt(cast(float64) 2), .{ absolute = 1.0e-12 });
    expect_close(signal_rms_db(y), 20 * log(0.5 / sqrt(cast(float64) 2)) / log(cast(float64) 10), .{ absolute = 1.0e-10 });
    expect_close(signal_peak_db(y), -6.020599913279624, .{ absolute = 1.0e-10 });

    expect(is_a_nan(signal_rms(float32.[])), "no samples have no level");
    expect_equal(signal_peak(s16.[3, -7, 5]), 7.0);
    expect_close(level_db(10), 20, .{ absolute = 1.0e-12 });
    expect_close(level_db(1), 0, .{ absolute = 1.0e-15 });
    expect_equal(level_db(0), -FLOAT64_INFINITY);
} @test

the_strongest_tone_is_found_between_bins :: (t: *Test) {
    Case :: struct { frequency: float64; amplitude: float64; count: s64; }
    for Case.[.{ 1000, 0.5, 4800 }, .{ 1234.5, 0.25, 4096 }, .{ 97.3, 1, 8192 }, .{ 15011.7, 0.1, 3000 }, .{ 440, 0.8, 48000 }] {
        x := tone(it.count, it.frequency, it.amplitude, phase = 1.1);
        frequency, amplitude := signal_dominant_frequency(x, RATE);
        // Bins are 48000/count Hz wide (over 10 Hz for 3000 samples), so this is well inside one.
        expect_close(frequency, it.frequency, .{ absolute = 0.01 }, tprint("% Hz over % samples", it.frequency, it.count));
        expect_close(amplitude, it.amplitude, .{ relative = 0.002 }, tprint("amplitude of % Hz", it.frequency));
    }
} @test

the_range_picks_among_tones :: (t: *Test) {
    loud := tone(8192, 300, 1);
    quiet := tone(8192, 2500.5, 0.1);
    mix := NewArray(8192, float64,, temp);
    for *mix it.* = loud[it_index] + quiet[it_index] + 3; // and a large DC offset, which must be ignored

    whole := signal_dominant_frequency(mix, RATE);
    expect_close(whole, 300, .{ absolute = 0.05 });
    upper := signal_dominant_frequency(mix, RATE, low = 1000);
    expect_close(upper, 2500.5, .{ absolute = 0.05 });
    lower, _ := signal_dominant_frequency(mix, RATE, high = 1000);
    expect_close(lower, 300, .{ absolute = 0.05 });

    none, none_amplitude := signal_dominant_frequency(mix, RATE, low = 5000, high = 4000);
    expect_equal(none, 0.0);
    expect_equal(none_amplitude, 0.0);
    short, _ := signal_dominant_frequency(float64.[1, 2, 3], RATE);
    expect_equal(short, 0.0);
} @test

zero_crossings_give_the_frequency :: (t: *Test) {
    expect_close(signal_zero_crossing_frequency(tone(48000, 440, 0.7, phase = 0.3), RATE), 440, .{ absolute = 1.0e-3 });
    expect_close(signal_zero_crossing_frequency(tone(4800, 1234.5, 0.1, phase = 2), RATE), 1234.5, .{ absolute = 0.01 });
    expect_equal(signal_zero_crossing_frequency(float64.[1, 1, 1], RATE), 0.0);
    // Two upward crossings, at 0.5 and 4.75 samples by interpolation: one period of 4.25 samples.
    expect_close(signal_zero_crossing_frequency(float64.[-1, 1, 1, -1, -3, 1], 1), 1 / 4.25, .{ absolute = 1.0e-12 });
} @test

cross_correlation_finds_the_delay :: (t: *Test) {
    a := noise(2000);
    for lag: s64.[37, 0, -12, 64] {
        b := NewArray(2000, float64,, temp);
        for *b {
            from := it_index - lag;
            it.* = ifx from >= 0 && from < a.count then a[from] else 0;
        }
        d := signal_delay(a, b, 64);
        expect_equal(d.samples, lag);
        expect_close(d.fractional, cast(float64) lag, .{ absolute = 0.05 }, tprint("lag %", lag));
        // Correlation over the overlap against both whole energies: a little under 1 by what was cut off.
        if !assert_that(d.correlation, greater_than(0.95)) || !assert_that(d.correlation, at_most(cast(float64) 1 + 1.0e-12)) print("lag %: correlation %\n", lag, d.correlation);
    }

    silent: [100] float64;
    s := signal_delay(silent, silent, 5);
    expect_equal(s.correlation, 0.0);
} @test

a_fraction_of_a_sample :: (t: *Test) {
    // A wide Gaussian pulse at 300 and its copy at 310.25: the parabola lands within a few hundredths.
    gaussian :: (centre: float64) -> [] float64 {
        result := NewArray(600, float64,, temp);
        for *result {
            x := (cast(float64) it_index - centre) / 8;
            it.* = exp(-0.5 * x * x);
        }
        return result;
    }
    d := signal_delay(gaussian(300), gaussian(310.25), 20);
    expect_equal(d.samples, 10);
    expect_close(d.fractional, 10.25, .{ absolute = 0.02 });
} @test

snr_of_a_known_error :: (t: *Test) {
    reference := NewArray(1000, float64,, temp);
    got := NewArray(1000, float64,, temp);
    noise: float64 = 0.01;  // not a literal in the ifx, which is a float32 on the official compiler
    for 0..999 {
        reference[it] = ifx it % 2 then 1.0 else -1.0;
        got[it] = reference[it] + (ifx it % 3 then noise else -noise);
    }
    // Signal energy 1000, noise energy 1000 * 1e-4: 40 dB.
    expect_close(signal_snr_db(got, reference), 40, .{ absolute = 1.0e-9 });
    expect_equal(signal_snr_db(reference, reference), FLOAT64_INFINITY);
    expect_equal(signal_snr_db(float32.[1], float32.[0]), -FLOAT64_INFINITY);
} @test

silence_has_no_frequency :: (t: *Test) {
    x: [4800] float64;
    for level: float64.[0, 0.1, -3, 1.0e200] for range: 0..1 {
        for * x it.* = level;
        frequency, amplitude := signal_dominant_frequency(x, RATE, low = ifx range then cast(float64) 990 else 0, high = ifx range then cast(float64) 1010 else -1);
        expect_equal(frequency, 0.0, tprint("a constant %", level));
        expect_equal(amplitude, 0.0, tprint("a constant %", level));
    }
    // A quiet tone beside a large constant is still one.
    quiet := tone(4800, 1000, 1.0e-6, offset = 1);
    frequency, amplitude := signal_dominant_frequency(quiet, RATE);
    expect_close(frequency, 1000, .{ absolute = 0.01 });
    expect_close(amplitude, 1.0e-6, .{ relative = 0.002 });
} @test

very_loud_and_very_quiet_tones :: (t: *Test) {
    // Their squares are too large or too small for a float64.
    for level: float64.[1.0e160, 1.0e300, 1.0e-170, 1.0e-300] {
        frequency, amplitude := signal_dominant_frequency(tone(4800, 1000, level, phase = 1), RATE);
        expect_close(frequency, 1000, .{ absolute = 0.01 }, tprint("level %", level));
        expect_close(amplitude, level, .{ relative = 0.002 }, tprint("level %", level));
    }
    loud := float64.[1.0e160, -1.0e160];
    near := float64.[1.0e160, -0.9e160];
    expect(is_a_nan(signal_snr_db(float64.[1.0e200, 1], float64.[1.0e200, 2])), "an energy that's too large");
    expect(is_a_nan(signal_snr_db(near, loud)), "two of them");
    expect_equal(signal_snr_db(loud, loud), FLOAT64_INFINITY);
} @test

a_nan_outside_the_middle_counts_too :: (t: *Test) {
    // More samples than the 8192 that are looked at.
    for at: s64.[5, 24000, 47999] for bad: float64.[no_level / no_level, FLOAT64_INFINITY] {
        x := tone(48000, 1000, 1);
        x[at] = bad;
        frequency, amplitude := signal_dominant_frequency(x, RATE);
        expect(is_a_nan(frequency) && is_a_nan(amplitude), tprint("% at %", bad, at));
    }
} @test

// By its bits: a comparison that's wrong with a NaN can't say so.
is_a_nan :: (x: float64) -> bool { return float_census(float64.[x]).nans == 1; }

no_level: float64;

a_nan_in_a_signal_shows_in_every_measurement :: (t: *Test) {
    nan := no_level / no_level;
    clean := tone(1000, 1000, 0.5);
    for at: s64.[0, 500, 999] {
        bad := tone(1000, 1000, 0.5);
        bad[at] = nan;
        expect(is_a_nan(signal_rms(bad)), "rms");
        expect(is_a_nan(signal_rms_db(bad)), "rms in dB");
        expect(is_a_nan(signal_peak(bad)), "peak");
        expect(is_a_nan(signal_peak_db(bad)), "peak in dB");
        expect(is_a_nan(signal_dc_offset(bad)), "offset");
        expect(is_a_nan(signal_zero_crossing_frequency(bad, RATE)), "zero crossings");
        frequency, amplitude := signal_dominant_frequency(bad, RATE);
        expect(is_a_nan(frequency) && is_a_nan(amplitude), "dominant frequency");
        expect(is_a_nan(signal_snr_db(bad, clean)), "snr of a bad signal");
        expect(is_a_nan(signal_snr_db(clean, bad)), "snr against a bad reference");
        for swapped: 0..1 {
            d := ifx swapped then signal_delay(bad, clean, 4) else signal_delay(clean, bad, 4);
            expect(is_a_nan(d.fractional) && is_a_nan(d.correlation), "delay");
        }
    }
    expect(is_a_nan(level_db(nan)), "level");
    expect(is_a_nan(signal_peak(float32.[0.5, cast(float32) nan, 0.25])), "a float32's peak");
} @test

an_infinity_gives_no_frequency_and_no_delay :: (t: *Test) {
    for infinity: float64.[FLOAT64_INFINITY, -FLOAT64_INFINITY] for at: s64.[0, 500, 999] {
        clean := tone(1000, 1000, 0.5);
        bad := tone(1000, 1000, 0.5);
        bad[at] = infinity;
        frequency, amplitude := signal_dominant_frequency(bad, RATE);
        expect(is_a_nan(frequency) && is_a_nan(amplitude), "dominant frequency");
        expect(is_a_nan(signal_zero_crossing_frequency(bad, RATE)), "zero crossings");
        for swapped: 0..1 {
            d := ifx swapped then signal_delay(bad, clean, 4) else signal_delay(clean, bad, 4);
            expect(is_a_nan(d.fractional) && is_a_nan(d.correlation), "delay");
        }
        expect_equal(signal_rms(bad), FLOAT64_INFINITY);
        expect_equal(signal_peak_db(bad), FLOAT64_INFINITY);
        expect_equal(signal_dc_offset(bad), infinity);
        expect_equal(signal_snr_db(bad, clean), -FLOAT64_INFINITY);
        expect(is_a_nan(signal_snr_db(clean, bad)), "snr against a bad reference");
    }
    // Both at once.
    both := float64.[FLOAT64_INFINITY, 1, 2, 3, 4, 5, -FLOAT64_INFINITY, 6];
    frequency, _ := signal_dominant_frequency(both, RATE);
    expect(is_a_nan(frequency), "dominant frequency of both");
} @test

floats_are_classed_by_their_bits :: (t: *Test) {
    smallest_normal32: u32 = 0x0080_0000;
    largest_denormal32: u32 = 0x007f_ffff;
    singles := float32.[0, 1, FLOAT32_NAN, -FLOAT32_INFINITY, (cast(*float32) *smallest_normal32).*, (cast(*float32) *largest_denormal32).*, -0.0, FLOAT32_INFINITY];
    c := float_census(singles);
    expect_equal(c.nans, 1);
    expect_equal(c.first_nan, 2);
    expect_equal(c.infinities, 2);
    expect_equal(c.first_infinity, 3);
    expect_equal(c.denormals, 1, "the smallest normal isn't a denormal, the largest denormal is");
    expect_equal(c.first_denormal, 5);

    smallest_denormal64: u64 = 1;
    doubles := float64.[FLOAT64_MAX, (cast(*float64) *smallest_denormal64).*, FLOAT64_NAN];
    d := float_census(doubles);
    expect_equal(d.denormals, 1);
    expect_equal(d.first_denormal, 1);
    expect_equal(d.nans, 1);
    expect_equal(d.infinities, 0);

    clean := float_census(float32.[0, -1, 1.0e30]);
    expect_equal(clean.nans + clean.infinities + clean.denormals, 0);
    expect_equal(clean.first_nan, -1);

    expect(expect_all_finite(float64.[0, 1, FLOAT64_MAX]));
    expect(expect_no_denormals(float32.[0, 1, -0.0]));
} @test

one_channel_of_interleaved_audio :: (t: *Test) {
    right := signal_channel(s16.[1, -1, 2, -2, 3, -3], 2, 1);
    defer array_free(right);
    expect_equal(right, float64.[-1, -2, -3]);
} @test
