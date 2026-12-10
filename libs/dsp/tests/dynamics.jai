// Envelope followers: attack and release time constants, and the levels they settle at on sines.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "dsp";

// A step from 0 to 1 reaches 1 - 1/e after the attack time, and the fall back to 0 reaches 1/e of where it started
// after the release time; after k samples the level is exactly 1 - c^k for c = exp(-1 / samples).
follower_time_constants :: (t: *Test) {
    RATE :: 48000.0;
    f: Envelope_Follower(float64);
    init(*f, RATE, attack_ms = 5, release_ms = 50);
    level: float64;
    for 1..240 level = tick(*f, 1); // 5 ms
    expect(abs(level - (1 - exp(cast(float64) -1))) < 1.0e-12, tprint("after the attack time %", level));
    for 1..240 level = tick(*f, 1);
    expect(abs(level - (1 - exp(cast(float64) -2))) < 1.0e-12, tprint("after twice the attack time %", level));
    start := level;
    for 1..2400 level = tick(*f, 0); // 50 ms
    expect(abs(level - start * exp(cast(float64) -1)) < 1.0e-12, tprint("after the release time %", level));
    // A negative input counts by its size.
    reset(*f);
    for 1..240 level = tick(*f, -1);
    expect(abs(level - (1 - exp(cast(float64) -1))) < 1.0e-12);
    // Times of 0 follow at once.
    instant: Envelope_Follower(float64);
    expect_equal(tick(*instant, -0.25), 0.25);
    expect_equal(tick(*instant, 0.125), 0.125);
} @test

// On a sine of amplitude 0.5, a fast-attack, slow-release peak follower settles just under 0.5, and an RMS follower
// with 50 ms times at 0.5/√2, its ripple averaging out over a cycle.
follower_levels_on_a_sine :: (t: *Test) {
    RATE :: 48000.0;
    W :: TAU64 * 1000 / RATE;
    peak, rms: Envelope_Follower(float64);
    init(*peak, RATE, attack_ms = 0.1, release_ms = 500);
    init(*rms, RATE, attack_ms = 50, release_ms = 50, mode = .RMS);
    x := NewArray(48000, float64,, temp);
    for *x it.* = 0.5 * sin(W * it_index);
    peaks := NewArray(x.count, float64,, temp);
    levels := NewArray(x.count, float64,, temp);
    process(*peak, x, peaks);
    process(*rms, x, levels);
    // The last cycle, 48 samples.
    low, high, mean: float64 = 1, 0, 0;
    for i: x.count - 48..x.count - 1 {
        low = min(low, peaks[i]);
        high = max(high, peaks[i]);
        mean += levels[i] / 48;
    }
    expect(high <= 0.5 && low > 0.49, tprint("peak follower from % to %", low, high));
    expect(abs(mean - 0.5 / sqrt(2.0)) < 0.002, tprint("RMS %", mean));
    // process writes what tick would have.
    again: Envelope_Follower(float64);
    init(*again, RATE, attack_ms = 50, release_ms = 50, mode = .RMS);
    same := true;
    for x if tick(*again, it) != levels[it_index] same = false;
    expect(same);
} @test

// With a window, RMS reads a sine's RMS whatever the attack and release: peak / sqrt 2. Without, a fast attack and slow
// release read much more. The mean square itself follows its time constant, exactly.
follower_rms_window_reads_the_rms :: (t: *Test) {
    RATE :: 48000.0;
    windowed: Envelope_Follower(float64);
    init(*windowed, RATE, attack_ms = 5, release_ms = 100, mode = .RMS, rms_window_ms = 50);
    plain: Envelope_Follower(float64);
    init(*plain, RATE, attack_ms = 5, release_ms = 100, mode = .RMS);
    a, b: float64;
    for n: 0..95999 {
        x := 0.5 * sin(TAU64 * 997 * n / RATE);
        a = tick(*windowed, x);
        b = tick(*plain, x);
    }
    expect(abs(a - 0.5 / sqrt(2.0)) < 0.002, tprint("windowed %", a));
    expect(b > 0.45 && b < 0.5, tprint("without a window %", b));

    // A step of 1, with instant attack and release: sqrt(1 - exp(-t / window)).
    step: Envelope_Follower(float64);
    init(*step, RATE, attack_ms = 0, release_ms = 0, mode = .RMS, rms_window_ms = 10);
    level: float64;
    for 1..480 level = tick(*step, 1);
    expect(abs(level - sqrt(1 - exp(cast(float64) -1))) < 1.0e-12, tprint("after the window %", level));
    // And attack smooths that level, not its square: a level reset to 1 reads 1 at once on the same signal.
    reset(*step, 1);
    expect(abs(tick(*step, 1) - 1) < 1.0e-12);
    // A PEAK follower ignores rms_window_ms.
    peak: Envelope_Follower(float64);
    init(*peak, RATE, 0, 0, rms_window_ms = 10);
    expect_equal(tick(*peak, -0.25), 0.25);
} @test
