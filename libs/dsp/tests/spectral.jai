// STFT, ISTFT, spectrogram and Welch tests: librosa and scipy.signal, and reconstruction.

#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "String";
#import "dsp";
#import,dir "fft_golden";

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
        for y worst = max(worst, abs(cast(float64) it - x[it_index]));
        expect(worst < 1.0e-5, tprint("% hop %: error %", options.n_fft, options.hop, worst));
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
        expect(abs(p.data[it_index] - abs_squared(it)) <= 1.0e-12 * max(cast(float64) 1, p.data[it_index]));
        expect(abs(m.data[it_index] - abs(it)) <= 1.0e-12 * max(cast(float64) 1, m.data[it_index]));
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
    expect(abs(total - 4.5) < 1.0e-3 * 4.5, tprint("total power %", total));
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
            for k: 2 * c.n..x.count - 1 expect(abs(y[k] - x[k - late]) < 1.0e-10, tprint("%: sample %: % not %", c, k, y[k], x[k - late]));
            // Before the first frame, nothing has come out; until the first input sample is due, only rounding.
            for 0..c.hop - 2 expect_equal(y[it], 0.0);
            for 0..late - 1 expect(abs(y[it]) < 1.0e-10, tprint("%: sample % should be silent, is %", c, it, y[it]));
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
                for s.bins if abs(row[it_index] - it) > 1.0e-3 expect(false, tprint("frame %, bin %", frame, it_index));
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
        worst = max(worst, abs(y[it] - want));
    }
    expect(worst < 1.0e-4, tprint("the tone left behind is off by %", worst));

    reset(*s);
    process(*s, x, y, #code {
        for *s.bins it.* = it.* * 0.5;
    });
    worst = 0;
    for 4096..x.count - 1 worst = max(worst, abs(y[it] - 0.5 * x[it - late]));
    expect(worst < 1.0e-4, tprint("half the signal is off by %", worst));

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

// What the window-square sums come to, by hand: Hann's squares add to between 1/2 and 1 at a hop of n/2 and to a constant
// at n/4; Hamming is 0.08 at its ends, so 1 / 0.08^2 at a hop of n; Hann, Blackman and Tukey are 0 there, in effect.
stream_refuses_what_cant_reconstruct :: (t: *Test) {
    expect(abs(stream_reconstruction_gain(.{ n_fft = 1024, hop = 512 }) - 2) < 1.0e-9);
    expect(abs(stream_reconstruction_gain(.{ n_fft = 1024, hop = 256 }) - 1) < 1.0e-9);
    expect(abs(stream_reconstruction_gain(.{ n_fft = 1024, hop = 1024, window = .HAMMING }) - 1 / (0.08 * 0.08)) < 1.0e-6);
    expect_equal(stream_reconstruction_gain(.{ n_fft = 1024, hop = 1024, window = .RECTANGULAR }), 1.0);
    expect_equal(stream_reconstruction_gain(.{ n_fft = 1024, hop = 1024 }), FLOAT64_INFINITY);
    expect_equal(stream_reconstruction_gain(.{ n_fft = 1024, hop = 1024, window = .TUKEY }), FLOAT64_INFINITY);
    expect(stream_reconstruction_gain(.{ n_fft = 1024, hop = 1024, window = .BLACKMAN }) > 1.0e30);
    // A shorter window leaves samples uncovered if the hop is longer than it.
    expect_equal(stream_reconstruction_gain(.{ n_fft = 1024, window_length = 400, hop = 512 }), FLOAT64_INFINITY);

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

// Everything init accepts gives the input back, in float32 as well, within rounding scaled by its gain. This walks
// windows, sizes and hops, so nothing is taken on trust.
stream_accepts_only_what_reconstructs :: (t: *Test) {
    noise: White_Noise;
    init(*noise, seed = 41);
    x := NewArray(2500, float32);
    defer array_free(x);
    y := NewArray(2500, float32);
    defer array_free(y);
    process(*noise, x);
    accepted, refused := 0, 0;
    largest_gain: float64;
    its_error: float;
    for window: Dsp_Window.[.HANN, .HAMMING, .RECTANGULAR, .BLACKMAN, .BLACKMAN_HARRIS, .FLAT_TOP, .KAISER, .TUKEY] for n: int.[1, 2, 3, 16, 17, 64, 255, 256, 1000] {
        hop := ifx n <= 17 then 1 else n / 8;
        while hop <= n {
            options := Stft_Options.{ n_fft = n, hop = hop, window = window };
            gain := stream_reconstruction_gain(options);
            if gain <= MAX_STREAM_RECONSTRUCTION_GAIN {
                accepted += 1;
                s: Stft_Stream;
                init(*s, options);
                process(*s, x, y, #code {});
                late := stream_latency(s);
                worst: float;
                for k: late..x.count - 1 worst = max(worst, abs(y[k] - x[k - late]));
                close(*s);
                // Input peak is 1. Rounding is about 1e-7, amplified by at most gain against the loudest window sum, and
                // it builds up over the frames that overlap.
                limit := cast(float) (2.0e-6 * (gain + sqrt(cast(float64) n / hop)) + 1.0e-5);
                if gain > largest_gain {
                    largest_gain = gain;
                    its_error = worst;
                }
                expect(worst <= limit, tprint("% n_fft % hop %, gain %: off by %, limit %", window, n, hop, gain, worst, limit));
            } else {
                refused += 1;
            }
            hop = ifx n <= 64 then hop + 1 else ifx hop == n then n + 1 else min(hop + n / 8, n);
        }
    }
    expect(accepted > 100 && refused > 10, tprint("% accepted, % refused", accepted, refused));
    log("% accepted, % refused; the largest gain accepted, %, was off by %", accepted, refused, largest_gain, its_error);
} @test
