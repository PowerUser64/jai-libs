// Noise: the generator against SplitMix64's published first output, white noise's mean and variance, seeds, and the
// slope of pink and white spectra from a DFT-based power spectrum.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "dsp";
#import,dir "synth_helpers";

// SplitMix64 from seed 0 starts 0xE220A8397B1DCDAF, 0x6E789E6AA1B965F4, 0x06C45D188009454F (Vigna's reference
// code); the samples are their top 24 bits, mapped to -1 up to 1.
noise_white_matches_splitmix64 :: (t: *Test) {
    noise: White_Noise(float64);
    expect_equal(tick(*noise), (0xE2_20A8 - 8388608) / 8388608.0);
    expect_equal(tick(*noise), (0x6E_789E - 8388608) / 8388608.0);
    expect_equal(tick(*noise), (0x06_C45D - 8388608) / 8388608.0);
} @test

// The same seed gives the same samples, in float32 and float64 alike; another seed doesn't.
noise_seeds_are_deterministic :: (t: *Test) {
    a, b, c: White_Noise;
    init(*a, 12345);
    init(*b, 12345);
    init(*c, 12346);
    wide: White_Noise(float64);
    init(*wide, 12345);
    same, matches_wide, differs := true, true, 0;
    for 1..10000 {
        x := tick(*a);
        if x != tick(*b) same = false;
        if x != tick(*wide) matches_wide = false;
        if x != tick(*c) differs += 1;
    }
    expect(same && matches_wide);
    expect(differs > 9990);
    p, q: Pink_Noise;
    init(*p, 9);
    init(*q, 9);
    block_p, block_q: [64] float;
    process(*p, block_p);
    for *block_q it.* = tick(*q);
    for block_p expect_equal(it, block_q[it_index]);
} @test

// Uniform from -1 up to 1: mean 0 and variance 1/3, within five standard errors over 2^20 samples, all in range.
noise_white_statistics :: (t: *Test) {
    N :: 1 << 20;
    noise: White_Noise(float64);
    init(*noise, 2024);
    sum, sum2: float64;
    low, high: float64 = 1, -1;
    for 1..N {
        x := tick(*noise);
        sum += x;
        sum2 += x * x;
        low = min_or_nan(low, x);
        high = max_or_nan(high, x);
    }
    mean := sum / N;
    variance := sum2 / N - mean * mean;
    if !assert_that(abs(mean), less_than(5 * sqrt(1.0 / 3 / N))) print("mean %\n", mean);
    if !assert_that(abs(variance - 1.0 / 3), less_than(5 * sqrt(4.0 / 45 / N))) print("variance %\n", variance);
    if !assert_that(low, at_least(-1)) || !assert_that(high, less_than(1)) || !assert_that(low, less_than(-0.9999)) || !assert_that(high, greater_than(0.9999)) print("range % to %\n", low, high);
} @test

// The power spectra, averaged over 100 Hann-windowed DFTs of 2048 samples at 48 kHz, fall 3.01 dB an octave for pink
// noise and stay flat for white, within 0.5 dB, fitted over seven octaves from 94 Hz to 12 kHz, each octave within
// 0.3 dB of the fitted line.
noise_pink_falls_3_db_an_octave :: (t: *Test) {
    SIZE :: 2048;
    SEGMENTS :: 100;
    pink_noise: Pink_Noise(float64);
    init(*pink_noise, 1);
    white_noise: White_Noise(float64);
    init(*white_noise, 1);
    pink := NewArray(SIZE * SEGMENTS, float64,, temp);
    white := NewArray(SIZE * SEGMENTS, float64,, temp);
    process(*pink_noise, pink);
    process(*white_noise, white);
    pink_slope, pink_off := octave_slope_db(averaged_power(pink, SIZE, SEGMENTS, SIZE / 4), first = 4, octaves = 7);
    white_slope, white_off := octave_slope_db(averaged_power(white, SIZE, SEGMENTS, SIZE / 4), first = 4, octaves = 7);
    print("    pink % dB an octave, bands within % dB of the line; white % dB an octave, within % dB\n", formatFloat(pink_slope, trailing_width = 2), formatFloat(pink_off, trailing_width = 2), formatFloat(white_slope, trailing_width = 2), formatFloat(white_off, trailing_width = 2));
    if !assert_that(abs(pink_slope - -3.0103), less_than(0.5)) print("pink falls % dB an octave\n", pink_slope);
    if !assert_that(abs(white_slope), less_than(0.5)) print("white falls % dB an octave\n", white_slope);
    // Each octave on the line, as well as the slope: Kellett's filter is within 0.05 dB, and this measurement's own
    // scatter about 0.15 dB. Changing one of the filter's poles, 0.969 to 0.9, puts a band 0.76 dB off.
    if !assert_that(pink_off, less_than(0.3)) || !assert_that(white_off, less_than(0.3)) print("a band is % dB (pink) or % dB (white) off the line\n", pink_off, white_off);
    // Its level: within ±1.5, with an RMS between 0.1 and 0.3.
    sum2: float64;
    peak: float64;
    for pink {
        sum2 += it * it;
        peak = max_or_nan(peak, abs(it));
    }
    rms := sqrt(sum2 / pink.count);
    print("    pink RMS %, peak %\n", rms, peak);
    if !assert_that(rms, greater_than(0.1)) || !assert_that(rms, less_than(0.3)) || !assert_that(peak, less_than(1.5)) print("pink RMS %, peak %\n", rms, peak);
} @test

// Kellett's filter is linear, so pink noise is its white noise convolved with the filter's impulse response, which his
// refined coefficients (music-dsp list, 1999) give in closed form: each first-order section b = p * b + g * w adds
// g * p^k at lag k, the direct path adds 0.5362 at lag 0, and b6, a one-sample delay, adds 0.115926 at lag 1; then the
// gain of 0.11 this library applies. Checked here sample by sample against the same seed's white noise, from the
// response alone rather than the recursion.
noise_pink_is_kelletts_impulse_response :: (t: *Test) {
    POLES :: float64.[0.99886, 0.99332, 0.96900, 0.86650, 0.55000, -0.7616];
    GAINS :: float64.[0.0555179, 0.0750759, 0.1538520, 0.3104856, 0.5329522, -0.0168980];
    GAIN :: 0.11;
    N :: 400;
    h: [N] float64;
    for k: 0..N - 1 {
        for p: POLES h[k] += GAINS[it_index] * pow(p, cast(float64) k);
        if k == 0 h[k] += 0.5362;
        if k == 1 h[k] += 0.115926;
        h[k] *= GAIN;
    }
    // A known value: the response at lag 0 is the sum of all the direct gains, 1.6471856, times 0.11.
    expect_near(h[0], 0.181190416, 1.0e-12);

    for seed: u64.[0, 99] {
        white_noise: White_Noise(float64);
        init(*white_noise, seed);
        white: [N] float64;
        process(*white_noise, white);
        pink_noise: Pink_Noise(float64);
        init(*pink_noise, seed);
        pink: [N] float64;
        process(*pink_noise, pink);
        worst: float64;
        for n: 0..N - 1 {
            want: float64;
            for k: 0..n want += h[k] * white[n - k];
            worst = max_or_nan(worst, abs(pink[n] - want));
        }
        if !assert_that(worst, less_than(1.0e-12)) print("seed %: pink differs from the response by up to %\n", seed, worst);
    }
} @test
