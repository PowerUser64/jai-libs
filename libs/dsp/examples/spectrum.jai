// The spectrum of two tones in noise: a windowed real FFT finds their frequencies, and Welch's method their power.
// Build from libs/dsp: jaic examples/spectrum.jai -import_dir .. -exe .build/spectrum && .build/spectrum
#import "Basic";
#import "Math";
#import "dsp";

main :: () {
    RATE :: 48000.0;
    N :: 4096;

    // 1 kHz at amplitude 1 and 7.5 kHz at 0.1, with a little noise.
    x := NewArray(N * 8, float32);
    defer array_free(x);
    seed: u32 = 1;
    for *x {
        seed = seed * 1664525 + 1013904223;
        noise := (cast(float64) (seed >> 8) / (1 << 24) - 0.5) * 0.01;
        t := it_index / RATE;
        it.* = cast(float32) (sin(TAU64 * 1000 * t) + 0.1 * sin(TAU64 * 7500 * t) + noise);
    }

    // One frame: Blackman-Harris window, real FFT plan made once.
    window := make_window(float32, .BLACKMAN_HARRIS, N);
    defer array_free(window);
    plan := make_real_fft_plan(float32, N);
    defer close(*plan);
    frame := NewArray(N, float32);
    defer array_free(frame);
    bins := NewArray(N / 2 + 1, Complex32);
    defer array_free(bins);
    for i: 0..N - 1 frame[i] = x[i] * window[i];
    fft_forward(*plan, frame, bins);

    gain: float64;
    for window gain += it;
    print("Peaks of a % point FFT at % Hz, to the nearest bin of % Hz:\n", N, RATE, RATE / N);
    for 0..1 {
        best := 1;
        for k: 1..bins.count - 2 if abs(bins[k]) > abs(bins[best]) best = k;
        level := 20 * log(abs(bins[best]) * 2 / gain) / log(10.0);
        print("  % Hz, % dB\n", formatFloat(best * RATE / N, trailing_width = 1), formatFloat(level, trailing_width = 1));
        // Clear the peak's main lobe before looking for the next one.
        for k: max(0, best - 8)..min(bins.count - 1, best + 8) bins[k] = .{};
    }

    frequencies, psd := welch_psd(x, RATE, .{ segment_length = 2048 });
    defer {
        array_free(frequencies);
        array_free(psd);
    }
    total: float64;
    for psd total += it * (RATE / 2048);
    print("Welch: total power % (want 0.505 for the tones, plus the noise's 0.0000083)\n", formatFloat(total, trailing_width = 4));
}
