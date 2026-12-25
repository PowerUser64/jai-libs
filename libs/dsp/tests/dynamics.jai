// Envelope followers: attack and release time constants, and the levels they settle at on sines.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "dsp";

// A step from 0 to 1 reaches 1 - 1/e after the attack time, and the fall back to 0 reaches 1/e of where it started
// after the release time; after k samples the level is exactly 1 - c^k for c = exp(-1 / samples).
follower_time_constants :: (t: *Test) {
    RATE :: 48000.0;
    f: Envelope_Follower(float64);
    init(*f, RATE, attack_ms = 5, release_ms = 50);
    level: float64;
    for 1..240 level = tick(*f, 1); // 5 ms
    if !assert_that(abs(level - (1 - exp(cast(float64) -1))), less_than(1.0e-12)) print("after the attack time %\n", level);
    for 1..240 level = tick(*f, 1);
    if !assert_that(abs(level - (1 - exp(cast(float64) -2))), less_than(1.0e-12)) print("after twice the attack time %\n", level);
    start := level;
    for 1..2400 level = tick(*f, 0); // 50 ms
    if !assert_that(abs(level - start * exp(cast(float64) -1)), less_than(1.0e-12)) print("after the release time %\n", level);
    // A negative input counts by its size.
    reset(*f);
    for 1..240 level = tick(*f, -1);
    assert_that(abs(level - (1 - exp(cast(float64) -1))), less_than(1.0e-12));
    // Times of 0 follow at once.
    instant: Envelope_Follower(float64);
    expect_equal(tick(*instant, -0.25), 0.25);
    expect_equal(tick(*instant, 0.125), 0.125);
} @test

// On a sine of amplitude 0.5, a fast-attack, slow-release peak follower settles just under 0.5, and an RMS follower
// with 50 ms times at 0.5/√2, its ripple averaging out over a cycle.
follower_levels_on_a_sine :: (t: *Test) {
    RATE :: 48000.0;
    W :: TAU64 * 1000 / RATE;
    peak, rms: Envelope_Follower(float64);
    init(*peak, RATE, attack_ms = 0.1, release_ms = 500);
    init(*rms, RATE, attack_ms = 50, release_ms = 50, mode = .RMS);
    x := NewArray(48000, float64,, temp);
    for *x it.* = 0.5 * sin(W * it_index);
    peaks := NewArray(x.count, float64,, temp);
    levels := NewArray(x.count, float64,, temp);
    process(*peak, x, peaks);
    process(*rms, x, levels);
    // The last cycle, 48 samples.
    low, high, mean: float64 = 1, 0, 0;
    for i: x.count - 48..x.count - 1 {
        low = min_or_nan(low, peaks[i]);
        high = max_or_nan(high, peaks[i]);
        mean += levels[i] / 48;
    }
    if !assert_that(high, at_most(0.5)) || !assert_that(low, greater_than(0.49)) print("peak follower from % to %\n", low, high);
    if !assert_that(abs(mean - 0.5 / sqrt(2.0)), less_than(0.002)) print("RMS %\n", mean);
    // process writes what tick would have.
    again: Envelope_Follower(float64);
    init(*again, RATE, attack_ms = 50, release_ms = 50, mode = .RMS);
    same := true;
    for x if tick(*again, it) != levels[it_index] same = false;
    expect(same);
} @test

// With a window, RMS reads a sine's RMS whatever the attack and release: peak / sqrt 2. Without, a fast attack and slow
// release read much more. The mean square itself follows its time constant, exactly.
follower_rms_window_reads_the_rms :: (t: *Test) {
    RATE :: 48000.0;
    windowed: Envelope_Follower(float64);
    init(*windowed, RATE, attack_ms = 5, release_ms = 100, mode = .RMS, rms_window_ms = 50);
    plain: Envelope_Follower(float64);
    init(*plain, RATE, attack_ms = 5, release_ms = 100, mode = .RMS);
    a, b: float64;
    for n: 0..95999 {
        x := 0.5 * sin(TAU64 * 997 * n / RATE);
        a = tick(*windowed, x);
        b = tick(*plain, x);
    }
    if !assert_that(abs(a - 0.5 / sqrt(2.0)), less_than(0.002)) print("windowed %\n", a);
    if !assert_that(b, greater_than(0.45)) || !assert_that(b, less_than(0.5)) print("without a window %\n", b);

    // A step of 1, with instant attack and release: sqrt(1 - exp(-t / window)).
    step: Envelope_Follower(float64);
    init(*step, RATE, attack_ms = 0, release_ms = 0, mode = .RMS, rms_window_ms = 10);
    level: float64;
    for 1..480 level = tick(*step, 1);
    if !assert_that(abs(level - sqrt(1 - exp(cast(float64) -1))), less_than(1.0e-12)) print("after the window %\n", level);
    // And attack smooths that level, not its square: a level reset to 1 reads 1 at once on the same signal.
    reset(*step, 1);
    assert_that(abs(tick(*step, 1) - 1), less_than(1.0e-12));
    // A PEAK follower ignores rms_window_ms.
    peak: Envelope_Follower(float64);
    init(*peak, RATE, 0, 0, rms_window_ms = 10);
    expect_equal(tick(*peak, -0.25), 0.25);
} @test

// Once settled, a windowed level stays inside what the mean square's ripple allows, whatever the attack and release:
// RMS sqrt(1 - a) to RMS sqrt(1 + a), for a the size of the one-pole's response at twice the sine's frequency.
follower_rms_window_stays_within_its_ripple :: (t: *Test) {
    RATE :: 48000.0;
    for window_ms: float64.[10, 50] for frequency: float64.[50, 100, 997, 5000] for times: ([2] float64).[.[5, 100], .[0, 0], .[0.1, 500], .[100, 5]] {
        f: Envelope_Follower(float64);
        init(*f, RATE, times[0], times[1], .RMS, rms_window_ms = window_ms);
        c := exp(-1000 / (window_ms * RATE));
        w := 2 * TAU64 * frequency / RATE;
        a := (1 - c) / sqrt(1 - 2 * c * cos(w) + c * c);
        rms := 0.5 / sqrt(cast(float64) 2);
        low, high := rms * sqrt(1 - a), rms * sqrt(1 + a);
        lowest, highest: float64 = 1.0e9, -1.0e9;
        for n: 0..239999 {
            level := tick(*f, 0.5 * sin(TAU64 * frequency * n / RATE));
            if n > 192000 {
                lowest = min_or_nan(lowest, level);
                highest = max_or_nan(highest, level);
            }
        }
        name := tprint("window % ms, % Hz, %/% ms", window_ms, frequency, times[0], times[1]);
        if !assert_that(lowest, at_least(low - 1.0e-9)) print("%: % is under %\n", name, lowest, low);
        if !assert_that(highest, at_most(high + 1.0e-9)) print("%: % is over %\n", name, highest, high);
    }
    // What the comment on Envelope_Follower says of two cases.
    near :: (frequency: float64, window_ms: float64) -> float64 {
        return sqrt(1 + 1 / sqrt(1 + 16 * PI64 * PI64 * frequency * frequency * window_ms * window_ms * 1.0e-6)) - 1;
    }
    if !assert_that(near(1000, 50), less_than(0.0008 + 5.0e-5)) || !assert_that(near(1000, 50), greater_than(0.0008 - 5.0e-5)) print("%\n", near(1000, 50));
    if !assert_that(near(100, 10), less_than(0.04)) || !assert_that(near(100, 10), greater_than(0.035)) print("%\n", near(100, 10));
} @test

// set_times changes the rate, so the RMS window has to move with it.
follower_set_times_moves_the_window :: (t: *Test) {
    f: Envelope_Follower(float64);
    init(*f, 48000, 5, 100, .RMS, rms_window_ms = 50);
    assert_that(abs(f.window - exp(cast(float64) -1000 / (50 * 48000))), less_than(1.0e-15));
    set_times(*f, 96000, 0, 0);
    if !assert_that(abs(f.window - exp(cast(float64) -1000 / (50 * 96000))), less_than(1.0e-15)) print("window %\n", f.window);
    level: float64;
    reset(*f);
    for 1..4800 level = tick(*f, 1); // 50 ms at 96 kHz
    if !assert_that(abs(level - sqrt(1 - exp(cast(float64) -1))), less_than(1.0e-11)) print("after the window at the new rate %\n", level);
    // And a follower without a window keeps none.
    p: Envelope_Follower(float64);
    init(*p, 48000, 5, 100, .RMS);
    set_times(*p, 96000, 5, 100);
    expect_equal(p.window, 0.0);
} @test

// reset takes a level, not a square: with a window, the level and the mean square both start from it.
follower_rms_window_reset_is_a_level :: (t: *Test) {
    f: Envelope_Follower(float64);
    init(*f, 48000, 5, 100, .RMS, rms_window_ms = 10);
    reset(*f, 0.5);
    expect_equal(f.state, 0.5);
    expect_equal(f.mean_square, 0.25);
    assert_that(abs(tick(*f, 0.5) - 0.5), less_than(1.0e-12)); // Already there
} @test

// The compressor's curve, against eq. 4 of Giannoulis, Massberg and Reiss worked by hand: flat below the knee, the
// ratio above, and a parabola across that meets both in value and in slope.
compressor_curve_is_the_published_one :: (t: *Test) {
    // 4:1 from -20 dB with a 10 dB knee: the knee runs from -25 to -15 dB.
    expect_equal(compressor_gain_db(-40, -20, 4, 10), 0.0);
    expect_equal(compressor_gain_db(-25, -20, 4, 10), 0.0);
    expect_equal(compressor_gain_db(-20, -20, 4, 10), -0.75 * 25 / 20); // (1/4 - 1) (0 + 5)² / (2 · 10)
    expect_equal(compressor_gain_db(-15, -20, 4, 10), -0.75 * 5);
    expect_equal(compressor_gain_db(-10, -20, 4, 10), -7.5);
    expect_equal(compressor_gain_db(0, -20, 4, 10), -15.0);
    // Continuous in slope at the knee's edges: the curve's slope is 0 below and 1/R - 1 above.
    h: float64 = 1.0e-6;
    low_edge := (compressor_gain_db(-25 + h, -20, 4, 10) - compressor_gain_db(-25, -20, 4, 10)) / h;
    high_edge := (compressor_gain_db(-15, -20, 4, 10) - compressor_gain_db(-15 - h, -20, 4, 10)) / h;
    assert_that(abs(low_edge), less_than(1.0e-5));
    assert_that(abs(high_edge + 0.75), less_than(1.0e-5));
    // A hard knee, a ratio of 1, a ratio under 1 (taken as 1), and a ratio so large it limits.
    expect_equal(compressor_gain_db(-19, -20, 2, 0), -0.5);
    expect_equal(compressor_gain_db(0, -20, 1, 6), 0.0);
    expect_equal(compressor_gain_db(0, -20, 0.5, 6), 0.0);
    assert_that(abs(compressor_gain_db(0, -20, 1.0e12, 0) + 20), less_than(1.0e-9));
} @test

// With an instant follower, each sample comes out at its level plus the curve plus the make-up, exactly; and a step
// in level is followed at the follower's attack time.
compressor_follows_its_curve_and_times :: (t: *Test) {
    c: Compressor(float64);
    init(*c, 48000, 0, 0);
    c.threshold_db = -30;
    c.ratio = 3;
    c.knee_db = 6;
    c.makeup_db = 4;
    for level_db: float64.[-60, -33, -30, -27, -10, 0, 6] {
        x := pow10(level_db / 20);
        y := tick(*c, -x);
        want := level_db + compressor_gain_db(level_db, -30, 3, 6) + 4;
        if !assert_that(abs(20 * log(-y) / log(cast(float64) 10) - want), less_than(1.0e-9)) print("at % dB: %\n", level_db, y);
        assert_that(abs(c.gain_db - compressor_gain_db(level_db, -30, 3, 6)), less_than(1.0e-12));
    }
    // Attack 10 ms: after 480 samples of a step to 1, the level is 1 - 1/e, and the gain is the curve's for it.
    init(*c, 48000, 10, 200);
    c.threshold_db = -30;
    c.ratio = 3;
    c.knee_db = 0;
    c.makeup_db = 0;
    y: float64;
    for 1..480 y = tick(*c, 1);
    level_db := 20 * log(1 - exp(cast(float64) -1)) / log(cast(float64) 10);
    assert_that(abs(20 * log(y) / log(cast(float64) 10) - compressor_gain_db(level_db, -30, 3, 0)), less_than(1.0e-9));
} @test

// A lookahead delays the audio and not the key; the sidechain keys; linked channels get one gain.
compressor_lookahead_sidechain_and_channels :: (t: *Test) {
    c: Compressor(float64);
    init(*c, 48000, 0, 0, channels = 2, lookahead_ms = 1);
    defer close(*c);
    expect_equal(compressor_latency(c), 48);
    c.threshold_db = -6;
    c.ratio = 1.0e12;
    c.knee_db = 0;
    // A quiet sidechain leaves loud audio alone, only late.
    x := NewArray(200, float64,, temp);
    for *x it.* = ifx it_index == 10 then 1.0 else 0.0;
    quiet := NewArray(200, float64,, temp);
    y := NewArray(200, float64,, temp);
    process(*c, x, y, quiet);
    for y {
        want := ifx it_index == 58 then 1.0 else 0.0;
        if !assert_that(abs(it - want), less_than(1.0e-15)) print("sample %: %\n", it_index, it);
    }
    // A loud key turns it down to the threshold.
    reset(*c);
    loud := NewArray(200, float64,, temp);
    for *loud it.* = 1;
    process(*c, x, y, loud);
    assert_that(abs(y[58] - pow10(-6.0 / 20)), less_than(1.0e-9));
    // Linked: the loud left channel turns the quiet right one down by as much.
    reset(*c);
    left := NewArray(100, float64,, temp);
    right := NewArray(100, float64,, temp);
    for 0..99 {
        left[it] = 1;
        right[it] = 0.01;
    }
    channels := ([] float64).[left, right];
    process_channels(*c, channels);
    expect_equal(left[0], 0.0); // Late by the lookahead
    assert_that(abs(left[99] - pow10(-6.0 / 20)), less_than(1.0e-9));
    assert_that(abs(right[99] - 0.01 * pow10(-6.0 / 20)), less_than(1.0e-11));
    // A NaN in the key doesn't stay.
    plain: Compressor(float64);
    init(*plain, 48000, 1, 10);
    nan := 0.0;
    nan = nan / nan;
    r := tick(*plain, 0.5, nan);
    r = tick(*plain, 0.5);
    assert_that(r, greater_than(0.0));
} @test

// The brick wall: on loud noise, impulses and bursts, in float32 and float64, one or two channels, with and without
// true peak, no sample comes out above the ceiling, and the final clamp takes off at most rounding.
limiter_never_exceeds_its_ceiling :: (t: *Test) {
    for lookahead_ms: float64.[0.02, 1, 5] for true_peak: bool.[false, true] {
        run_limiter_property(float32, lookahead_ms, true_peak);
        run_limiter_property(float64, lookahead_ms, true_peak);
    }
} @test

run_limiter_property :: ($T: Type, lookahead_ms: float64, true_peak: bool) {
    CEILING_DB :: -1.0;
    l: Limiter(T);
    init(*l, 48000, CEILING_DB, lookahead_ms, 30, channels = 2, true_peak = true_peak);
    defer close(*l);
    // A second for one channel: a channel left out of a block would keep its old samples in its delay.
    mono: Limiter(T);
    init(*mono, 48000, CEILING_DB, lookahead_ms, 30, true_peak = true_peak);
    defer close(*mono);
    noise: White_Noise(T);
    init(*noise, 7);
    left := NewArray(4800, T,, temp);
    right := NewArray(4800, T,, temp);
    channels := ([] T).[left, right];
    worst: float64;
    for round: 0..11 {
        process(*noise, left);
        process(*noise, right);
        scale := cast(T) (ifx round % 3 == 0 then 0.5 else ifx round % 3 == 1 then 8.0 else 100.0);
        for i: 0..left.count - 1 {
            left[i] *= scale;
            right[i] *= scale * 0.3;
            if round == 5 && i % 97 == 0 right[i] = 1000; // Lone impulses on one channel
            if round == 7 left[i] = ifx (i / 50) % 2 == 0 then cast(T) 30 else cast(T) -0.1; // Bursts
        }
        if round % 2 == 0 process_channels(*l, channels);
        else process(*mono, left);
        for left worst = max_or_nan(worst, cast(float64) abs(it));
        if round % 2 == 0 for right worst = max_or_nan(worst, cast(float64) abs(it));
    }
    ceiling := cast(float64) l.ceiling;
    name := tprint("%, lookahead % ms, true peak %", T, lookahead_ms, true_peak);
    if !assert_that(worst, at_most(ceiling)) print("%: % over %\n", name, worst, ceiling);
    // float32 takes its product in float64 and rounds once, onto the ceiling; float64 may be a unit above.
    limit: float64 = 2.3e-16;
    if T == float32 limit = 0;
    trim := max_or_nan(l.largest_trim, mono.largest_trim);
    if !assert_that(trim, at_most(limit)) print("%: the clamp took off %\n", name, formatFloat(trim, mode = .SCIENTIFIC));
}

// A step from 0.25 to 2 through a ceiling of 1: the gain falls in a straight line over the lookahead, from the step's
// arrival in the key, and is exactly 1/2 when the step comes out. Quieter than the ceiling, the audio is only late.
limiter_gain_ramps_over_the_lookahead :: (t: *Test) {
    L :: 48;
    l: Limiter(float64);
    init(*l, 48000, 0, 1, release_ms = 1000);
    defer close(*l);
    expect_equal(limiter_latency(l), L);
    x := NewArray(400, float64,, temp);
    for *x it.* = ifx it_index < 100 then 0.25 else 2.0;
    y := NewArray(400, float64,, temp);
    process(*l, x, y);
    for n: 0..399 {
        gain: float64 = 1;
        if n >= 100 gain = 1 - 0.5 * min(n - 100 + 1, L + 1) / cast(float64) (L + 1);
        arrived := ifx n < L then 0.0 else x[n - L];
        if !assert_that(abs(y[n] - arrived * gain), less_than(1.0e-12)) print("sample %: % for %\n", n, y[n], arrived * gain);
    }
    expect_equal(y[100 + L], 1.0);
    // Below the ceiling: the input, late by the lookahead, bit for bit.
    reset(*l);
    for *x it.* = 0.999 * sin(0.1 * it_index);
    process(*l, x, y);
    same := true;
    for n: L..399 if !(y[n] == x[n - L]) same = false;
    expect(same);
} @test

// A sine that falls between its peaks: sampled at 12 kHz, a quarter of the rate, with the samples 45° off the
// crests, every sample is 0.707 of the sine's size. Limited by sample peaks, the sine itself comes out 3 dB above the
// ceiling; with true peak, at most `TRUE_PEAK_UNDER_READ` above it.
limiter_true_peak_catches_peaks_between_samples :: (t: *Test) {
    for true_peak: bool.[false, true] for frequency: float64.[997, 5000, 12000, 17000] {
        l: Limiter(float64);
        init(*l, 48000, 0, 2, 50, true_peak = true_peak);
        defer close(*l);
        x := NewArray(9600, float64,, temp);
        for *x it.* = 4 * sin(TAU64 * frequency * it_index / 48000 + PI64 / 4);
        y := NewArray(x.count, float64,, temp);
        process(*l, x, y);
        // The size of the sine in the settled second half, by least squares on its sine and cosine.
        ss, cc, sc, ys, yc: float64;
        for n: 4800..x.count - 1 {
            s := sin(TAU64 * frequency * n / 48000);
            c := cos(TAU64 * frequency * n / 48000);
            ss += s * s;
            cc += c * c;
            sc += s * c;
            ys += y[n] * s;
            yc += y[n] * c;
        }
        det := ss * cc - sc * sc;
        a := (ys * cc - yc * sc) / det;
        b := (yc * ss - ys * sc) / det;
        size := sqrt(a * a + b * b);
        name := tprint("% Hz, true peak %", frequency, true_peak);
        if true_peak {
            if !assert_that(size, at_most(pow10(TRUE_PEAK_UNDER_READ_DB / 20))) print("%: the sine is % dB\n", name, 20 * log(size) / log(cast(float64) 10));
        } else if frequency == 12000 {
            if !assert_that(size, at_least(1.4)) print("%: the sine is %\n", name, size);
        }
    }
} @test

TRUE_PEAK_UNDER_READ_DB :: 0.1; // What ACCURACY.md says

// The gate's hysteresis and hold, sample by sample, with instant times: it opens at the threshold, stays open between
// the two thresholds, closes only after `hold` samples under the lower one, and a level between the two doesn't open
// it again.
gate_hysteresis_and_hold :: (t: *Test) {
    g: Gate(float64);
    init(*g, 1000, 0, 0, hold_ms = 5, detector_release_ms = 0);
    g.threshold_db = -40;
    g.hysteresis_db = 10;
    g.range_db = -60;
    step :: (g: *Gate(float64), level_db: float64) -> bool {
        tick(g, pow10(level_db / 20));
        return g.open;
    }
    expect(!step(*g, -45)); // Between: stays closed
    expect(!step(*g, -40.01));
    expect(step(*g, -39.99)); // At the threshold: opens
    expect(step(*g, -49)); // Between: stays open
    expect(step(*g, -45));
    for 1..5 expect(step(*g, -55)); // Under -50: held for 5 samples
    expect(!step(*g, -55)); // Then closed
    expect(!step(*g, -41)); // Between: stays closed
    expect(step(*g, -30));
    // Chatter: a level that swings across the threshold but not under the lower one keeps it open throughout.
    toggles := 0;
    was := g.open;
    for 0..999 {
        is := step(*g, ifx it % 2 == 0 then -38.0 else -48.0);
        if is != was toggles += 1;
        was = is;
    }
    expect_equal(toggles, 0);
    // A dip under the lower threshold shorter than the hold doesn't close it.
    for 1..4 step(*g, -70);
    expect(step(*g, -45));
    for 1..4 step(*g, -70);
    expect(g.open);
    // Without hysteresis it would have closed and opened hundreds of times: the same swing, 0 dB of hysteresis.
    g.hysteresis_db = 0;
    g.hold = 0;
    toggles = 0;
    for 0..999 {
        is := step(*g, ifx it % 2 == 0 then -38.0 else -48.0);
        if is != was toggles += 1;
        was = is;
    }
    assert_that(toggles, at_least(900));
} @test

// Closed, a gate turns down by its range, and an expander by the distance under the threshold times ratio - 1, down
// to the range. The gain moves at its attack and release times.
gate_range_expander_and_times :: (t: *Test) {
    g: Gate(float64);
    init(*g, 48000, 0, 0, 0, 0);
    g.threshold_db = -30;
    g.range_db = -70;
    db_of :: (y: float64, x: float64) -> float64 { return 20 * log(y / x) / log(cast(float64) 10); }
    x := pow10(-40.0 / 20);
    assert_that(abs(db_of(tick(*g, x), x) + 70), less_than(1.0e-9));
    g.ratio = 2;
    assert_that(abs(db_of(tick(*g, x), x) + 10), less_than(1.0e-9)); // 10 dB under, 2:1: 10 dB down
    g.ratio = 4;
    assert_that(abs(db_of(tick(*g, x), x) + 30), less_than(1.0e-9));
    x = pow10(-60.0 / 20);
    assert_that(abs(db_of(tick(*g, x), x) + 70), less_than(1.0e-9)); // 90 dB asked for, 70 the most
    // Times: attack 2 ms, release 20 ms, on the gain.
    init(*g, 48000, 2, 20, 0, 0);
    g.threshold_db = -30;
    g.range_db = -60;
    reset(*g); // To start from the new range
    floor := pow10(-60.0 / 20);
    gain: float64;
    for 1..96 gain = tick_gain(*g, 1);
    assert_that(abs(gain - (1 - (1 - floor) * exp(cast(float64) -1))), less_than(1.0e-9));
    opened := gain;
    for 1..960 gain = tick_gain(*g, 0); // Closes at once: no hold, and the key is silent
    assert_that(abs(gain - (floor + (opened - floor) * exp(cast(float64) -1))), less_than(1.0e-9));
} @test

#scope_file

pow10 :: (x: float64) -> float64 {
    return exp(x * log(cast(float64) 10));
}
