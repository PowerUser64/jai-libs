// STFT, ISTFT, spectrogram and Welch tests: librosa and scipy.signal, and reconstruction.

#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "String";
#import "dsp";
#import,dir "fft_golden";

#assert !#exists(inverse_of_frames) "dsp shows a helper of istft to its users";

#scope_file

Stft_Case :: struct {
    name: string;
    options: Stft_Options;
}

stft_cases :: () -> [] Stft_Case {
    cases: [..] Stft_Case;
    cases.allocator = temp;
    array_add(*cases, .{ "default", .{ n_fft = 256, hop = 64 } });
    array_add(*cases, .{ "short_window", .{ n_fft = 256, hop = 50, window_length = 200 } });
    array_add(*cases, .{ "reflect", .{ n_fft = 128, hop = 32, padding = .REFLECT } });
    array_add(*cases, .{ "uncentred", .{ n_fft = 256, hop = 100, center = false } });
    array_add(*cases, .{ "hamming", .{ n_fft = 200, hop = 50, window = .HAMMING } });
    return cases;
}

#scope_export

stft_matches_librosa :: (t: *Test) {
    x := golden("stft.input");
    for c: stft_cases() {
        s := stft(x, c.options);
        defer free_frames(*s);
        shape := golden(tprint("stft.%.shape", c.name));
        expect(s.count == cast(int) shape[0] && s.width == cast(int) shape[1], tprint("%: % frames of %, want % of %", c.name, s.count, s.width, shape[0], shape[1]));
        want := golden_complex(tprint("stft.%.frames", c.name));
        expect_close(s.data, want, 0, 1.0e-12, tprint("librosa.stft %", c.name));

        y := istft(s, c.options);
        defer array_free(y);
        // Uncentred, the first and last samples are covered by one frame only, at window point 1 (or n - 1), where the
        // periodic Hann window of 256 is w = sin²(π/256) = 1.5e-4. The ISTFT there is frame·w / w² = frame / w, so the
        // inverse FFT's rounding (about 1e-16 of values near 1) grows by 1/w = 6.6e3, to about 1e-12. Measured: 3.0e-12
        // at sample 955 on linux-x64 and 1.0e-12 at sample 1 on windows-x64 against librosa; every other sample is within
        // 1e-12. Hence 1e-11 for the ISTFT checks, about three times the worst measured error.
        expect_close(y, golden(tprint("istft.%.output", c.name)), 0, 1.0e-11, tprint("librosa.istft %", c.name));
        z := istft(s, c.options, length = 700);
        defer array_free(z);
        expect_close(z, golden(tprint("istft.%.length700", c.name)), 0, 1.0e-11, tprint("librosa.istft length=700 %", c.name));

        x32 := to_float32(x);
        stft32 := stft(x32, c.options);
        defer free_frames(*stft32);
        expect_close(stft32.data, want, 0, 2.0e-5, tprint("float32 stft %", c.name));
    }
} @test

istft_reconstructs_the_signal :: (t: *Test) {
    n := 3000;
    x := NewArray(n, float32,, temp);
    for *x it.* = cast(float32) (sin(0.05 * it_index) + 0.3 * sin(0.71 * it_index));
    for options: Stft_Options.[.{ n_fft = 512, hop = 128 }, .{ n_fft = 400, hop = 160, padding = .REFLECT }, .{ n_fft = 256, hop = 64, window = .BLACKMAN }] {
        s := stft(x, options);
        defer free_frames(*s);
        y := istft(s, options, length = n);
        defer array_free(y);
        worst: float64;
        for y worst = max_or_nan(worst, abs(cast(float64) it - x[it_index]));
        if !assert_that(worst, less_than(1.0e-5)) print("% hop %: error %\n", options.n_fft, options.hop, worst);
    }
} @test

stft_streaming_frame_matches_offline :: (t: *Test) {
    x := golden("stft.input");
    options := Stft_Options.{ n_fft = 256, hop = 64, center = false };
    s := stft(x, options);
    defer free_frames(*s);
    streaming: Stft(float64);
    init(*streaming, options);
    defer close(*streaming);
    bins := NewArray(129, Complex64,, temp);
    transform_frame(*streaming, array_view(x, 64 * 3, 256), bins);
    for bins expect(it == s[3][it_index]);
    expect(stft_frame_count(x.count, options) == s.count);
} @test

spectrogram_is_power_of_stft :: (t: *Test) {
    x := golden("stft.input");
    options := Stft_Options.{ n_fft = 128, hop = 32 };
    s := stft(x, options);
    defer free_frames(*s);
    p := spectrogram(x, options);
    defer free_frames(*p);
    m := spectrogram(x, options, power = 1);
    defer free_frames(*m);
    for s.data {
        assert_that(abs(p.data[it_index] - abs_squared(it)), at_most(1.0e-12 * max(cast(float64) 1, p.data[it_index])));
        assert_that(abs(m.data[it_index] - abs(it)), at_most(1.0e-12 * max(cast(float64) 1, m.data[it_index])));
    }
} @test

welch_matches_scipy :: (t: *Test) {
    x := golden("welch.input");
    f, p := welch_psd(x, 1000);
    defer {
        array_free(f);
        array_free(p);
    }
    expect_close(f, golden("welch.default.frequencies"), 1.0e-15, 0, "welch frequencies");
    expect_close(p, golden("welch.default.psd"), 1.0e-10, 0, "welch default");

    options := Welch_Options.{ segment_length = 100, overlap = 25, n_fft = 128, window = .HAMMING, detrend = .LINEAR, scaling = .SPECTRUM };
    f2, p2 := welch_psd(x, 1000, options);
    defer {
        array_free(f2);
        array_free(p2);
    }
    expect_close(f2, golden("welch.custom.frequencies"), 1.0e-15, 0, "welch custom frequencies");
    expect_close(p2, golden("welch.custom.psd"), 1.0e-10, 0, "welch custom");

    f3, p3 := welch_psd(array_view(x, 0, 200), 1000, .{ detrend = .NONE });
    defer {
        array_free(f3);
        array_free(p3);
    }
    expect_close(p3, golden("welch.short.psd"), 1.0e-10, 0, "welch shorter than a segment");

    f4, p4 := welch_psd(to_float32(x), 1000);
    defer {
        array_free(f4);
        array_free(p4);
    }
    expect_close(p4, golden("welch.default.psd"), 1.0e-5, 1.0e-9, "welch float32");
} @test

welch_of_a_sine_integrates_to_its_power :: (t: *Test) {
    // A sine of amplitude A has power A²/2; the density summed over frequency gives it back.
    rate: float64 = 8000;
    x := NewArray(16000, float64,, temp);
    for *x it.* = 3 * sin(TAU64 * 1000 * it_index / rate);
    f, p := welch_psd(x, rate, .{ segment_length = 512 });
    defer {
        array_free(f);
        array_free(p);
    }
    total: float64;
    for p total += it * (rate / 512);
    if !assert_that(abs(total - 4.5), less_than(1.0e-3 * 4.5)) print("total power %\n", total);
    peak := 0;
    for p if it > p[peak] peak = it_index;
    expect(f[peak] == 1000);
} @test

// With the bins left alone, a stream gives its input back, exactly stream_latency samples late, in blocks of any size,
// for windows and hops that do and don't overlap-add to a constant.
stream_identity_is_a_delay :: (t: *Test) {
    noise: White_Noise(float64);
    init(*noise, seed = 23);
    x := NewArray(20000, float64);
    defer array_free(x);
    process(*noise, x);
    Case :: struct { n: int; hop: int; window: Dsp_Window; }
    for c: Case.[.{1024, 256, .HANN}, .{512, 128, .HAMMING}, .{1000, 300, .BLACKMAN}, .{256, 256, .RECTANGULAR}, .{2048, 512, .BLACKMAN_HARRIS}, .{128, 32, .KAISER}] {
        for sizes: ([] int).[int.[64], int.[1], int.[37, 2, 500, 1], int.[1024]] {
            s: Stft_Stream(float64);
            init(*s, .{ n_fft = c.n, hop = c.hop, window = c.window });
            defer close(*s);
            y := NewArray(x.count, float64);
            defer array_free(y);
            at := 0;
            n := 0;
            while at < x.count {
                count := min(sizes[n % sizes.count], x.count - at);
                process(*s, array_view(x, at, count), array_view(y, at, count), #code {});
                at += count;
                n += 1;
            }
            late := stream_latency(s);
            expect_equal(late, c.n - 1);
            for k: 2 * c.n..x.count - 1 { if !assert_that(abs(y[k] - x[k - late]), less_than(1.0e-10)) print("%: sample %: % not %\n", c, k, y[k], x[k - late]); }
            // Before the first frame, nothing has come out; until the first input sample is due, only rounding.
            for 0..c.hop - 2 expect_equal(y[it], 0.0);
            for 0..late - 1 { if !assert_that(abs(y[it]), less_than(1.0e-10)) print("%: sample % should be silent, is %\n", c, it, y[it]); }
        }
    }
} @test

// analyze hands over the same spectra as librosa-framed stft without centring, and in the same order.
stream_analyze_matches_stft :: (t: *Test) {
    x: [4096] float32;
    for *x it.* = cast(float32) (sin(0.17 * it_index) + 0.25 * cos(0.031 * it_index));
    options := Stft_Options.{ n_fft = 256, hop = 64, center = false };
    want := stft(x, options);
    defer free_frames(*want);
    s: Stft_Stream;
    init(*s, options);
    defer close(*s);
    frame := -1; // The first frame the stream completes starts n_fft - hop samples before the input, so it's extra
    checked := 0;
    at := 0;
    while at < x.count {
        count := min(100, x.count - at);
        analyze(*s, array_view(x, at, count), #code {
            first_sample := (frame + 1) * 64 - (256 - 64);
            if first_sample >= 0 {
                row := want[first_sample / 64];
                for s.bins if !assert_that(abs(row[it_index] - it), at_most(1.0e-3)) print("frame %, bin %\n", frame, it_index);
                checked += 1;
            }
            frame += 1;
        });
        at += count;
    }
    expect_equal(checked, want.count);
} @test

// What code does to the bins reaches the output: half of each gives half the signal; zeroing above a bin removes a
// tone above it and keeps one below.
stream_filters :: (t: *Test) {
    x: [8192] float32;
    N :: 1024;
    for *x it.* = cast(float32) (sin(TAU64 * 40.0 / N * it_index) + sin(TAU64 * 200.0 / N * it_index));
    y: [8192] float32;
    s: Stft_Stream;
    init(*s, .{ n_fft = N, hop = 256 });
    defer close(*s);
    process(*s, x, y, #code {
        for *s.bins if it_index > 100 it.* = .{};
    });
    late := stream_latency(s);
    worst: float32;
    for 4096..x.count - 1 {
        want := cast(float32) sin(TAU64 * 40.0 / N * (it - late));
        worst = max_or_nan(worst, abs(y[it] - want));
    }
    if !assert_that(worst, less_than(1.0e-4)) print("the tone left behind is off by %\n", worst);

    reset(*s);
    process(*s, x, y, #code {
        for *s.bins it.* = it.* * 0.5;
    });
    worst = 0;
    for 4096..x.count - 1 worst = max_or_nan(worst, abs(y[it] - 0.5 * x[it - late]));
    if !assert_that(worst, less_than(1.0e-4)) print("half the signal is off by %\n", worst);

    // No allocation, once made
    before := stream_allocations;
    saved := context.allocator;
    context.allocator = .{ stream_counting_allocator, null };
    process(*s, x, y, #code { s.bins[1] = .{}; });
    analyze(*s, x, #code { s.bins[1] = .{}; });
    context.allocator = saved;
    expect_equal(stream_allocations, before);
    close(*s);
    close(*s);
} @test

stream_allocations := 0;
stream_counting_allocator :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    if mode == .ALLOCATE || mode == .RESIZE stream_allocations += 1;
    return context.default_allocator.proc(mode, size, old_size, old_memory, data);
}

// Reset forgets everything: the same input after a reset, from any point, gives the same bits as a new stream.
stream_reset_forgets :: (t: *Test) {
    noise: White_Noise;
    init(*noise, seed = 37);
    x: [3000] float32;
    process(*noise, x);
    fresh: Stft_Stream;
    init(*fresh, .{ n_fft = 256, hop = 64 });
    defer close(*fresh);
    want: [3000] float32;
    process(*fresh, x, want, #code {});
    used: Stft_Stream;
    init(*used, .{ n_fft = 256, hop = 64 });
    defer close(*used);
    got: [3000] float32;
    process(*used, array_view(x, 0, 1111), array_view(got, 0, 1111), #code {}); // Not on a hop
    reset(*used);
    process(*used, x, got, #code {});
    for got expect_equal(it, want[it_index]);
} @test

captured_assertion: string;
capture_assertion :: (loc: Source_Code_Location, message: string) -> bool {
    captured_assertion = tprint("%", message);
    return false; // Carry on
}

// What the window-square sums come to, by hand: Hann's squares add to between 1/2 and 1 at a hop of n/2 and to 3/2 at n/4;
// Hamming is 0.08 at its ends, at a hop of n; Hann at a hop of n - 1 has sin^2(pi / n) to cover its first sample, so its
// square root's inverse is 1 / sin^2(pi / n). Hann, Blackman and Tukey are 0 at their ends, in effect.
stream_refuses_what_cant_reconstruct :: (t: *Test) {
    assert_that(abs(stream_noise_gain(.{ n_fft = 1024, hop = 512 }) - sqrt(cast(float64) 2)), less_than(1.0e-9));
    assert_that(abs(stream_noise_gain(.{ n_fft = 1024, hop = 256 }) - sqrt(2.0 / cast(float64) 3)), less_than(1.0e-9));
    assert_that(abs(stream_noise_gain(.{ n_fft = 1024, hop = 1024, window = .HAMMING }) - 1 / 0.08), less_than(1.0e-9));
    expect_equal(stream_noise_gain(.{ n_fft = 1024, hop = 1024, window = .RECTANGULAR }), 1.0);
    expect_equal(stream_noise_gain(.{ n_fft = 1024, hop = 1024 }), FLOAT64_INFINITY);
    expect_equal(stream_noise_gain(.{ n_fft = 1024, hop = 1024, window = .TUKEY }), FLOAT64_INFINITY);
    assert_that(stream_noise_gain(.{ n_fft = 1024, hop = 1024, window = .BLACKMAN }), greater_than(1.0e15));
    for n: int.[64, 128, 2048, 4096] {
        s := sin(PI64 / n);
        if !assert_that(abs(stream_noise_gain(.{ n_fft = n, hop = n - 1 }) * s * s - 1), less_than(1.0e-6)) print("n %\n", n);
    }
    // A shorter window leaves samples uncovered if the hop is longer than it.
    expect_equal(stream_noise_gain(.{ n_fft = 1024, window_length = 400, hop = 512 }), FLOAT64_INFINITY);

    // The limits, from those: Hann at a hop of n - 1 gains 415 at 64 and 1660 at 128, 4.2e5 at 2048 and 1.7e6 at 4096.
    accepted :: ($T: Type, n: int, previous: type_of(context.assertion_failed)) -> bool {
        captured_assertion = "";
        context.assertion_failed = capture_assertion;
        s: Stft_Stream(T);
        init(*s, .{ n_fft = n, hop = n - 1 });
        context.assertion_failed = previous;
        defer close(*s);
        return s.input.count == n;
    }
    was := context.assertion_failed;
    expect(accepted(float32, 64, was));
    expect(!accepted(float32, 128, was));
    expect(contains(captured_assertion, "float32"), captured_assertion);
    expect(accepted(float64, 128, was));
    expect(accepted(float64, 2048, was));
    expect(!accepted(float64, 4096, was));
    expect(contains(captured_assertion, "float64"), captured_assertion);
    // Neither of the old ratio's mistakes: a good window at 75% and a poor one at 90% are judged by what they do.
    expect(accepted(float32, 64, was));
    b := Stft_Options.{ n_fft = 1024, hop = 768, window = .BLACKMAN_HARRIS };
    h := Stft_Options.{ n_fft = 1024, hop = 921, window = .HANN };
    assert_that(stream_noise_gain(b), less_than(STREAM_NOISE_LIMIT_FLOAT32));
    assert_that(stream_noise_gain(h), less_than(STREAM_NOISE_LIMIT_FLOAT32));

    previous := context.assertion_failed;
    defer context.assertion_failed = previous;
    x: [4096] float32;
    for *x it.* = 1;
    Refused :: struct { window: Dsp_Window; name: string; }
    for r: Refused.[.{.BLACKMAN, "BLACKMAN"}, .{.HANN, "HANN"}, .{.TUKEY, "TUKEY"}, .{.BLACKMAN_HARRIS, "BLACKMAN_HARRIS"}] {
        captured_assertion = "";
        context.assertion_failed = capture_assertion;
        s: Stft_Stream;
        init(*s, .{ n_fft = 1024, hop = 1024, window = r.window });
        context.assertion_failed = previous;
        expect(contains(captured_assertion, r.name), captured_assertion);
        expect(contains(captured_assertion, "n_fft 1024"), captured_assertion);
        expect(contains(captured_assertion, "hop 1024"), captured_assertion);
        expect_equal(s.input.count, 0);

        // And if assertions carry on, or are compiled out, it's silence, not the 2^31 it used to be.
        y: [4096] float32;
        for *y it.* = 1;
        context.assertion_failed = capture_assertion;
        process(*s, x, y, #code {});
        context.assertion_failed = previous;
        for y expect_equal(it, cast(float32) 0);
    }
    captured_assertion = "";
    context.assertion_failed = capture_assertion;
    too_far: Stft_Stream;
    init(*too_far, .{ n_fft = 64, hop = 65 });
    context.assertion_failed = previous;
    expect(contains(captured_assertion, "hop"), captured_assertion);
    expect_equal(too_far.input.count, 0);

    // Analysis needs nothing to add back up.
    a: Stft_Stream;
    init(*a, .{ n_fft = 64, hop = 64 }, analysis_only = true);
    defer close(*a);
    frames := 0;
    analyze(*a, x, #code { frames += 1; });
    expect_equal(frames, 64);
    captured_assertion = "";
    context.assertion_failed = capture_assertion;
    y: [64] float32;
    process(*a, array_view(x, 0, 64), y, #code {});
    context.assertion_failed = previous;
    expect(contains(captured_assertion, "analysis_only"), captured_assertion);
} @test

// Everything init accepts gives the input back, in each sample type, within rounding scaled by the gain, and what code
// does to the bins is amplified no more than that says. This walks windows, sizes and hops, so nothing is taken on trust.
stream_accepts_only_what_reconstructs :: (t: *Test) {
    walk :: (t: *Test, $T: Type, limit: float64, epsilon: float64) {
        noise: White_Noise(T);
        init(*noise, seed = 41);
        x := NewArray(2500, T);
        defer array_free(x);
        y := NewArray(2500, T);
        defer array_free(y);
        process(*noise, x);
        accepted, refused := 0, 0;
        largest: float64;
        its_error: T;
        for window: Dsp_Window.[.HANN, .HAMMING, .RECTANGULAR, .BLACKMAN, .BLACKMAN_HARRIS, .FLAT_TOP, .KAISER, .TUKEY] for n: int.[1, 2, 3, 16, 17, 64, 255, 256, 1000] {
            hop := ifx n <= 17 then 1 else n / 8;
            while hop <= n {
                options := Stft_Options.{ n_fft = n, hop = hop, window = window };
                gain := stream_noise_gain(options);
                if gain <= limit {
                    accepted += 1;
                    s: Stft_Stream(T);
                    init(*s, options);
                    process(*s, x, y, #code {});
                    late := stream_latency(s);
                    worst: T;
                    for k: late..x.count - 1 worst = max_or_nan(worst, abs(y[k] - x[k - late]));
                    close(*s);
                    // Input peak is 1. Rounding is a few epsilon, times the gain, and it builds up over overlapping frames.
                    bound := cast(T) (epsilon * (4 * (gain + 1) + 16 * sqrt(cast(float64) n / hop)));
                    if !assert_that(worst, at_most(bound)) print("% % n_fft % hop %, gain %: off by %, limit %\n", T, window, n, hop, gain, worst, bound);
                    if gain > largest {
                        largest = gain;
                        its_error = worst;
                    }
                } else {
                    refused += 1;
                }
                hop = ifx n <= 64 then hop + 1 else ifx hop == n then n + 1 else min(hop + n / 8, n);
            }
        }
        expect(accepted > 100 && refused > 10, tprint("% accepted, % refused", accepted, refused));
        log("%: % accepted, % refused; the largest gain accepted, %, was off by %", T, accepted, refused, largest, its_error);
    }
    walk(t, float32, STREAM_NOISE_LIMIT_FLOAT32, 1.2e-7);
    walk(t, float64, STREAM_NOISE_LIMIT_FLOAT64, 2.3e-16);

    // Zeroing bins: Hann at 90% of n_fft, and half the bins gone. Its worst sample is midway through the 103 samples the
    // two windows share, each sin^2(pi 51.5 / 1024) there, so the gain is 1 / (sqrt 2 sin^2(pi 51.5 / 1024)), near 28.5.
    // What comes out is about the gain times the input, not its square.
    gain := stream_noise_gain(.{ n_fft = 1024, hop = 921 });
    edge := sin(PI64 * 51.5 / 1024);
    if !assert_that(abs(gain - 1 / (sqrt(cast(float64) 2) * edge * edge)), less_than(0.1)) print("gain %\n", gain);
    noise: White_Noise;
    init(*noise, seed = 43);
    x: [20000] float;
    y: [20000] float;
    process(*noise, x);
    s: Stft_Stream;
    init(*s, .{ n_fft = 1024, hop = 921 });
    defer close(*s);
    process(*s, x, y, #code {
        for *s.bins if it_index % 2 it.* = .{};
    });
    peak: float;
    for y peak = max_or_nan(peak, abs(it));
    log("gated peak %, gain %", peak, gain);
    if !assert_that(peak, less_than(2 * gain)) print("gated peak %, gain %\n", peak, gain);
    if !assert_that(peak, greater_than(0.5 * gain)) print("gated peak %, gain %: the gain isn't saying much\n", peak, gain);
} @test
