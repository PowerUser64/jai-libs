// Chorus, flanger and phaser against closed forms; the comparisons with the references are in blocks_golden.jai.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "dsp";

// Stopped (depth 0) at a whole number of samples, a flanger is a feedback comb: the delayed path of an impulse is
// g^(k-1) at k delays, and the mix adds 1 - mix at 0.
flanger_stopped_is_a_comb :: (t: *Test) {
    for feedback: float64.[0, 0.7, -0.5] for mix: float64.[1, 0.5] {
        c: Chorus(float64);
        init(*c, 48000);
        defer close(*c);
        c.delay_ms = 1; // 48 samples
        c.depth_ms = 0;
        c.feedback = feedback;
        c.mix = mix;
        y := NewArray(480, float64,, temp);
        y[0] = 1;
        process(*c, y, y);
        for y {
            want: float64 = 0;
            if it_index == 0 want = 1 - mix;
            else if it_index % 48 == 0 want = mix * exp_int(feedback, it_index / 48 - 1);
            if !assert_that(abs(it - want), less_than(1.0e-15)) print("feedback %, mix %, sample %: % for %\n", feedback, mix, it_index, it, want);
        }
    }
} @test

// The sweep: with mix 1 and no feedback the output is the input read at the swept delay, and on a slow ramp, whose
// cubic reading is exact, that is the ramp's value at that delay.
chorus_reads_the_swept_delay :: (t: *Test) {
    c: Chorus(float64);
    init(*c, 48000, rate_hz = 3);
    defer close(*c);
    c.delay_ms = 10;
    c.depth_ms = 4;
    c.mix = 1;
    worst: float64;
    for n: 0..47999 {
        y := tick(*c, cast(float64) n);
        delay := (10 + 4 * sin(TAU64 * 3 * n / 48000)) * 48;
        if n > 1000 worst = max_or_nan(worst, abs(y - (n - delay)));
        advance(*c);
    }
    if !assert_that(worst, less_than(1.0e-8)) print("off by %\n", worst);
} @test

// Channel c's sine lags by c times the spread: channel 1 of a stereo chorus is a mono one started that far back.
chorus_channels_are_spread :: (t: *Test) {
    stereo, mono: Chorus(float64);
    init(*stereo, 48000, channels = 2, rate_hz = 2);
    init(*mono, 48000, rate_hz = 2);
    defer close(*stereo);
    defer close(*mono);
    stereo.spread = 0.3;
    mono.phase = 0.7;
    left := NewArray(4800, float64,, temp);
    right := NewArray(4800, float64,, temp);
    expected := NewArray(4800, float64,, temp);
    noise: White_Noise(float64);
    init(*noise, 3);
    process(*noise, right);
    process(*mono, right, expected);
    channels := ([] float64).[left, right];
    process_channels(*stereo, channels);
    worst: float64;
    // The two phases add up their increments from different starts, so they round differently: by up to about 1e-13
    // of a cycle after 4800 samples, which moves a delay of 144 samples' depth by 1e-10 samples.
    for right worst = max_or_nan(worst, abs(it - expected[it_index]));
    if !assert_that(worst, less_than(1.0e-8)) print("off by %\n", formatFloat(worst, mode = .SCIENTIFIC));
} @test

// Stopped, a phaser of n stages at mix 1/2 and no feedback cancels wherever the chain's phase is -180° (mod 360°).
// Each first-order allpass turns by -2 atan(s / wc), so for 4 stages that is where atan(s / wc) is 22.5° or 67.5°,
// and, through the bilinear transform, at the f with tan(π f / rate) = tan(π corner / rate) tan(22.5°) or tan(67.5°).
// At the corner the chain is at -360°, and the output is the input; so it is at DC.
phaser_stopped_has_its_notches :: (t: *Test) {
    CORNER :: 1000.0;
    RATE :: 48000.0;
    for notch_degrees: float64.[22.5, 67.5, -1] {
        p: Phaser(float64);
        init(*p, RATE);
        p.low_hz = CORNER;
        p.high_hz = CORNER;
        p.stages = 4;
        frequency: float64 = CORNER;
        if notch_degrees > 0 frequency = RATE / PI64 * atan(tan(PI64 * CORNER / RATE) * tan(notch_degrees * PI64 / 180));
        size: float64;
        for n: 0..47999 {
            y := tick(*p, sin(TAU64 * frequency * n / RATE));
            advance(*p);
            if n > 24000 size = max_or_nan(size, abs(y));
        }
        want: float64 = 1;
        if notch_degrees > 0 want = 0;
        if !assert_that(abs(size - want), less_than(1.0e-9)) print("at % Hz: %\n", frequency, size);
    }
    p: Phaser(float64);
    init(*p, RATE);
    y: float64;
    for 1..48000 y = tick(*p, 1);
    assert_that(abs(y - 1), less_than(1.0e-12));
} @test

#scope_file

exp_int :: (x: float64, n: int) -> float64 {
    r: float64 = 1;
    for 1..n r *= x;
    return r;
}
