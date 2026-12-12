// EBU Tech 3341's minimum requirements, cases 1 to 6, 9, 10, 12, 13 and 15 to 19, as that document defines their
// signals: 1 kHz sines at 48 kHz, stereo unless said, each expected within 0.1 LU, true peaks within +0.2/-0.4 dB.
// Cases 7 and 8 are recorded programmes, which aren't committed; 11 and 14 test a meter's display, and 20 to 23 need
// EBU's own files. Each case also checks that a signal differing from it measures differently.

TOLERANCE :: 0.1;

expect_integrated :: (segments: [] Segment, want: float64, channels := 2, loc := #caller_location) {
    samples := tone(segments, channels);
    defer array_free(samples);
    meter := measure(samples, channels, .INTEGRATED);
    defer close(*meter);
    got, error := integrated_loudness(meter);
    expect_kind(error, .NONE, loc = loc);
    expect_near(got, want, TOLERANCE, loc = loc);
}

case_1_sine_at_minus_23_dbfs :: (t: *Test) {
    expect_integrated(.[.{ 20, -23 }], -23);
    // Momentary and short-term agree on a steady tone.
    samples := tone(.[.{ 20, -23 }]);
    defer array_free(samples);
    meter := measure(samples, 2, .SHORT_TERM);
    defer close(*meter);
    expect_near(momentary_loudness(meter), -23, TOLERANCE);
    expect_near(short_term_loudness(meter), -23, TOLERANCE);
} @test

case_2_sine_at_minus_33_dbfs :: (t: *Test) {
    expect_integrated(.[.{ 20, -33 }], -33);
} @test

case_3_relative_gate_drops_quiet_parts :: (t: *Test) {
    segments := Segment.[.{ 10, -36 }, .{ 60, -23 }, .{ 10, -36 }];
    expect_integrated(segments, -23);
    // Ungated, the -36 dBFS parts would pull it down by about half a LU.
    if !assert_that(mean_level(segments), less_than(-23.4)) print("ungated %\n", mean_level(segments));
} @test

case_4_absolute_and_relative_gates :: (t: *Test) {
    segments := Segment.[.{ 10, -72 }, .{ 10, -36 }, .{ 60, -23 }, .{ 10, -36 }, .{ 10, -72 }];
    expect_integrated(segments, -23);
    assert_that(mean_level(segments), less_than(-23.9));
} @test

case_5_loud_section_balances_quiet :: (t: *Test) {
    segments := Segment.[.{ 20, -26 }, .{ 20.1, -20 }, .{ 20, -26 }];
    expect_integrated(segments, -23);
    expect_near(mean_level(segments), -23, TOLERANCE); // the case's own arithmetic, checked independently
} @test

// L and R at -28 dBFS, C at -24, Ls and Rs at -30: the surrounds count 1.41 times, +1.5 dB.
case_6_five_channels :: (t: *Test) {
    LEVELS :: float64.[-28, -28, -24, -30, -30];
    frames := 20 * RATE;
    samples := NewArray(frames * 5, float64);
    defer array_free(samples);
    for f: 0..frames - 1 for c : 0..4 samples[f * 5 + c] = pow(10.0, LEVELS[c] / 20) * sin(TAU64 * 1000 * f / RATE);

    meter, error := open_loudness_meter(5, RATE, .INTEGRATED);
    defer close(*meter);
    expect_kind(error, .NONE);
    for role, index: Loudness_Channel.[.LEFT, .RIGHT, .CENTER, .LEFT_SURROUND, .RIGHT_SURROUND] {
        expect_kind(set_channel(*meter, index, role), .NONE);
    }
    expect_kind(add_frames(*meter, samples), .NONE);
    expect_near(integrated_loudness(meter), -23, TOLERANCE);

    // Five channels default to that order.
    defaults := measure(samples, 5, .INTEGRATED);
    defer close(*defaults);
    expect_near(integrated_loudness(defaults), integrated_loudness(meter), 1.0e-9);

    // Without the surrounds' extra weight, it's 0.4 LU too quiet.
    flat := open_loudness_meter(5, RATE, .INTEGRATED);
    defer close(*flat);
    set_channel(*flat, 3, .LEFT);
    set_channel(*flat, 4, .RIGHT);
    add_frames(*flat, samples);
    wrong := integrated_loudness(flat);
    if !assert_that(wrong, less_than(-23.3)) print("unweighted surrounds gave %\n", wrong);
} @test

// Short-term loudness of 20 times [1.34 s at -20 dBFS, 1.66 s at -30 dBFS] stays at -23 once 3 s have passed.
case_9_short_term_is_steady :: (t: *Test) {
    samples := tone(repeat(.[.{ 1.34, -20 }, .{ 1.66, -30 }], 20));
    defer array_free(samples);
    meter, error := open_loudness_meter(2, RATE, .SHORT_TERM);
    defer close(*meter);
    expect_kind(error, .NONE);
    count, low, high := 0, cast(float64) FLOAT64_INFINITY, cast(float64) -FLOAT64_INFINITY;
    momentary_low, momentary_high := cast(float64) FLOAT64_INFINITY, cast(float64) -FLOAT64_INFINITY;
    for readings(*meter, samples) {
        if it.seconds < 3 continue;
        count += 1;
        low = min_or_nan(low, it.short_term);
        high = max_or_nan(high, it.short_term);
        momentary_low = min_or_nan(momentary_low, it.momentary);
        momentary_high = max_or_nan(momentary_high, it.momentary);
    }
    expect_kind(meter.error, .NONE);
    expect_equal(count, 571); // 3.0 s to 60.0 s, ten a second
    expect_near(low, -23, TOLERANCE);
    expect_near(high, -23, TOLERANCE);
    // Momentary loudness, over 400 ms, follows the steps instead.
    if !assert_that(momentary_high, greater_than(-21)) || !assert_that(momentary_low, less_than(-29)) print("momentary from % to %\n", momentary_low, momentary_high);
} @test

// A 3 s burst at -23 dBFS between silences, wherever it falls between readings: read ten times a second, the highest
// short-term loudness is -23.
case_10_short_term_maximum :: (t: *Test) {
    for offset: float64.[0, 0.02, 0.05, 0.08] {
        expect_near(highest_short_term(offset, 100), -23, TOLERANCE);
    }
    // Read once a second, half a second off, the meter misses it by 0.8 LU.
    assert_that(highest_short_term(0.5, 1000), less_than(-23.5));
} @test

highest_short_term :: (offset: float64, interval_ms: int) -> float64 {
    samples := tone(.[.{ 1 + offset, SILENCE }, .{ 3, -23 }, .{ 2, SILENCE }]);
    defer array_free(samples);
    meter := open_loudness_meter(2, RATE, .SHORT_TERM);
    defer close(*meter);
    highest: float64 = -FLOAT64_INFINITY;
    for readings(*meter, samples, interval_ms) highest = max_or_nan(highest, it.short_term);
    return highest;
}

// Momentary loudness of 20 times [0.18 s at -20 dBFS, 0.22 s at -30 dBFS] stays at -23 after the first 400 ms.
case_12_momentary_is_steady :: (t: *Test) {
    samples := tone(repeat(.[.{ 0.18, -20 }, .{ 0.22, -30 }], 20));
    defer array_free(samples);
    meter := open_loudness_meter(2, RATE, .MOMENTARY);
    defer close(*meter);
    low, high := cast(float64) FLOAT64_INFINITY, cast(float64) -FLOAT64_INFINITY;
    for readings(*meter, samples, interval_ms = 20) {
        if it.seconds < 0.4 continue;
        low = min_or_nan(low, it.momentary);
        high = max_or_nan(high, it.momentary);
    }
    expect_near(low, -23, TOLERANCE);
    expect_near(high, -23, TOLERANCE);
    // Short-term needs .SHORT_TERM, so this meter's readings leave it out.
    for readings(*meter, samples) {
        expect(!(it.short_term == it.short_term), tprint("short_term should be NaN, and is % (bits 0x%)", it.short_term, formatInt((cast(*u64) *it.short_term).*, base = 16)));
    }
} @test

// A 0.4 s burst at -23 dBFS: read every 10 ms, the highest momentary loudness is -23 wherever the burst falls.
case_13_momentary_maximum :: (t: *Test) {
    for offset: float64.[0, 0.003, 0.0065, 0.013] {
        samples := tone(.[.{ 0.5 + offset, SILENCE }, .{ 0.4, -23 }, .{ 0.5, SILENCE }]);
        defer array_free(samples);
        meter := open_loudness_meter(2, RATE, .MOMENTARY);
        defer close(*meter);
        highest: float64 = -FLOAT64_INFINITY;
        for readings(*meter, samples, interval_ms = 10) highest = max_or_nan(highest, it.momentary);
        expect_near(highest, -23, TOLERANCE);
        // Read every 100 ms, a burst 50 ms off the grid is missed by over half a LU.
        if offset == 0 { // no NaN: one of the numbers above
            late := tone(.[.{ 0.55, SILENCE }, .{ 0.4, -23 }, .{ 0.5, SILENCE }]);
            defer array_free(late);
            coarse := open_loudness_meter(2, RATE, .MOMENTARY);
            defer close(*coarse);
            missed: float64 = -FLOAT64_INFINITY;
            for readings(*coarse, late, interval_ms = 100) missed = max_or_nan(missed, it.momentary);
            assert_that(missed, less_than(-23.5));
        }
    }
} @test

// True peaks, cases 15 to 19: the true peak is the sine's own, though the samples fall short of it. Each is read from
// the second half second, by [last_true_peak]: a sine switched on at full level overshoots between its first samples,
// by 0.65 dB for case 18, and a true-peak meter rightly reports that.
expect_true_peak :: (amplitude: float64, fraction: float64, phase: float64, want_db: float64, loc := #caller_location) {
    samples := peak_test_signal(amplitude, fraction, phase);
    defer array_free(samples);
    meter, error := open_loudness_meter(1, RATE, .TRUE_PEAK);
    defer close(*meter);
    half := samples.count / 2;
    add_frames(*meter, array_view(samples, 0, half));
    add_frames(*meter, array_view(samples, half, samples.count - half));
    got := peak_to_db(last_true_peak(meter, 0));
    if !assert_that(got, at_least(want_db - 0.4), loc = loc) || !assert_that(got, at_most(want_db + 0.2), loc = loc) print("true peak % dBTP, expected % +0.2/-0.4\n", got, want_db);

    // The sample peak is the largest sample, computed here independently.
    largest: float64;
    for samples largest = max_or_nan(largest, abs(it));
    expect_near(sample_peak(meter, 0), largest, 1.0e-12, loc = loc);
}

case_15_to_19_true_peak :: (t: *Test) {
    expect_true_peak(0.5, 1.0 / 4, 0, -6.02); // 15: samples on the peaks
    expect_true_peak(0.5, 1.0 / 4, 45, -6.02); // 16: samples 3 dB below them
    expect_true_peak(0.5, 1.0 / 6, 60, -6.02); // 17
    expect_true_peak(0.5, 1.0 / 8, 67.5, -6.02); // 18
    expect_true_peak(1.41, 1.0 / 4, 45, 3.0); // 19: over full scale between samples

    // Case 16's samples peak at 0.354, -9.03 dBFS: the true peak sees 3 dB more than the sample peak does.
    samples := peak_test_signal(0.5, 1.0 / 4, 45);
    defer array_free(samples);
    meter := measure(samples, 1, .TRUE_PEAK);
    defer close(*meter);
    expect_near(peak_to_db(sample_peak(meter, 0)), -9.03, 0.01);
    assert_that(true_peak(meter, 0) - sample_peak(meter, 0), greater_than(0.12));
} @test
