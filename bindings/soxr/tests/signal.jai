// What the resampler does to a signal, checked against the analytic sine at the new rate: frequency, amplitude, phase,
// and how much of a tone above the new Nyquist frequency gets through.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "soxr";
#import "testkit"; // signal_zero_crossing_frequency, signal_rms, level_db

// A sine of `amplitude` at `frequency` Hz, sampled at `rate`, starting at phase 0, from `context.allocator`.
make_sine :: ($T: Type, count: int, frequency: float64, rate: float64, amplitude := 0.5) -> [] T {
    result := NewArray(count, T);
    for *result {
        value := amplitude * sin(TAU64 * frequency * it_index / rate);
        #if T == s16 it.* = cast(s16) round(value * 32767);
        else it.* = cast(T) value;
    }
    return result;
}

round :: (x: float64) -> float64 {
    return floor(x + 0.5);
}

// The least-squares fit of `a sin(wt) + b cos(wt)` to samples [from, to) of `y`, at the expected frequency. Returns
// the amplitude, the phase relative to a sine that starts at 0 at sample 0, and the RMS of what's left.
Fit :: struct {
    amplitude: float64;
    phase: float64;
    residual: float64;
}

fit_sine :: (y: [] $T, frequency: float64, rate: float64, from: int, to: int, scale := 1.0) -> Fit {
    ss, sc, cc, ys, yc: float64;
    for n: from..to - 1 {
        w := TAU64 * frequency * n / rate;
        s := sin(w);
        c := cos(w);
        v := cast(float64) y[n] * scale;
        ss += s * s;
        sc += s * c;
        cc += c * c;
        ys += v * s;
        yc += v * c;
    }
    determinant := ss * cc - sc * sc;
    a := (ys * cc - yc * sc) / determinant;
    b := (yc * ss - ys * sc) / determinant;
    residual: float64;
    for n: from..to - 1 {
        w := TAU64 * frequency * n / rate;
        d := cast(float64) y[n] * scale - (a * sin(w) + b * cos(w));
        residual += d * d;
    }
    return .{ sqrt(a * a + b * b), atan2(b, a), sqrt(residual / (to - from)) };
}

// A 1 kHz sine through each conversion asked for, compared with the sine sampled directly at the new rate. soxr's
// linear-phase output is aligned with its input, so the phase expected is that of the input: 0.
Conversion :: struct {
    from: float64;
    to: float64;
}

CONVERSIONS :: Conversion.[
    .{ 44100, 48000 }, .{ 48000, 44100 }, // the usual pair
    .{ 22050, 44100 }, // 2x
    .{ 48000, 16000 }, // 1/3
    .{ 44100, 8000 }, // far down
];

check_sine :: (t: *Test, $T: Type, quality: Soxr_Quality, amplitude_tolerance: float64, phase_tolerance: float64, worst_residual_db: float64) {
    FREQUENCY :: 1000.0;
    AMPLITUDE :: 0.5;
    for c: CONVERSIONS {
        input := make_sine(T, cast(int) c.from, FREQUENCY, c.from, AMPLITUDE); // one second
        defer array_free(input);
        out, error := resample(input, c.from, c.to, quality = quality);
        defer array_free(out);
        expect_equal(error, "");
        expect_equal(out.count, cast(int) c.to);
        if out.count != cast(int) c.to continue;

        // The middle, away from the edges, where the filter sees silence before and after the signal.
        from := out.count / 10;
        to := out.count - out.count / 10;
        scale := ifx T == s16 then 1.0 / 32767 else 1.0;
        fit := fit_sine(out, FREQUENCY, c.to, from, to, scale);
        frequency := signal_zero_crossing_frequency(array_view(out, from, to - from), c.to); // from interpolated upward zero crossings
        residual_db := level_db(fit.residual / (AMPLITUDE / sqrt(2.0)));
        label := tprint("% % % -> %", T, quality, c.from, c.to);
        if !assert_that(abs(frequency - FREQUENCY), less_than(0.01)) print("%: frequency %, not %\n", label, frequency, FREQUENCY);
        if !assert_that(abs(fit.amplitude / AMPLITUDE - 1), less_than(amplitude_tolerance)) print("%: amplitude %, not %\n", label, fit.amplitude, AMPLITUDE);
        if !assert_that(abs(fit.phase), less_than(phase_tolerance)) print("%: phase % rad, not 0\n", label, fit.phase);
        if !assert_that(residual_db, less_than(worst_residual_db)) print("%: residual % dB, worse than % dB\n", label, residual_db, worst_residual_db);
        print("    %: frequency %, amplitude %, phase %, residual % dB\n", label, frequency, fit.amplitude, fit.phase, residual_db);
    }
}

// 20 bits: a ripple of 0.01 dB at most is 0.12% of the amplitude. float32 holds about 144 dB.
sine_survives_high_quality :: (t: *Test) {
    check_sine(t, float32, .HIGH, amplitude_tolerance = 0.0012, phase_tolerance = 1.0e-4, worst_residual_db = -110);
} @test

// 28 bits through the double-precision engine: limited by the 64-bit float only.
sine_survives_very_high_quality :: (t: *Test) {
    check_sine(t, float64, .VERY_HIGH, amplitude_tolerance = 0.0012, phase_tolerance = 1.0e-6, worst_residual_db = -150);
} @test

// 16-bit input and output: the residual is the rounding noise of 16 bits and its dither, about -98 dB for this level.
sine_survives_in_16_bits :: (t: *Test) {
    check_sine(t, s16, .MEDIUM, amplitude_tolerance = 0.004, phase_tolerance = 1.0e-3, worst_residual_db = -85);
} @test

// The quick recipe is cubic interpolation, not a filter, but 1 kHz is far enough below every Nyquist here.
sine_survives_quick_quality :: (t: *Test) {
    check_sine(t, float32, .QUICK, amplitude_tolerance = 0.001, phase_tolerance = 1.0e-3, worst_residual_db = -70);
} @test

// A 10 kHz tone resampled from 48 kHz to 16 kHz, whose Nyquist frequency is 8 kHz, can't be represented: whatever comes
// out is aliasing. Each recipe documents its stopband attenuation as 6.02 dB per bit of precision.
stopband_attenuation :: (quality: Soxr_Quality) -> float64 {
    input := make_sine(float64, 48000, 10000, 48000, amplitude = 1);
    defer array_free(input);
    out, error := resample(input, 48000, 16000, quality = quality);
    defer array_free(out);
    if error || out.count != 16000 return 0;
    // Away from the edges, where the tone starts and stops abruptly and so has energy below 8 kHz.
    return -level_db(signal_rms(array_view(out, 4000, 8000)) / (1 / sqrt(2.0)));
}

tones_above_the_new_nyquist_are_suppressed :: (t: *Test) {
    BITS :: int.[0, 16, 16, 16, 20, 24, 28, 32];
    attenuation: [8] float64;
    for quality: enum_values_as_enum(Soxr_Quality) {
        index := cast(int) quality;
        attenuation[index] = stopband_attenuation(quality);
        print("    %: % dB\n", quality, attenuation[index]);
        if quality == .QUICK continue;
        // A little under the nominal figure is allowed; the 32-bit recipe is limited by float64 arithmetic.
        documented := min(6.02 * BITS[index], 170.0);
        if !assert_that(attenuation[index], greater_than(documented - 6)) print("% suppressed aliasing by % dB, documented about % dB\n", quality, attenuation[index], documented);
    }
    // The cubic interpolation of .QUICK has no stopband to speak of.
    if !assert_that(attenuation[Soxr_Quality.QUICK], less_than(60)) print("QUICK suppressed aliasing by % dB, more than cubic interpolation can\n", attenuation[Soxr_Quality.QUICK]);
    if !assert_that(attenuation[Soxr_Quality.VERY_HIGH] - attenuation[Soxr_Quality.QUICK], greater_than(80)) print("VERY_HIGH should suppress aliasing far more than QUICK\n");
    if !assert_that(attenuation[Soxr_Quality.HIGH], greater_than(attenuation[Soxr_Quality.LOW] + 15)) print("HIGH should suppress aliasing more than LOW\n");
} @test

// A minimum-phase filter's phase varies with frequency, so a sine can't come out in phase with the input as it does
// with the linear-phase default above, which is the only sign that the option took effect. soxr lines up the peak of
// the filter's impulse response, so the shift at 1 kHz is small; its amplitude stays.
minimum_phase_shifts_the_signal :: (t: *Test) {
    input := make_sine(float32, 44100, 1000, 44100);
    defer array_free(input);
    for phase: Soxr_Phase.[.LINEAR, .INTERMEDIATE, .MINIMUM] {
        out, error := resample(input, 44100, 48000, phase = phase);
        defer array_free(out);
        expect_equal(error, "");
        if out.count != 48000 continue;
        fit := fit_sine(out, 1000, 48000, 4800, 43200);
        print("    %: phase % rad, amplitude %\n", phase, fit.phase, fit.amplitude);
        if phase == .LINEAR { if !assert_that(abs(fit.phase), less_than(1.0e-4)) print("linear phase shifted 1 kHz by % rad\n", fit.phase); }
        else { if !assert_that(abs(fit.phase), greater_than(0.01)) print("% phase shifted 1 kHz by only % rad\n", phase, fit.phase); }
        if !assert_that(abs(fit.amplitude - 0.5), less_than(0.001)) print("% phase gave amplitude %\n", phase, fit.amplitude);
    }
} @test

// Each recipe keeps frequencies up to its passband's end and attenuates them above, up to the new Nyquist frequency.
// `steep` moves the passband's end to about 99% (soxr.c: 1 - 0.01 / its 3 dB factor). At 48 kHz to 44.1 kHz, 97% of the new Nyquist is 21389 Hz: within the steep
// passband, and past the end of `.HIGH`'s usual one, which soxr sets a few percent lower.
steep_filters_keep_more_of_the_band :: (t: *Test) {
    FREQUENCY :: 0.97 * 22050;
    input := make_sine(float64, 48000, FREQUENCY, 48000);
    defer array_free(input);
    gain :: (input: [] float64, steep: bool) -> float64 {
        r := open_resampler(48000, 44100, options = .{ input_type = .FLOAT64, output_type = .FLOAT64, steep = steep });
        defer close(*r);
        out: [..] float64;
        defer array_free(out);
        if process(*r, input, *out) || flush(*r, *out) || out.count != 44100 return 0;
        return fit_sine(out, FREQUENCY, 44100, 4410, 39690).amplitude / 0.5;
    }
    normal := level_db(gain(input, false));
    steep := level_db(gain(input, true));
    print("    21389 Hz: % dB, steep % dB\n", normal, steep);
    if !assert_that(normal, less_than(-1)) print("97 percent of Nyquist came through .HIGH at % dB, as if inside its passband\n", normal);
    if !assert_that(abs(steep), less_than(0.01)) print("97 percent of Nyquist came through a steep .HIGH at % dB, as if outside a passband ending near 99 percent\n", steep);
} @test
