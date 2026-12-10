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

// Once settled, a windowed level stays inside what the mean square's ripple allows, whatever the attack and release:
// RMS sqrt(1 - a) to RMS sqrt(1 + a), for a the size of the one-pole's response at twice the sine's frequency.
follower_rms_window_stays_within_its_ripple :: (t: *Test) {
    RATE :: 48000.0;
    for window_ms: float64.[10, 50] for frequency: float64.[50, 100, 997, 5000] for times: ([2] float64).[.[5, 100], .[0, 0], .[0.1, 500], .[100, 5]] {
        f: Envelope_Follower(float64);
        init(*f, RATE, times[0], times[1], .RMS, rms_window_ms = window_ms);
        c := exp(-1000 / (window_ms * RATE));
        w := 2 * TAU64 * frequency / RATE;
        a := (1 - c) / sqrt(1 - 2 * c * cos(w) + c * c);
        rms := 0.5 / sqrt(cast(float64) 2);
        low, high := rms * sqrt(1 - a), rms * sqrt(1 + a);
        lowest, highest: float64 = 1.0e9, -1.0e9;
        for n: 0..239999 {
            level := tick(*f, 0.5 * sin(TAU64 * frequency * n / RATE));
            if n > 192000 {
                lowest = min(lowest, level);
                highest = max(highest, level);
            }
        }
        name := tprint("window % ms, % Hz, %/% ms", window_ms, frequency, times[0], times[1]);
        expect(lowest >= low - 1.0e-9, tprint("%: % is under %", name, lowest, low));
        expect(highest <= high + 1.0e-9, tprint("%: % is over %", name, highest, high));
    }
    // What the comment on Envelope_Follower says of two cases.
    near :: (frequency: float64, window_ms: float64) -> float64 {
        return sqrt(1 + 1 / sqrt(1 + 16 * PI64 * PI64 * frequency * frequency * window_ms * window_ms * 1.0e-6)) - 1;
    }
    expect(near(1000, 50) < 0.0008 + 5.0e-5 && near(1000, 50) > 0.0008 - 5.0e-5, tprint("%", near(1000, 50)));
    expect(near(100, 10) < 0.04 && near(100, 10) > 0.035, tprint("%", near(100, 10)));
} @test

// set_times changes the rate, so the RMS window has to move with it.
follower_set_times_moves_the_window :: (t: *Test) {
    f: Envelope_Follower(float64);
    init(*f, 48000, 5, 100, .RMS, rms_window_ms = 50);
    expect(abs(f.window - exp(cast(float64) -1000 / (50 * 48000))) < 1.0e-15);
    set_times(*f, 96000, 0, 0);
    expect(abs(f.window - exp(cast(float64) -1000 / (50 * 96000))) < 1.0e-15, tprint("window %", f.window));
    level: float64;
    reset(*f);
    for 1..4800 level = tick(*f, 1); // 50 ms at 96 kHz
    expect(abs(level - sqrt(1 - exp(cast(float64) -1))) < 1.0e-11, tprint("after the window at the new rate %", level));
    // And a follower without a window keeps none.
    p: Envelope_Follower(float64);
    init(*p, 48000, 5, 100, .RMS);
    set_times(*p, 96000, 5, 100);
    expect_equal(p.window, 0.0);
} @test

// reset takes a level, not a square: with a window, the level and the mean square both start from it.
follower_rms_window_reset_is_a_level :: (t: *Test) {
    f: Envelope_Follower(float64);
    init(*f, 48000, 5, 100, .RMS, rms_window_ms = 10);
    reset(*f, 0.5);
    expect_equal(f.state, 0.5);
    expect_equal(f.mean_square, 0.25);
    expect(abs(tick(*f, 0.5) - 0.5) < 1.0e-12); // Already there
} @test
