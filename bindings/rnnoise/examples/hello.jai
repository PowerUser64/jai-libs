// Denoises three seconds of a synthetic voice buried in white noise at 0 dB SNR, and says how much cleaner it came out
// and when RNNoise heard a voice. Needs no arguments and no files.
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
#import "Basic";
#import "Math";
#import "Random";
#import "rnnoise";

main :: () {
    clean := voice(3 * RNNOISE_SAMPLE_RATE);
    noisy := NewArray(clean.count, float32);
    random_seed(1);
    noise_level := cast(float32) sqrt(power(clean) * 3); // uniform noise in [-a, a] has power a^2 / 3: so 0 dB SNR
    for clean noisy[it_index] = it + noise_level * (random_get_zero_to_one() * 2 - 1);

    denoised, error := rnnoise(noisy); // lined up with the input, delay taken out
    defer array_free(denoised);
    if error {
        print("%\n", error);
        exit(1);
    }
    print("RNNoise %, running its % code\n", RNNOISE_VERSION, rnnoise_simd());
    print("SNR: % dB in, % dB out\n", formatFloat(snr(noisy, clean), trailing_width = 1), formatFloat(snr(denoised, clean), trailing_width = 1));

    // Frame by frame, for the voice probability. Each frame's output is the input of two frames before.
    d, open_error := open_rnnoise();
    defer close(*d);
    if open_error {
        print("%\n", open_error);
        exit(1);
    }
    out: [RNNOISE_FRAME_SIZE] float32;
    print("voice probability, every 0.1 s: ");
    for k: 0..noisy.count / RNNOISE_FRAME_SIZE - 1 {
        vad := denoise_frame(*d, out, array_view(noisy, k * RNNOISE_FRAME_SIZE, RNNOISE_FRAME_SIZE));
        if k % 10 == 9 print("%", ifx vad > 0.5 then "#" else ".");
    }
    print("\n");
}

// A buzz at a wandering pitch near 120 Hz through two vowel-like resonances, in 250 ms syllables with a pause after
// every third: enough like speech for RNNoise's model. Steady tones, by contrast, it removes as noise.
voice :: (count: int) -> [] float32 {
    result := NewArray(count, float32);
    phase: float64;
    y1, y2, z1, z2: float64;
    for i: 0..count - 1 {
        t := i / cast(float64) RNNOISE_SAMPLE_RATE;
        phase += (120 + 30 * sin(TAU64 * 0.7 * t)) / RNNOISE_SAMPLE_RATE;
        pulse: float64 = 0;
        if phase >= 1 {
            phase -= 1;
            pulse = 1;
        }
        syllable := t / 0.25;
        envelope := sin(PI64 * (syllable - floor(syllable)));
        if cast(int) syllable % 4 == 3 envelope = 0;
        f1 := ifx cast(int) syllable % 2 then 700.0 else 300.0; // /a/ and /u/, roughly
        f2 := ifx cast(int) syllable % 2 then 1100.0 else 900.0;
        y := pulse * 0.01 + 2 * 0.995 * cos(TAU64 * f1 / RNNOISE_SAMPLE_RATE) * y1 - 0.995 * 0.995 * y2;
        y2 = y1;
        y1 = y;
        z := pulse * 0.01 + 2 * 0.993 * cos(TAU64 * f2 / RNNOISE_SAMPLE_RATE) * z1 - 0.993 * 0.993 * z2;
        z2 = z1;
        z1 = z;
        result[i] = cast(float32) ((y + 0.5 * z) * envelope * envelope);
    }
    return result;
}

power :: (x: [] float32) -> float64 {
    sum: float64;
    for x sum += it * it;
    return sum / x.count;
}

// Signal-to-noise ratio of `x` against `clean`, in dB, from half a second in.
snr :: (x: [] float32, clean: [] float32) -> float64 {
    signal, error: float64;
    for i: RNNOISE_SAMPLE_RATE / 2..clean.count - 1 {
        signal += clean[i] * clean[i];
        error += (x[i] - clean[i]) * (x[i] - clean[i]);
    }
    return 10 * log(signal / error) / log(10.0);
}
