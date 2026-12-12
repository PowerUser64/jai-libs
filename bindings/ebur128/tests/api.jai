// The wrapper's own promises: errors, the zero value, cleanup, sample formats, channel roles, settings and iteration.
#import "String";

version_matches_the_header :: (t: *Test) {
    expect_equal(ebur128_version(), "1.2.6");
    expect_equal(ebur128_version(), tprint("%.%.%", Ebur128_C.EBUR128_VERSION_MAJOR, Ebur128_C.EBUR128_VERSION_MINOR, Ebur128_C.EBUR128_VERSION_PATCH));
} @test

enums_match_the_header :: (t: *Test) {
    expect_equal(cast(s32) Loudness_Channel.LEFT_SURROUND, cast(s32) Ebur128_C.channel.LEFT_SURROUND);
    expect_equal(cast(s32) Loudness_Channel.DUAL_MONO, cast(s32) Ebur128_C.channel.DUAL_MONO);
    expect_equal(cast(s32) Loudness_Channel.BM045, cast(s32) Ebur128_C.channel.Bm045);
    expect_equal(cast(s32) Loudness_Channel.UP110, cast(s32) Ebur128_C.channel.Up110);
    expect_equal(cast(u32) Loudness_Mode.HISTOGRAM, cast(u32) Ebur128_C.mode.HISTOGRAM);
} @test

raw_api_takes_the_wrappers_handle :: (t: *Test) {
    meter := open_loudness_meter(3, 44100, .INTEGRATED);
    defer close(*meter);
    expect_equal(meter.handle.channels, 3);
    expect_equal(meter.handle.samplerate, 44100);
    expect_equal(meter.handle.mode, cast(s32) Ebur128_C.mode.I);
} @test

bad_formats_are_refused :: (t: *Test) {
    for channels: int.[0, -1, 65] {
        meter, error := open_loudness_meter(channels, RATE);
        defer close(*meter);
        expect_kind(error, .INVALID_ARGUMENT);
        expect(contains(error.message, "channels must be from 1 to 64"), error.message);
        expect_equal(meter.handle, null);
    }
    for rate: int.[0, 15, 2822401, -48000] {
        meter, error := open_loudness_meter(2, rate);
        defer close(*meter);
        expect_kind(error, .INVALID_ARGUMENT);
        expect_equal(error_text(error), tprint("INVALID_ARGUMENT: ebur128.open_loudness_meter: the sample rate must be from 16 to 2822400 Hz, not %", rate));
    }
    // The limits themselves are fine.
    for format: [2] int.[.[1, 16], .[64, 2822400]] {
        meter, error := open_loudness_meter(format[0], format[1], .MOMENTARY);
        defer close(*meter);
        expect_kind(error, .NONE);
    }
} @test

modes_imply_what_libebur128_implies :: (t: *Test) {
    meter := open_loudness_meter(1, RATE, .RANGE);
    defer close(*meter);
    expect_equal(meter.mode, Loudness_Mode.MOMENTARY | .SHORT_TERM | .RANGE);
    everything := open_loudness_meter(1, RATE);
    defer close(*everything);
    expect_equal(everything.mode, LOUDNESS_ALL);
    expect_equal(tprint("%", Loudness_Mode.SHORT_TERM | .TRUE_PEAK), "SHORT_TERM | TRUE_PEAK");
} @test

queries_need_their_mode :: (t: *Test) {
    samples := tone(.[.{ 1, -23 }]);
    defer array_free(samples);
    meter := measure(samples, 2, .MOMENTARY);
    defer close(*meter);

    expect_near(momentary_loudness(meter), -23, 0.1); // every meter has this

    _, e1 := integrated_loudness(meter);
    _, e2 := loudness_range(meter);
    _, e3 := relative_threshold(meter);
    _, e4 := sample_peak(meter, 0);
    _, e5 := true_peak(meter);
    _, e6 := short_term_loudness(meter);
    _, e7 := window_loudness(meter, 401);
    _, e8 := last_true_peak(meter, 1);
    for Loudness_Error.[e1, e2, e3, e4, e5, e6, e7, e8] expect_kind(it, .WRONG_MODE, tprint("check %", it_index + 1));
    expect_equal(e2.message, "ebur128.loudness_range: needs .RANGE");
    expect_equal(e5.message, "ebur128.true_peak: needs .TRUE_PEAK");
    expect_equal(e5.code, 2);

    // 400 ms is the window without .SHORT_TERM, so that much works.
    expect_near(window_loudness(meter, 400), -23, 0.1);
    // A sample peak meter has no true peak.
    peaks := measure(samples, 2, .SAMPLE_PEAK);
    defer close(*peaks);
    expect_near(sample_peak(peaks), pow(10, -23.0 / 20), 1.0e-6);
    _, needs_true := true_peak(peaks, 0);
    expect_kind(needs_true, .WRONG_MODE);
} @test

zero_and_closed_meters_fail_clearly :: (t: *Test) {
    check :: (meter: *Loudness_Meter) {
        _, e1 := momentary_loudness(meter.*);
        _, e2 := integrated_loudness(meter.*);
        _, e3 := true_peak(meter.*, 0);
        _, e4 := sample_peak(meter.*);
        _, e5 := loudness_range(meter.*);
        e6 := add_frames(meter, float32.[0, 0]);
        e7 := set_channel(meter, 0, .LEFT);
        e8 := change_parameters(meter, 1, RATE);
        e9 := set_max_window(meter, 1000);
        e10 := set_max_history(meter, 1000);
        _, e11 := integrated_loudness(meter);
        for Loudness_Error.[e1, e2, e3, e4, e5, e6, e7, e8, e9, e10, e11] expect_kind(it, .NOT_OPEN, tprint("check %", it_index + 1));
        expect_equal(e1.message, "ebur128.momentary_loudness: this Loudness_Meter isn't open; get one from open_loudness_meter");
        for readings(meter, float32.[0, 0]) expect(false, "a closed meter gave a reading");
        expect_kind(meter.error, .NOT_OPEN);
    }
    zero: Loudness_Meter;
    check(*zero);
    close(*zero);
    close(*zero);

    meter := open_loudness_meter(2, RATE);
    expect(meter.handle != null);
    close(*meter);
    expect_equal(meter.handle, null);
    close(*meter); // a second close is harmless
    check(*meter);

    failed, _ := open_loudness_meter(0, RATE);
    close(*failed);
} @test

partial_frames_are_refused :: (t: *Test) {
    meter := open_loudness_meter(2, RATE);
    defer close(*meter);
    error := add_frames(*meter, float32.[0.1, 0.2, 0.3]);
    expect_kind(error, .INVALID_ARGUMENT);
    expect_equal(error.message, "ebur128.add_frames: 3 samples don't divide into 2 channels");
    expect_equal(meter.frames, 0);
    // Nothing reached the meter, so the peak is still 0.
    expect_equal(sample_peak(meter), 0.0);
    // An empty piece is fine.
    expect_kind(add_frames(*meter, s16.[]), .NONE);
    for readings(*meter, float32.[1, 2, 3]) expect(false, "gave a reading");
    expect_kind(meter.error, .INVALID_ARGUMENT);
} @test

sample_formats_agree :: (t: *Test) {
    reference := tone(.[.{ 5, -23 }]);
    defer array_free(reference);
    as_double := measure(reference, 2, .INTEGRATED | .SAMPLE_PEAK);
    defer close(*as_double);
    want := integrated_loudness(as_double);
    expect_near(want, -23, 0.1);

    shorts := NewArray(reference.count, s16);
    ints := NewArray(reference.count, s32);
    floats := NewArray(reference.count, float32);
    defer array_free(shorts);
    defer array_free(ints);
    defer array_free(floats);
    for reference {
        shorts[it_index] = cast(s16) (it * 32768);
        ints[it_index] = cast(s32) (it * 2147483648.0);
        floats[it_index] = cast(float32) it;
    }
    for_each_format :: (samples: [] $T, want: float64, peak: float64) {
        summary, error := measure_loudness(samples, 2, RATE);
        expect_kind(error, .NONE);
        expect_near(summary.integrated, want, 0.01);
        expect_near(summary.sample_peak, peak, 1.0e-4);
    }
    peak := sample_peak(as_double);
    for_each_format(shorts, want, peak);
    for_each_format(ints, want, peak);
    for_each_format(floats, want, peak);
    for_each_format(reference, want, peak);

    // And a level 6 dB down scores 6 LU lower.
    for *shorts it.* = cast(s16) (it.* / 2);
    quieter := measure_loudness(shorts, 2, RATE);
    expect_near(quieter.integrated, want - 6.02, 0.02);
} @test

summary_of_silence :: (t: *Test) {
    silence: [RATE * 4] float32;
    summary, error := measure_loudness(silence, 1, RATE);
    expect_kind(error, .NONE);
    expect_equal(summary.integrated, -FLOAT64_INFINITY);
    expect_equal(summary.range, 0.0);
    expect_equal(summary.sample_peak, 0.0);
    expect_equal(summary.true_peak, 0.0);
    expect_equal(summary.relative_threshold, -70.0);
    expect_equal(peak_to_db(0), -FLOAT64_INFINITY);
    _, bad := measure_loudness(silence, 7, RATE);
    expect_kind(bad, .INVALID_ARGUMENT);
} @test

// A mono signal plays from one speaker. Marked .DUAL_MONO it counts twice, as two speakers would play it: 3 dB louder.
dual_mono_counts_twice :: (t: *Test) {
    samples := tone(.[.{ 5, -23 }], channels = 1);
    defer array_free(samples);
    mono := measure(samples, 1, .INTEGRATED);
    defer close(*mono);
    expect_near(integrated_loudness(mono), -26.01, 0.1);

    dual := open_loudness_meter(1, RATE, .INTEGRATED);
    defer close(*dual);
    expect_kind(set_channel(*dual, 0, .DUAL_MONO), .NONE);
    expect_kind(add_frames(*dual, samples), .NONE);
    expect_near(integrated_loudness(dual), -23, 0.1);
} @test

channel_roles_weigh_channels :: (t: *Test) {
    samples := tone(.[.{ 5, -23 }]);
    defer array_free(samples);
    meter := open_loudness_meter(2, RATE, .INTEGRATED);
    defer close(*meter);
    expect_kind(set_channel(*meter, 1, .UNUSED), .NONE);
    expect_kind(add_frames(*meter, samples), .NONE);
    expect_near(integrated_loudness(meter), -26.01, 0.1); // one channel of two

    surround := open_loudness_meter(2, RATE, .INTEGRATED);
    defer close(*surround);
    set_channel(*surround, 0, .LEFT_SURROUND);
    set_channel(*surround, 1, .RIGHT_SURROUND);
    add_frames(*surround, samples);
    expect_near(integrated_loudness(surround), -23 + 10 * log(1.41) / log(10.0), 0.1);

    errors := Loudness_Error.[
        set_channel(*meter, 2, .LEFT),
        set_channel(*meter, -1, .LEFT),
        set_channel(*meter, 0, .DUAL_MONO),
        set_channel(*meter, 0, cast(Loudness_Channel) 32),
    ];
    expect_kind(errors[0], .INVALID_CHANNEL);
    expect_equal(errors[0].message, "ebur128.set_channel: channel 2 is out of range for 2 channels");
    expect_kind(errors[1], .INVALID_CHANNEL);
    expect_kind(errors[2], .INVALID_CHANNEL);
    expect_kind(errors[3], .INVALID_ARGUMENT);

    _, out_of_range := true_peak(open_loudness_meter(1, RATE), 1);
    expect_kind(out_of_range, .INVALID_CHANNEL);
} @test

// Two meters together are one programme, gated as one: -23 and -33 dBFS halves average to -25.6.
integrated_across_meters :: (t: *Test) {
    loud := tone(.[.{ 20, -23 }]);
    quiet := tone(.[.{ 20, -33 }]);
    defer array_free(loud);
    defer array_free(quiet);
    a := measure(loud, 2, .INTEGRATED);
    b := measure(quiet, 2, .INTEGRATED);
    defer close(*a);
    defer close(*b);
    expect_near(integrated_loudness(a), -23, 0.1);
    together, error := integrated_loudness(*a, *b);
    expect_kind(error, .NONE);
    expect_near(together, mean_level(.[.{ 20, -23 }, .{ 20, -33 }]), 0.1);
    expect_near(together, -25.6, 0.1);

    _, empty := integrated_loudness();
    expect_kind(empty, .INVALID_ARGUMENT);
    momentary_only := open_loudness_meter(2, RATE, .MOMENTARY);
    defer close(*momentary_only);
    _, mixed := integrated_loudness(*a, *momentary_only);
    expect_kind(mixed, .WRONG_MODE);
    expect_equal(mixed.message, "ebur128.integrated_loudness: meter 1 needs .INTEGRATED");
} @test

relative_threshold_is_ten_below :: (t: *Test) {
    samples := tone(.[.{ 10, -23 }]);
    defer array_free(samples);
    meter := measure(samples, 2, .INTEGRATED);
    defer close(*meter);
    expect_near(relative_threshold(meter), -33, 0.1);
} @test

histogram_mode_agrees :: (t: *Test) {
    segments := Segment.[.{ 10, -36 }, .{ 60, -23 }, .{ 10, -36 }];
    samples := tone(segments);
    defer array_free(samples);
    meter := measure(samples, 2, .INTEGRATED | .HISTOGRAM);
    defer close(*meter);
    expect_near(integrated_loudness(meter), -23, 0.1);
} @test

last_peaks_cover_one_call :: (t: *Test) {
    meter := open_loudness_meter(2, RATE, .TRUE_PEAK);
    defer close(*meter);
    loud := tone(.[.{ 0.5, -6 }]);
    quiet := tone(.[.{ 0.5, -20 }]);
    defer array_free(loud);
    defer array_free(quiet);
    add_frames(*meter, loud);
    add_frames(*meter, quiet);
    // The true peak's interpolation looks back a few samples, into the loud part.
    assert_that(last_true_peak(meter, 0), greater_than(0.3));
    add_frames(*meter, quiet);
    expect_near(peak_to_db(sample_peak(meter, 1)), -6, 0.01);
    expect_near(peak_to_db(last_sample_peak(meter, 1)), -20, 0.01);
    expect_near(peak_to_db(true_peak(meter, 0)), -6, 0.05);
    expect_near(peak_to_db(last_true_peak(meter, 0)), -20, 0.05);
} @test

windows_and_history :: (t: *Test) {
    meter := open_loudness_meter(2, RATE, .SHORT_TERM | .INTEGRATED);
    defer close(*meter);
    expect_kind(set_max_window(*meter, 10_000), .NONE);
    expect_kind(set_max_window(*meter, 10_000), .NONE); // no change is no error
    // 8 s at -23 dBFS then 2 s at -33: each window averages what it holds.
    whole := Segment.[.{ 8, -23 }, .{ 2, -33 }];
    samples := tone(whole);
    defer array_free(samples);
    add_frames(*meter, samples);
    expect_near(window_loudness(meter, 10_000), mean_level(whole), 0.1);
    expect_near(short_term_loudness(meter), mean_level(.[.{ 1, -23 }, .{ 2, -33 }]), 0.1);
    expect_near(window_loudness(meter, 1000), -33, 0.1);
    _, too_long := window_loudness(meter, 10_001);
    expect_kind(too_long, .WRONG_MODE);
    _, zero := window_loudness(meter, 0);
    expect_kind(zero, .INVALID_ARGUMENT);
    expect_kind(set_max_window(*meter, -5), .INVALID_ARGUMENT);

    // The -33 part is within 10 LU of the rest, so it counts. Keeping one second of history, only it counts.
    expect_near(integrated_loudness(meter), mean_level(whole), 0.1);
    expect_kind(set_max_history(*meter, 1000), .NONE);
    expect_near(integrated_loudness(meter), -33, 0.1);
    expect_kind(set_max_history(*meter, 0), .INVALID_ARGUMENT);
} @test

parameters_can_change :: (t: *Test) {
    meter := open_loudness_meter(2, RATE, .INTEGRATED);
    defer close(*meter);
    expect_kind(change_parameters(*meter, 2, RATE), .NONE); // no change
    expect_kind(change_parameters(*meter, 0, RATE), .INVALID_ARGUMENT);
    expect(meter.handle != null, "a refused change keeps the meter");

    expect_kind(change_parameters(*meter, 1, 44100), .NONE);
    expect_equal(meter.channels, 1);
    expect_equal(meter.sample_rate, 44100);
    samples := tone(.[.{ 10, -20 }], channels = 1, rate = 44100);
    defer array_free(samples);
    expect_kind(add_frames(*meter, samples), .NONE);
    expect_near(integrated_loudness(meter), -23.01, 0.1); // mono at -20 dBFS is 3 dB under stereo
} @test

readings_cover_all_audio :: (t: *Test) {
    samples := tone(.[.{ 1.05, -23 }]);
    defer array_free(samples);
    meter := open_loudness_meter(2, RATE, .SHORT_TERM);
    defer close(*meter);
    count := 0;
    last: Loudness_Reading;
    for readings(*meter, samples, interval_ms = 250) {
        expect_equal(it_index, count);
        count += 1;
        last = it;
    }
    expect_equal(count, 5); // four of 250 ms and the last 50 ms
    expect_equal(meter.frames, samples.count / 2);
    expect_near(last.seconds, 1.05, 1.0e-9);
    expect_near(last.momentary, -23, 0.1);
    expect_near(last.short_term, mean_level(.[.{ 1.05, -23 }, .{ 1.95, SILENCE }]), 0.1);

    // break works, and leaves no error.
    for readings(*meter, samples) if it_index == 2 break;
    expect_kind(meter.error, .NONE);
    expect_near(cast(float64) meter.frames / RATE, 1.35, 1.0e-9);

    for readings(*meter, samples, interval_ms = 0) expect(false);
    expect_kind(meter.error, .INVALID_ARGUMENT);
} @test

errors_print_readably :: (t: *Test) {
    expect_equal(error_text(.{}), "no error");
    meter := open_loudness_meter(1, RATE, .MOMENTARY);
    defer close(*meter);
    _, error := loudness_range(meter);
    expect_equal(error_text(error), "WRONG_MODE: ebur128.loudness_range: needs .RANGE");
    expect_equal(tprint("%", Loudness_Channel.LEFT_SURROUND), "LEFT_SURROUND");
} @test

// Several meters on several threads give the results one thread does.
meters_on_threads :: (t: *Test) {
    Thread :: #import "Thread";
    Work :: struct {
        level: float64;
        result: float64;
    }
    work: [4] Work;
    for *work it.level = -20.0 - it_index * 5;
    threads: [4] Thread.Thread;
    run :: (thread: *Thread.Thread) -> s64 {
        w := cast(*Work) thread.data;
        samples := tone(.[.{ 5, w.level }]);
        defer array_free(samples);
        meter := measure(samples, 2, .INTEGRATED);
        defer close(*meter);
        w.result = integrated_loudness(meter);
        return 0;
    }
    for *threads {
        Thread.thread_init(it, run);
        it.data = *work[it_index];
        Thread.thread_start(it);
    }
    for *threads {
        Thread.thread_is_done(it, -1);
        Thread.thread_deinit(it);
    }
    for work expect_near(it.result, it.level, 0.1);
} @test
