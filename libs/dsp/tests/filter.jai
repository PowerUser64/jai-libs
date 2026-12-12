// Streaming and offline filtering: against SciPy's lfilter, sosfilt and filtfilt (golden data), against a plain
// difference equation, and against closed-form responses.
// The golden data (GOLDEN_*) is loaded once, by tests/filter_design.jai: every tests/*.jai is one build.
#import "Basic";
#import "Math";
#import "Random";
#import "Extensions/Testing";
#import "testkit";
#import "dsp";

biquad_matches_the_difference_equation :: (t: *Test) {
    // Direct form I, written out: y[n] = b0 x[n] + b1 x[n-1] + b2 x[n-2] - a1 y[n-1] - a2 y[n-2].
    kinds :: Dsp_Filter_Kind.[.LOWPASS, .HIGHPASS, .BANDPASS, .BANDSTOP, .ALLPASS, .PEAKING, .LOW_SHELF, .HIGH_SHELF];
    for kind: kinds {
        c := design_rbj(kind, 1500, 44100, 3, 9);
        f64: Biquad(float64);
        f32: Biquad;
        init(*f64, c);
        init(*f32, c);
        x1, x2, y1, y2: float64;
        for n: 0..499 {
            x := test_input(n);
            y := c.b0 * x + c.b1 * x1 + c.b2 * x2 - c.a1 * y1 - c.a2 * y2;
            x2, x1 = x1, x;
            y2, y1 = y1, y;
            expect_near(tick(*f64, x), y, 1.0e-12);
            expect_near(tick(*f32, cast(float32) x), y, 1.0e-4);
        }
    }
} @test

sos_filter_matches_sosfilt :: (t: *Test) {
    sos := golden_sos(GOLDEN_SOSFILT_SOS);
    f64: Sos_Filter(float64);
    init(*f64, sos);
    out := NewArray(GOLDEN_SIGNAL.count, float64);
    defer array_free(out);
    process(*f64, GOLDEN_SIGNAL, out);
    for GOLDEN_SOSFILT expect_near(out[it_index], it, 1.0e-12);

    // Block by block, sample by sample and offline all agree.
    reset(*f64);
    i := 0;
    sizes :: int.[1, 7, 64, 3, 100];
    while i < GOLDEN_SIGNAL.count {
        n := min(sizes[i % sizes.count], GOLDEN_SIGNAL.count - i);
        block := array_view(out, i, n);
        for *block it.* = GOLDEN_SIGNAL[i + it_index];
        process(*f64, block);
        i += n;
    }
    for GOLDEN_SOSFILT expect_near(out[it_index], it, 1.0e-12);
    reset(*f64);
    for GOLDEN_SOSFILT expect_near(tick(*f64, GOLDEN_SIGNAL[it_index]), it, 1.0e-12);
    y := sosfilt(sos, GOLDEN_SIGNAL);
    defer array_free(y);
    for GOLDEN_SOSFILT expect_near(y[it_index], it, 1.0e-12);

    // float32 throughout.
    f32: Sos_Filter(float32);
    init(*f32, sos);
    for GOLDEN_SOSFILT expect_near(tick(*f32, cast(float32) GOLDEN_SIGNAL[it_index]), it, 1.0e-5);
} @test

set_coefficients_keeps_the_state :: (t: *Test) {
    a := design_butterworth(4, 1000, 48000);
    b := design_butterworth(4, 1200, 48000);
    running: Sos_Filter(float64);
    init(*running, a);
    reference: Sos_Filter(float64);
    init(*reference, a);
    for 0..99 {
        tick(*running, test_input(it));
        tick(*reference, test_input(it));
    }
    set_coefficients(*running, b);
    // The same as switching every section's coefficients by hand, keeping their state.
    for s: 0..reference.count - 1 set_coefficients(*reference.sections[s], b.sections[s]);
    for 100..199 expect_equal(tick(*running, test_input(it)), tick(*reference, test_input(it)));
    // And unlike starting again.
    fresh: Sos_Filter(float64);
    init(*fresh, b);
    assert_that(abs(tick(*fresh, 0) - tick(*running, 0)), greater_than(1.0e-6));
} @test

lfilter_matches_scipy :: (t: *Test) {
    y := lfilter(GOLDEN_BA_B, GOLDEN_BA_A, GOLDEN_SIGNAL);
    defer array_free(y);
    for GOLDEN_LFILTER expect_near(y[it_index], it, 1.0e-12);
    fir := lfilter(.[0.5, 0.25, -0.75, 0.125], .[2], GOLDEN_SIGNAL);
    defer array_free(fir);
    for GOLDEN_LFILTER_FIR expect_near(fir[it_index], it, 1.0e-15);
    // float32 in, float32 out, float64 inside.
    x32 := NewArray(GOLDEN_SIGNAL.count, float32);
    defer array_free(x32);
    for GOLDEN_SIGNAL x32[it_index] = cast(float32) it;
    y32 := lfilter(GOLDEN_BA_B, GOLDEN_BA_A, x32);
    defer array_free(y32);
    for GOLDEN_LFILTER expect_near(y32[it_index], it, 1.0e-5);
} @test

filtfilt_matches_scipy :: (t: *Test) {
    // Checks and frees a result.
    check :: (got: [] $T, want: [] float64, tolerance: float64, loc := #caller_location) {
        defer array_free(got);
        if !expect_equal(got.count, want.count) return;
        for want if !expect_near(got[it_index], it, tolerance, loc) break;
    }
    y, e := filtfilt(GOLDEN_BA_B, GOLDEN_BA_A, GOLDEN_SIGNAL);
    expect(!e);
    check(y, GOLDEN_FILTFILT_ODD, 1.0e-12);
    y, e = filtfilt(GOLDEN_BA_B, GOLDEN_BA_A, GOLDEN_SIGNAL, .EVEN);
    check(y, GOLDEN_FILTFILT_EVEN, 1.0e-12);
    y, e = filtfilt(GOLDEN_BA_B, GOLDEN_BA_A, GOLDEN_SIGNAL, .CONSTANT);
    check(y, GOLDEN_FILTFILT_CONSTANT, 1.0e-12);
    y, e = filtfilt(GOLDEN_BA_B, GOLDEN_BA_A, GOLDEN_SIGNAL, pad = 10);
    check(y, GOLDEN_FILTFILT_PAD_10, 1.0e-12);
    y, e = filtfilt(GOLDEN_BA_B, GOLDEN_BA_A, GOLDEN_SIGNAL, .NONE);
    check(y, GOLDEN_FILTFILT_NONE, 1.0e-12);
    s, e2 := filtfilt(golden_sos(GOLDEN_SOSFILT_SOS), GOLDEN_SIGNAL);
    expect(!e2);
    check(s, GOLDEN_SOSFILTFILT, 1.0e-12);
    s, e2 = filtfilt(golden_sos(GOLDEN_SOSFILTFILT_ODD_ORDER_SOS), GOLDEN_SIGNAL);
    check(s, GOLDEN_SOSFILTFILT_ODD_ORDER, 1.0e-12);
    x32 := NewArray(GOLDEN_SIGNAL.count, float32);
    defer array_free(x32);
    for GOLDEN_SIGNAL x32[it_index] = cast(float32) it;
    y32, e3 := filtfilt(golden_sos(GOLDEN_SOSFILT_SOS), x32);
    check(y32, GOLDEN_SOSFILTFILT, 1.0e-5);
    // Too short for the padding: SciPy's padlen is 3 * 4 = 12 for a third-order filter.
    _, short := filtfilt(GOLDEN_BA_B, GOLDEN_BA_A, array_view(GOLDEN_SIGNAL, 0, 12));
    expect(short != "");
    ok, fine := filtfilt(GOLDEN_BA_B, GOLDEN_BA_A, array_view(GOLDEN_SIGNAL, 0, 13));
    array_free(ok);
    expect(fine == "");
} @test

filtfilt_has_zero_phase :: (t: *Test) {
    // A sine in the transition band comes out scaled by |H|^2 and not shifted, away from the ends.
    rate: float64 = 8000;
    sos := design_butterworth(4, 1000, rate);
    f: float64 = 900;
    x := NewArray(4000, float64);
    defer array_free(x);
    for *x it.* = sin(TAU64 * f * it_index / rate + 0.3);
    y := filtfilt(sos, x);
    defer array_free(y);
    g := response_at(sos, f, rate);
    for 1000..2999 expect_near(y[it], g * g * x[it], 1.0e-9);
    // One pass, by contrast, is shifted.
    one := sosfilt(sos, x);
    defer array_free(one);
    worst: float64;
    for 1000..2999 worst = max_or_nan(worst, abs(one[it] - g * x[it]));
    assert_that(worst, greater_than(0.1));
} @test

svf_matches_rbj :: (t: *Test) {
    kinds :: Dsp_Filter_Kind.[.LOWPASS, .HIGHPASS, .BANDPASS, .BANDSTOP, .ALLPASS, .PEAKING, .LOW_SHELF, .HIGH_SHELF];
    for kind: kinds {
        for fc: float64.[100, 2000, 11000] for q : float64.[0.5, SQRTH, 6] {
            for gain: float64.[-9, 12] {
                c := design_rbj(kind, fc, 48000, q, gain);
                b: Biquad(float64);
                init(*b, c);
                s: Svf(float64);
                init(*s, kind, fc, 48000, q, gain);
                for n: 0..299 {
                    x := test_input(n);
                    want := tick(*b, x);
                    if !expect_near(tick(*s, x), want, 1.0e-10) {
                        log("% at % Hz, Q %", kind, fc, q);
                        break;
                    }
                }
            }
        }
    }
    // tick_outputs gives the lowpass, bandpass and highpass at once.
    s: Svf(float64);
    init(*s, .ALLPASS, 3000, 48000, 2);
    lp, bp, hp: Biquad(float64);
    init(*lp, design_rbj(.LOWPASS, 3000, 48000, 2));
    init(*bp, design_rbj(.BANDPASS, 3000, 48000, 2));
    init(*hp, design_rbj(.HIGHPASS, 3000, 48000, 2));
    for n: 0..199 {
        x := test_input(n);
        low, band, high := tick_outputs(*s, x);
        expect_near(low, tick(*lp, x), 1.0e-10);
        expect_near(band, tick(*bp, x), 1.0e-10);
        expect_near(high, tick(*hp, x), 1.0e-10);
    }
} @test

svf_stays_bounded_under_fast_cutoff_sweeps :: (t: *Test) {
    // Full-scale noise through a resonant lowpass whose cutoff jumps anywhere from 20 Hz to 20 kHz every sample.
    // The trapezoidal SVF stays bounded; a direct-form biquad whose coefficients jump the same way doesn't.
    random_seed(1234);
    rate: float64 = 48000;
    q: float64 = 8;
    s: Svf(float32);
    init(*s, .LOWPASS, 1000, rate, q);
    b: Biquad(float32);
    init(*b, design_rbj(.LOWPASS, 1000, rate, q));
    svf_peak, biquad_peak: float64;
    for 0..199999 {
        fc := 20 * pow(cast(float64) 1000, random_get_zero_to_one());
        x := random_get_within_range(-1, 1);
        set_cutoff(*s, fc);
        y := tick(*s, x);
        svf_peak = max_or_nan(svf_peak, abs(cast(float64) y));
        set_coefficients(*b, design_rbj(.LOWPASS, fc, rate, q));
        z := tick(*b, x);
        if !is_nan(z) biquad_peak = max_or_nan(biquad_peak, abs(cast(float64) z));
        else biquad_peak = FLOAT64_INFINITY;
    }
    log("peak under the sweep: Svf %, direct-form Biquad %", svf_peak, biquad_peak);
    if !assert_that(svf_peak, less_than(4 * q)) print("the Svf's output reached %\n", svf_peak);
    if !assert_that(biquad_peak, greater_than(4 * q)) print("the Biquad's output stayed within %: the sweep doesn't stress the filters\n", biquad_peak);

    // Swept through a buffer of cutoffs, the same.
    input, output, cutoff: [512] float32;
    for i: 0..511 {
        input[i] = cast(float32) test_input(i);
        cutoff[i] = cast(float32) (ifx i % 2 then 19000 else 30);
    }
    process(*s, input, output, cutoff);
    for output assert_that(abs(it), less_than(4 * q));
} @test

one_pole_is_3db_down_at_its_cutoff :: (t: *Test) {
    for rate: float64.[8000, 48000] for fc : float64.[10, 500, 3000] {
        lp: One_Pole(float64);
        init(*lp, .LOWPASS, fc, rate);
        hp: One_Pole(float64);
        init(*hp, .HIGHPASS, fc, rate);
        expect_near(measured_gain_db(*lp, fc, rate), -3.0102999566398120, 1.0e-6);
        expect_near(measured_gain_db(*hp, fc, rate), -3.0102999566398120, 1.0e-6);
        // DC and Nyquist.
        reset(*lp);
        reset(*hp);
        for 1..cast(int) (40 * rate / fc) {
            tick(*lp, 1);
            tick(*hp, 1);
        }
        expect_near(tick(*lp, 1), 1, 1.0e-9);
        expect_near(tick(*hp, 1), 0, 1.0e-9);
    }
} @test

dc_blocker_removes_dc :: (t: *Test) {
    d: Dc_Blocker(float64);
    init(*d, 48000, cutoff = 10);
    // A sine on an offset: the offset goes, the sine stays.
    for n: 0..47999 tick(*d, 0.5 + 0.25 * sin(TAU64 * 1000 * n / 48000));
    peak, mean: float64;
    for n: 48000..48000 + 4799 {
        y := tick(*d, 0.5 + 0.25 * sin(TAU64 * 1000 * n / 48000));
        peak = max_or_nan(peak, abs(y));
        mean += y / 4800;
    }
    expect_near(mean, 0, 1.0e-4);
    expect_near(peak, 0.25, 0.25 * 0.001);
} @test

zero_values_pass_signal_through :: (t: *Test) {
    b: Biquad;
    s: Sos_Filter;
    v: Svf;
    p: One_Pole;
    for 0..99 {
        x := cast(float32) test_input(it);
        expect_equal(tick(*b, x), x);
        expect_equal(tick(*s, x), x);
        expect_equal(tick(*v, x), x);
        expect_equal(tick(*p, x), x);
    }
    buffer: [8] float32 = .[1, 2, 3, 4, 5, 6, 7, 8];
    out: [8] float32;
    process(*s, buffer, out);
    expect_equal(out, buffer);
} @test

#scope_file

test_input :: (n: int) -> float64 {
    if n == 0 return 1;
    return 0.5 * sin(0.37 * n) + 0.3 * sin(2.1 * n + 1) - 0.2 * cos(0.05 * n);
}

golden_sos :: (rows: [] float64) -> Sos {
    sos: Sos;
    for i: 0..rows.count / 6 - 1 {
        r := array_view(rows, 6 * i, 6);
        add_section(*sos, .{ r[0], r[1], r[2], r[4], r[5] });
    }
    return sos;
}

// The gain of a streaming filter at f, from its impulse response's transform.
measured_gain_db :: (f: *$F, frequency: float64, rate: float64) -> float64 {
    reset(f);
    re, im: float64;
    w := TAU64 * frequency / rate;
    for n: 0..cast(int) (60 * rate / frequency) + 4000 {
        h := tick(f, ifx n == 0 then 1.0 else 0.0);
        re += h * cos(w * n);
        im -= h * sin(w * n);
    }
    return 10 * log(re * re + im * im) / log(cast(float64) 10);
}

is_nan :: (x: float32) -> bool {
    return !(x == x);
}
