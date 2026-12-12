// Filter design: coefficients and responses against SciPy's (golden data from tools/oracle/filters.py) and against
// closed-form values.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "dsp";

#load "golden/filters.jai";
#load "golden/k_weighting.jai";

iir_sections_match_scipy :: (t: *Test) {
    worst: float64 = 0.0;
    for c: GOLDEN_SOS {
        sos, error := design_golden(c);
        name := tprint("%(%) % order % at % Hz", c.family, c.param, c.kind, c.order, c.rate);
        if !expect(!error, tprint("%: %", name, error)) continue;
        if !expect_equal(sos.count, c.sos.count / 6, name) continue;
        for s: sos {
            row := array_view(c.sos, 6 * it_index, 6);
            expect_equal(row[3], 1.0, name);
            // Relative to the largest coefficient of each polynomial: b may be tiny, as for a narrow lowpass.
            scale_b := max(abs(row[0]), abs(row[1]), abs(row[2]));
            scale_a := max(cast(float64) 1, abs(row[4]), abs(row[5]));
            got := float64.[s.b0, s.b1, s.b2, s.a1, s.a2];
            want := float64.[row[0], row[1], row[2], row[4], row[5]];
            for j: 0..4 {
                e := abs(got[j] - want[j]) / ifx j < 3 then scale_b else scale_a;
                worst = max_or_nan(worst, e);
                if !assert_that(e, at_most(1.0e-9)) {
                    print("%: section % coefficient % is %, SciPy has %\n", name, it_index, j, got[j], want[j]);
                    break s;
                }
            }
        }
    }
    log("largest relative coefficient error over % designs: %", GOLDEN_SOS.count, formatFloat(worst, mode = .SCIENTIFIC));
} @test

iir_impulse_responses_match_scipy :: (t: *Test) {
    worst64, worst32: float64;
    for c: GOLDEN_SOS {
        sos := design_golden(c);
        name := tprint("%(%) % order % at % Hz", c.family, c.param, c.kind, c.order, c.rate);
        peak: float64 = 0.0;
        for c.impulse peak = max_or_nan(peak, abs(it));
        f64: Sos_Filter(float64);
        f32: Sos_Filter(float32);
        init(*f64, sos);
        init(*f32, sos);
        for want, i: c.impulse {
            x := ifx i == 0 then 1.0 else 0.0;
            e64 := abs(tick(*f64, x) - want) / peak;
            e32 := abs(cast(float64) tick(*f32, cast(float32) x) - want) / peak;
            worst64 = max_or_nan(worst64, e64);
            worst32 = max_or_nan(worst32, e32);
            if !assert_that(e64, at_most(1.0e-9)) {
                print("%: float64 sample % off by % of the peak\n", name, i, e64);
                break;
            }
            // float32 coefficients move the poles of these filters by up to about 1e-7; the response follows.
            if !assert_that(e32, at_most(1.0e-4)) {
                print("%: float32 sample % off by % of the peak\n", name, i, e32);
                break;
            }
        }
    }
    log("largest impulse-response error relative to the peak: float64 %, float32 %", formatFloat(worst64, mode = .SCIENTIFIC), formatFloat(worst32, mode = .SCIENTIFIC));
} @test

designs_are_stable :: (t: *Test) {
    for c: GOLDEN_SOS {
        sos := design_golden(c);
        if !assert_that(pole_radius(sos), less_than(1)) print("%(%) % order %: pole radius %\n", c.family, c.param, c.kind, c.order, pole_radius(sos));
    }
    // A pole on or outside the unit circle is reported as such.
    expect_near(pole_radius(Biquad_Coefficients.{ 1, 0, 0, 0, 1.0 }), 1, 1.0e-15);
    expect_near(pole_radius(Biquad_Coefficients.{ 1, 0, 0, -2.5, 1.0 }), 2, 1.0e-15);
} @test

butterworth_is_3db_down_at_its_edges :: (t: *Test) {
    HALF_POWER_DB :: -3.0102999566398120;
    for order: 1..MAX_IIR_ORDER {
        for rate: float64.[8000, 44100, 48000, 96000] {
            fc := rate * (0.01 + 0.45 * order / MAX_IIR_ORDER) / 2;
            lp := design_butterworth(order, fc, rate);
            expect_near(magnitude_db(lp, fc, rate), HALF_POWER_DB, 1.0e-9);
            expect_near(response_at(lp, 0, rate), 1, 1.0e-9);
            if !assert_that(response_at(lp, rate / 2, rate), less_than(1.0e-6)) print("order %: lowpass gain at Nyquist %\n", order, response_at(lp, rate / 2, rate));
            hp := design_butterworth(order, fc, rate, .HIGHPASS);
            expect_near(magnitude_db(hp, fc, rate), HALF_POWER_DB, 1.0e-9);
            expect_near(response_at(hp, rate / 2, rate), 1, 1.0e-9);
            assert_that(response_at(hp, 0, rate), less_than(1.0e-6));
            lo := rate * 0.05;
            hi := rate * 0.3;
            bp := design_butterworth(order, lo, rate, .BANDPASS, upper = hi);
            expect_near(magnitude_db(bp, lo, rate), HALF_POWER_DB, 1.0e-9);
            expect_near(magnitude_db(bp, hi, rate), HALF_POWER_DB, 1.0e-9);
            bs := design_butterworth(order, lo, rate, .BANDSTOP, upper = hi);
            expect_near(magnitude_db(bs, lo, rate), HALF_POWER_DB, 1.0e-9);
            expect_near(magnitude_db(bs, hi, rate), HALF_POWER_DB, 1.0e-9);
            expect_near(response_at(bs, 0, rate), 1, 1.0e-9);
        }
    }
} @test

chebyshev_edges_have_the_designed_gain :: (t: *Test) {
    for order: 1..10 {
        rate: float64 = 48000.0;
        fc: float64 = 3000.0;
        c1 := design_chebyshev1(order, 0.5, fc, rate);
        expect_near(magnitude_db(c1, fc, rate), -0.5, 1.0e-9);
        // DC is at the top of the ripple for odd orders and at the bottom for even ones.
        expect_near(magnitude_db(c1, 0, rate), ifx order % 2 then 0.0 else -0.5, 1.0e-9);
        c2 := design_chebyshev2(order, 45, fc, rate, .HIGHPASS);
        expect_near(magnitude_db(c2, fc, rate), -45, 1.0e-9);
        expect_near(magnitude_db(c2, rate / 2, rate), 0, 1.0e-9);
        // The stopband never rises above -45 dB.
        for i: 0..99 {
            f := fc * i / 100;
            if !assert_that(magnitude_db(c2, f, rate), at_most(cast(float64) -45 + 1.0e-9)) print("order %: % dB at % Hz\n", order, magnitude_db(c2, f, rate), f);
        }
    }
} @test

bessel_normalizations_hold_at_the_cutoff :: (t: *Test) {
    for order: 1..MAX_IIR_ORDER {
        rate: float64 = 48000;
        fc: float64 = 2000;
        // .PHASE and .DELAY scale the same poles differently, both with unit gain at DC.
        phase := design_bessel(order, fc, rate);
        expect_near(response_at(phase, 0, rate), 1, 1.0e-9);
        delay := design_bessel(order, fc, rate, norm = .DELAY);
        expect_near(response_at(delay, 0, rate), 1, 1.0e-9);
        mag := design_bessel(order, fc, rate, norm = .MAGNITUDE);
        expect_near(magnitude_db(mag, fc, rate), -3.0102999566398120, 1.0e-9);
        expect_near(response_at(mag, 0, rate), 1, 1.0e-9);
        // The delay-normalized prototype has a group delay of 1 / wc at DC, wc its (prewarped) cutoff; through the
        // bilinear transform that is 1 / (2 tan(pi fc / rate)) samples. Measured by the phase slope near DC.
        df: float64 = 0.01;
        _, p1 := response_at(delay, df, rate);
        samples := -p1 / (TAU64 * df / rate);
        expect_near(samples, 1 / (2 * tan(PI64 * fc / rate)), 1.0e-6);
    }
} @test

rbj_designs_meet_the_cookbook :: (t: *Test) {
    rate: float64 = 48000.0;
    for f0: float64.[50, 1000, 5000, 15000] {
        for q: float64.[0.5, SQRTH, 2, 10] {
            lp := design_rbj(.LOWPASS, f0, rate, q);
            expect_near(response_at(lp, f0, rate), q, 1.0e-9 * q);
            expect_near(response_at(lp, 0, rate), 1, 1.0e-9);
            assert_that(response_at(lp, rate / 2, rate), less_than(1.0e-9));
            hp := design_rbj(.HIGHPASS, f0, rate, q);
            expect_near(response_at(hp, f0, rate), q, 1.0e-9 * q);
            expect_near(response_at(hp, rate / 2, rate), 1, 1.0e-9);
            bp := design_rbj(.BANDPASS, f0, rate, q);
            expect_near(response_at(bp, f0, rate), 1, 1.0e-9);
            // Its -3 dB edges w1, w2 satisfy, through the bilinear transform's warping,
            // tan(w2/2) - tan(w1/2) = tan(w0/2) / Q and tan(w1/2) tan(w2/2) = tan(w0/2)^2.
            f1, f2 := half_power_edges(bp, f0, rate);
            t0, t1, t2 := tan(PI64 * f0 / rate), tan(PI64 * f1 / rate), tan(PI64 * f2 / rate);
            expect_near((t2 - t1) / (t0 / q), 1, 1.0e-9);
            expect_near(t1 * t2 / (t0 * t0), 1, 1.0e-9);
            notch := design_rbj(.BANDSTOP, f0, rate, q);
            assert_that(response_at(notch, f0, rate), less_than(1.0e-9));
            expect_near(response_at(notch, 0, rate), 1, 1.0e-9);
            ap := design_rbj(.ALLPASS, f0, rate, q);
            for i: 0..20 expect_near(response_at(ap, rate / 2 * i / 21, rate), 1, 1.0e-9);
            _, phase := response_at(ap, f0, rate);
            expect_near(abs(phase), PI64, 1.0e-9);
            for gain: float64.[-12, 6, 15] {
                peak := design_rbj(.PEAKING, f0, rate, q, gain);
                expect_near(magnitude_db(peak, f0, rate), gain, 1.0e-9);
                expect_near(magnitude_db(peak, 0, rate), 0, 1.0e-9);
                low := design_rbj(.LOW_SHELF, f0, rate, q, gain);
                expect_near(magnitude_db(low, 0, rate), gain, 1.0e-9);
                expect_near(magnitude_db(low, f0, rate), gain / 2, 1.0e-9);
                expect_near(magnitude_db(low, rate / 2, rate), 0, 1.0e-9);
                high := design_rbj(.HIGH_SHELF, f0, rate, q, gain);
                expect_near(magnitude_db(high, 0, rate), 0, 1.0e-9);
                expect_near(magnitude_db(high, f0, rate), gain / 2, 1.0e-9);
                expect_near(magnitude_db(high, rate / 2, rate), gain, 1.0e-9);
            }
        }
    }
} @test

rbj_bandwidth_and_slope :: (t: *Test) {
    rate: float64 = 48000;
    // The cookbook's bandwidth formula is exact in the prewarped domain: the -3 dB edges are BW w0 / sin(w0) octaves
    // apart there, log2(tan(pi f2 / rate) / tan(pi f1 / rate)). In plain octaves it's an approximation that drifts
    // upwards in frequency: 1 octave at 3 kHz and 48 kHz comes out as 0.99798.
    for f0: float64.[200, 3000, 12000] {
        for octaves: float64.[0.5, 1, 2] {
            bp := design_rbj(.BANDPASS, f0, rate, rbj_q_from_bandwidth(octaves, f0, rate));
            f1, f2 := half_power_edges(bp, f0, rate);
            w0 := TAU64 * f0 / rate;
            expect_near(log2(tan(PI64 * f2 / rate) / tan(PI64 * f1 / rate)), octaves * w0 / sin(w0), 1.0e-9);
        }
    }
    bp := design_rbj(.BANDPASS, 3000, rate, rbj_q_from_bandwidth(1, 3000, rate));
    f1, f2 := half_power_edges(bp, 3000, rate);
    expect_near(log2(f2 / f1), 0.9979756961505416, 1.0e-6); // SciPy's brentq on freqz of the same coefficients
    // A shelf slope of 1 is the steepest that stays monotonic.
    for gain: float64.[-12, 12] {
        shelf := design_rbj(.LOW_SHELF, 500, rate, rbj_q_from_slope(1, gain), gain);
        previous := magnitude_db(shelf, 1, rate);
        for i: 1..400 {
            g := magnitude_db(shelf, 1 + i * 50.0, rate);
            if gain > 0 assert_that(g, at_most(previous + 1.0e-12));
            else assert_that(g, at_least(previous - 1.0e-12));
            previous = g;
        }
        steeper := design_rbj(.LOW_SHELF, 500, rate, rbj_q_from_slope(1.5, gain), gain);
        overshoots := false;
        for i: 1..400 {
            g := magnitude_db(steeper, 1 + i * 50.0, rate);
            if gain > 0 { if g > gain + 1.0e-6 overshoots = true; }
            else        { if g < gain - 1.0e-6 overshoots = true; }
        }
        expect(overshoots, "a slope over 1 should overshoot");
    }
    expect_near(rbj_q_from_slope(1, 6), SQRTH, 1.0e-15);
} @test

k_weighting_matches_bs1770 :: (t: *Test) {
    // ITU-R BS.1770-4, tables 1 and 2: the pre-filter and the RLB filter at 48 kHz.
    pre, rlb := k_weighting(48000);
    expect_near(pre.b0, 1.53512485958697, 1.0e-13);
    expect_near(pre.b1, -2.69169618940638, 1.0e-13);
    expect_near(pre.b2, 1.19839281085285, 1.0e-13);
    expect_near(pre.a1, -1.69065929318241, 1.0e-13);
    expect_near(pre.a2, 0.73248077421585, 1.0e-13);
    expect_near(rlb.b0, 1, 1.0e-13);
    expect_near(rlb.b1, -2, 1.0e-13);
    expect_near(rlb.b2, 1, 1.0e-13);
    expect_near(rlb.a1, -1.99004745483398, 1.0e-13);
    expect_near(rlb.a2, 0.99007225036621, 1.0e-13);
} @test

k_weighted_loudness_matches_ebur128 :: (t: *Test) {
    // tools/check_ebur128.jai measures the same signal with libebur128; these are its integrated loudness readings.
    EBUR128_LUFS_48000 :: -11.625180154528421;
    EBUR128_LUFS_44100 :: -11.621485239019878;
    expect_near(k_weighted_loudness(48000), EBUR128_LUFS_48000, 1.0e-6);
    expect_near(k_weighted_loudness(44100), EBUR128_LUFS_44100, 1.0e-6);
} @test

fir_matches_scipy_firwin :: (t: *Test) {
    for c: GOLDEN_FIR {
        h, error := fir_kaiser(c.taps, c.cutoff, c.rate, c.beta, c.kind, c.upper);
        defer array_free(h);
        name := tprint("% taps %", c.taps, c.kind);
        if !expect(!error, tprint("%: %", name, error)) continue;
        if !expect_equal(h.count, c.h.count, name) continue;
        for c.h if !assert_that(abs(h[it_index] - it), at_most(1.0e-12)) {
            print("%: tap % is %, SciPy has %\n", name, it_index, h[it_index], it);
            break;
        }
    }
    for c: GOLDEN_KAISER_ORDER {
        taps, beta := kaiser_order(c.attenuation_db, c.transition, c.rate);
        expect_equal(taps, c.taps);
        expect_near(beta, c.beta, 1.0e-12);
    }
    // A Kaiser FIR from kaiser_order meets its specification.
    taps, beta := kaiser_order(60, 1000, 48000);
    h := fir_kaiser(taps | 1, 6000, 48000, beta, .HIGHPASS);
    defer array_free(h);
    assert_that(magnitude_db(h, .[1], 6000 - 500, 48000), less_than(-59));
    assert_that(abs(magnitude_db(h, .[1], 6000 + 500, 48000)), less_than(0.01));
    // Errors.
    _, e1 := fir_kaiser(32, 3000, 16000, 5, .HIGHPASS);
    expect(e1 != "");
    _, e2 := fir_kaiser(31, 9000, 16000, 5);
    expect(e2 != "");
} @test

freqz_matches_scipy :: (t: *Test) {
    sos: Sos;
    for i: 0..GOLDEN_FREQZ_SOS.count / 6 - 1 {
        r := array_view(GOLDEN_FREQZ_SOS, 6 * i, 6);
        add_section(*sos, .{ r[0], r[1], r[2], r[4], r[5] });
    }
    response := freqz(sos, GOLDEN_FREQZ_FREQUENCIES.count, 16000);
    defer free_frequency_response(*response);
    for GOLDEN_FREQZ_FREQUENCIES {
        expect_near(response.frequencies[it_index], it, 1.0e-9);
        expect_near(response.gain[it_index], GOLDEN_FREQZ_GAIN[it_index], 1.0e-12);
        if GOLDEN_FREQZ_GAIN[it_index] > 1.0e-9 expect_near(wrap_phase(response.phase[it_index] - GOLDEN_FREQZ_PHASE[it_index]), 0, 1.0e-9);
    }
    // The same through b and a.
    b := float64.[0.25, 0.5, 0.25];
    a := float64.[1, -0.2, 0.1];
    ba := freqz(b, a, 8, 1000);
    defer free_frequency_response(*ba);
    for 0..7 {
        g := response_at(Biquad_Coefficients.{ 0.25, 0.5, 0.25, -0.2, 0.1 }, ba.frequencies[it], 1000);
        expect_near(ba.gain[it], g, 1.0e-14);
    }
} @test

designs_run_at_compile_time :: (t: *Test) {
    LOWPASS :: #run design_butterworth(6, 1200, 44100);
    BELL :: #run design_rbj(.PEAKING, 800, 48000, 1.5, -4);
    CHEBY :: #run design_chebyshev2(5, 50, 900, 16000, .BANDPASS, upper = 2500);
    BESSEL :: #run design_bessel(8, 3000, 48000);
    TAPS :: #run fir_kaiser(41, 500, 8000, 6, .BANDPASS, upper = 1500);
    #assert(LOWPASS.count == 3);
    expect_equal(LOWPASS, design_butterworth(6, 1200, 44100));
    expect_equal(BELL, design_rbj(.PEAKING, 800, 48000, 1.5, -4));
    expect_equal(CHEBY, design_chebyshev2(5, 50, 900, 16000, .BANDPASS, upper = 2500));
    expect_equal(BESSEL, design_bessel(8, 3000, 48000));
    h := fir_kaiser(41, 500, 8000, 6, .BANDPASS, upper = 1500);
    defer array_free(h);
    expect_equal(TAPS.count, 41);
    for h expect_equal(TAPS[it_index], it);
} @test

bad_design_arguments_are_reported :: (t: *Test) {
    s, e := design_butterworth(0, 100, 48000);
    expect(e != "" && s.count == 0);
    s, e = design_butterworth(MAX_IIR_ORDER + 1, 100, 48000);
    expect(e != "" && s.count == 0);
    s, e = design_chebyshev1(4, 1, 24000, 48000);
    expect(e != "" && s.count == 0);
    s, e = design_bessel(4, 3000, 48000, .BANDPASS, upper = 2000);
    expect(e != "" && s.count == 0);
    s, e = design_butterworth(4, 3000, 48000, .PEAKING);
    expect(e != "" && s.count == 0);
    s, e = design_chebyshev2(4, 0, 1000, 48000);
    expect(e != "" && s.count == 0);
    c, e2 := design_rbj(.LOWPASS, 0, 48000);
    expect(e2 != "");
    expect_equal(c, Biquad_Coefficients.{});
} @test

sos_iterates_its_sections :: (t: *Test) {
    sos: Sos;
    for 1..MAX_SOS_SECTIONS expect(add_section(*sos, .{ cast(float64) it, 0, 0, 0, 0 }));
    expect(!add_section(*sos, .{}));
    total: float64 = 0.0;
    for sos total += it.b0 * (it_index + 1);
    expect_near(total, 1496, 0); // sum of i^2 for 1..16
} @test

// Ordered comparisons with a NaN are true on the official compiler inside `!` and `&&`, so each check compares its value with itself first.
refuses_nans :: (t: *Test) {
    nan: float64 = 0;
    nan /= nan;
    expect(!(nan == nan));
    _, e1 := design_rbj(.LOWPASS, 1000, nan);
    _, e2 := design_rbj(.LOWPASS, nan, 48000);
    _, e3 := design_rbj(.LOWPASS, 1000, 48000, nan);
    expect_equal(e1, "dsp.design_rbj: rate must be positive");
    expect_equal(e2, "dsp.design_rbj: frequency must lie between 0 and rate / 2");
    expect_equal(e3, "dsp.design_rbj: q must be positive");
    taps, beta := kaiser_order(60, transition = nan, rate = 48000);
    expect_equal(taps, 0);
    expect_equal(beta, 0.0);
} @test

// The steepest slope for a gain makes the number under the root 0: 1 / slope = 1 - 2 / (A + 1/A), with A = 10^(gain / 40). That's 1.89595
// at 24 dB, and as much at -24 dB, and 5.02861 at 12 dB.
refuses_impossible_slopes_and_an_infinite_q :: (t: *Test) {
    Slope :: struct { slope, gain_db: float64; possible: bool; }
    for Slope.[.{ 1.89, 24, true }, .{ 1.90, 24, false }, .{ 1.89, -24, true }, .{ 1.90, -24, false }, .{ 3, 24, false }, .{ 10, 12, false }, .{ 3, 12, true }] {
        name := tprint("slope % at % dB", it.slope, it.gain_db);
        q := rbj_q_from_slope(it.slope, it.gain_db);
        is_number := q == q;
        expect_equal(is_number, it.possible, name);
        for kind: Dsp_Filter_Kind.[.LOW_SHELF, .HIGH_SHELF] {
            c, error := design_rbj(kind, 500, 48000, q, it.gain_db);
            expect_equal(error, ifx it.possible then "" else "dsp.design_rbj: q must be positive", name);
            // Its poles are inside the unit circle, so it dies away.
            if it.possible && !assert_that(abs(c.a2), less_than(1.0)) print("%\n", name);
        }
    }
    _, error := design_rbj(.PEAKING, 500, 48000, FLOAT64_INFINITY, 6);
    expect_equal(error, "dsp.design_rbj: q must be finite");
    _, error = design_rbj(.BANDPASS, 500, 48000, rbj_q_from_bandwidth(0, 500, 48000)); // no width at all
    expect_equal(error, "dsp.design_rbj: q must be finite");
} @test

#scope_file

design_golden :: (c: Golden_Sos_Case) -> Sos, string {
    if c.family == "butter" { result, message := design_butterworth(c.order, c.cutoff, c.rate, c.kind, c.upper); return result, message; }
    if c.family == "cheby1" { result, message := design_chebyshev1(c.order, c.param, c.cutoff, c.rate, c.kind, c.upper); return result, message; }
    if c.family == "cheby2" { result, message := design_chebyshev2(c.order, c.param, c.cutoff, c.rate, c.kind, c.upper); return result, message; }
    result, message := design_bessel(c.order, c.cutoff, c.rate, c.kind, c.upper, c.norm);
    return result, message;
}

wrap_phase :: (x: float64) -> float64 {
    y := fmod_cycling(x + PI64, TAU64);
    return y - PI64;
}

log2 :: (x: float64) -> float64 {
    return log(x) / log(cast(float64) 2);
}

// The -3 dB frequencies either side of a bandpass's centre, by bisection on the evaluated response.
half_power_edges :: (c: Biquad_Coefficients, f0: float64, rate: float64) -> float64, float64 {
    target := sqrt(cast(float64) 0.5);
    find :: (c: Biquad_Coefficients, lo: float64, hi: float64, rising: bool, rate: float64, target: float64) -> float64 {
        for 1..200 {
            mid := (lo + hi) / 2;
            above := false;
            if response_at(c, mid, rate) > target above = true;
            if above == rising hi = mid;
            else lo = mid;
        }
        return (lo + hi) / 2;
    }
    return find(c, 0, f0, true, rate, target), find(c, f0, rate / 2, false, rate, target);
}
