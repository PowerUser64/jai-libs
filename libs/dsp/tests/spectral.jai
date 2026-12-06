// STFT, ISTFT, spectrogram and Welch tests: librosa and scipy.signal, and reconstruction.

#import "dsp"; // before Math, whose own `Complex` would otherwise be the one these files see
#import "Basic";
#import "Math";
#import "Extensions/Testing";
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
