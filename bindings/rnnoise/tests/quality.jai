// What RNNoise does to signals whose clean part is known exactly: tests/signals.jai's synthetic voice, tones and a
// chirp, with white noise added at a known signal-to-noise ratio.
//
// Measured with this binding on linux-x64 (AVX2) and linux-arm64 (NEON, under qemu), noise seeds 1 to 5, 3 seconds
// each; the two code paths agreed within 0.002 dB. Input SNR is measured as output SNR is, so it reads about 0.85 dB
// under the nominal value: the first half second, left out, holds more of the voice than the rest.
//   - synthetic voice at a nominal 0 dB: 10.8 to 11.1 dB out, 11.66 to 11.90 dB better. Threshold 9 dB.
//   - at 5 dB: 11.9 to 12.1 dB out, 7.75 to 7.98 dB better. Threshold 6 dB.
//   - at 10 dB: 12.5 to 12.7 dB out, 3.40 to 3.54 dB better. Threshold 2 dB.
//   - at 20 dB it gets worse, to about 13 dB: what RNNoise removes of the voice itself outweighs the noise. Not checked.
// The thresholds leave about 2.5, 1.75 and 1.4 dB for other noise and compilers. SNR is the clean signal's energy over
// the energy of (output - clean), with RNNoise's delay taken out (by [rnnoise]; streaming.jai checks the delay), from
// the first half second on, while its recurrent state settles.
//
// Steady tones and chirps aren't speech, and RNNoise's model treats them as noise: measured 96 to 103 dB down for the
// three tones and 72 to 75 dB for the chirp, so the threshold is 25 dB. That's what the model is for, so the test checks
// that, rather than an SNR gain on them, which there isn't.
//
// Voice probability: white noise alone at 0.01, 0.1 and 0.5 gives means of 0.002, 0.006 and 0.011, and at 0.5 one
// frame in 225 over 0.5 (the loudest 0.64); thresholds a mean under 0.05 and at most 1% of frames over 0.5. The voice,
// clean or at 10 dB SNR, gives 0.9999 in the middle of its syllables; threshold 0.9.
//
// Mutation: passing [-1, 1] floats to RNNoise unscaled (dropping the 32768) makes every SNR check fail: -0.2, -0.5 and
// -1.4 dB "better".
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "rnnoise";

a_voice_in_noise_comes_out_cleaner :: (t: *Test) {
    Case :: struct {
        snr_in: float64;
        min_gain: float64;
    }
    for c: Case.[.{ 0, 9 }, .{ 5, 6 }, .{ 10, 2 }] {
        for seed: 1..5 {
            clean := speech_like(3 * SR,, temp);
            noisy := add_noise(clean, c.snr_in, cast(u64) seed,, temp);
            before := snr_db(noisy, clean, SR / 2);
            out, error := rnnoise(to_float32(noisy,, temp),, temp);
            require_equal(error, "");
            after := snr_db(out, clean, SR / 2);
            log("voice at % dB, seed %: % dB in, % dB out, % dB better", c.snr_in, seed, before, after, after - before);
            if !assert_that(after - before, at_least(c.min_gain)) print("at % dB SNR (seed %), RNNoise improved it by % dB; expected at least %\n", c.snr_in, seed, after - before, c.min_gain);
        }
    }
} @test

tones_and_chirps_are_removed_as_noise :: (t: *Test) {
    for which: 0..1 {
        clean := ifx which == 0 then tones(2 * SR,, temp) else chirp(2 * SR,, temp);
        noisy := add_noise(clean, 10, 7,, temp);
        out := rnnoise(to_float32(noisy,, temp),, temp);
        drop := 10 * log10(mean_power(noisy, SR / 2) / mean_power(out, SR / 2));
        log("% at 10 dB SNR: % dB quieter", ifx which == 0 then "tones" else "chirp", drop);
        if !assert_that(drop, at_least(25)) print("expected RNNoise to treat steady tones and chirps as noise, at least 25 dB down; got %\n", drop);
    }
} @test

silence_stays_silent :: (t: *Test) {
    d, error := open_rnnoise();
    defer close(*d);
    require_equal(error, "");
    zero: [RNNOISE_FRAME_SIZE] float32;
    out: [RNNOISE_FRAME_SIZE] float32;
    for 1..200 {
        vad := denoise_frame(*d, out, zero);
        expect(vad == 0, tprint("voice probability % on silence", vad));
        for out if it != 0 {
            fail(t, tprint("silence in, % out", it));
            return;
        }
    }
    // Noise at about -90 dB: RNNoise counts it as silence and passes it through unchanged, so near-silence comes out.
    noise := white_noise(SR, 11,, temp);
    for *noise it.* *= 0.00003;
    out_all := rnnoise(to_float32(noise,, temp),, temp);
    peak: float64 = 0;
    for out_all peak = max_or_nan(peak, abs(it));
    log("-90 dB noise in, peak % out", peak);
    if !assert_that(peak, less_than(0.0001)) print("near-silence in, peak % out\n", peak);
} @test

voice_probability :: (t: *Test) {
    // Noise alone, at three levels: low throughout.
    for level: float64.[0.01, 0.1, 0.5] {
        noise := white_noise(5 * SR, 21,, temp);
        for *noise it.* *= level;
        mean, peak, over_half := vad_stats(to_float32(noise,, temp));
        log("noise at %: vad mean %, peak %, frames over 0.5: %", level, mean, peak, over_half);
        if !assert_that(mean, less_than(0.05)) print("noise at %: mean voice probability %\n", level, mean);
        if !assert_that(over_half, at_most(0.01)) print("noise at %: % of frames have a voice probability over 0.5\n", level, over_half);
    }
    // The synthetic voice, clean and at 10 dB SNR, over frames in the middle of a syllable: high.
    clean := speech_like(5 * SR,, temp);
    for snr: float64.[1000, 10] {
        signal := ifx snr == 1000 then clean else add_noise(clean, snr, 5,, temp); // no NaN: 1000 or 10
        mean := voiced_vad(to_float32(signal,, temp));
        log("voice at % dB SNR: vad mean % in syllables", snr, mean);
        if !assert_that(mean, greater_than(0.9)) print("voice at % dB SNR: mean voice probability % in syllables\n", snr, mean);
    }
} @test

#scope_file

snr_db :: (out: [] $T, clean: [] float64, from: int) -> float64 {
    signal: float64 = 0;
    error: float64 = 0;
    for i: from..clean.count - 1 {
        signal += clean[i] * clean[i];
        e := cast(float64) out[i] - clean[i];
        error += e * e;
    }
    return 10 * log10(signal / error);
}

log10 :: (x: float64) -> float64 {
    return log(x) / log(10.0);
}

// Mean and largest voice probability, past the first 50 frames.
vad_stats :: (x: [] float32) -> mean: float64, peak: float64, over_half: float64 {
    d := open_rnnoise();
    defer close(*d);
    out: [RNNOISE_FRAME_SIZE] float32;
    sum: float64 = 0;
    peak: float64 = 0;
    count := 0;
    over := 0;
    for k: 0..x.count / RNNOISE_FRAME_SIZE - 1 {
        vad := denoise_frame(*d, out, array_view(x, k * RNNOISE_FRAME_SIZE, RNNOISE_FRAME_SIZE));
        if k < 50 continue;
        sum += vad;
        peak = max_or_nan(peak, vad);
        if vad > 0.5 over += 1;
        count += 1;
    }
    return sum / count, peak, over / cast(float64) count;
}

// Mean voice probability over frames within the middle half of a sounding syllable of speech_like (250 ms syllables,
// every fourth silent). A frame's probability describes the frame RNNoise outputs then, two frames back.
voiced_vad :: (x: [] float32) -> float64 {
    d := open_rnnoise();
    defer close(*d);
    out: [RNNOISE_FRAME_SIZE] float32;
    sum: float64 = 0;
    count := 0;
    for k: 0..x.count / RNNOISE_FRAME_SIZE - 1 {
        vad := denoise_frame(*d, out, array_view(x, k * RNNOISE_FRAME_SIZE, RNNOISE_FRAME_SIZE));
        center := (k * RNNOISE_FRAME_SIZE - RNNOISE_FRAME_DELAY + RNNOISE_FRAME_SIZE / 2) / cast(float64) SR;
        if center < 0.5 continue;
        syllable := center / 0.25;
        phase := syllable - floor(syllable);
        if (cast(int) syllable) % 4 == 3 || phase < 0.25 || phase > 0.75 continue;
        sum += vad;
        count += 1;
    }
    return sum / count;
}
