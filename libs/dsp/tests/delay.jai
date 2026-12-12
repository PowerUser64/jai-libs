// Delay lines: whole-sample delays exact, interpolation exact where it should be, the delay of each fractional read
// measured from its impulse response, and a delay that moves every sample.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "dsp";

// Every sample comes back exactly `delay` writes later, for each delay up to the maximum, and delays past it clamp.
delay_whole_samples_are_exact :: (t: *Test) {
    line: Delay_Line(float64);
    init(*line, max_delay = 100);
    defer close(*line);
    expect_equal(line.buffer.count, 128);
    input: [1000] float64;
    noise: White_Noise(float64);
    process(*noise, input);
    for delay: 0..100 {
        reset(*line);
        exact := true;
        for x, n: input {
            y := tick(*line, x, delay);
            want := ifx n >= delay then input[n - delay] else 0.0;
            if y != want exact = false;
        }
        expect(exact, tprint("delay %", delay));
    }
    expect_equal(read(*line, 500), read(*line, 100));
    expect_equal(read(*line, -3), read(*line, 0));
} @test

// A linear read is the straight line between neighbours; a cubic read is exact on a cubic signal.
delay_interpolation_is_exact_where_it_should_be :: (t: *Test) {
    line: Delay_Line(float64);
    init(*line, max_delay = 32);
    defer close(*line);
    cubic :: (x: float64) -> float64 {
        return 0.001 * x * x * x - 0.05 * x * x + 0.3 * x - 2;
    }
    LAST :: 40;
    for n: 0..LAST write(*line, cubic(cast(float64) n));
    for delay: float64.[1, 1.25, 2.5, 7.9, 30.125, 32] {
        // The sample `delay` writes back is cubic(LAST - delay).
        got := read_cubic(*line, delay);
        if !assert_that(abs(got - cubic(LAST - delay)), less_than(1.0e-12)) print("cubic at % reads %, not %\n", delay, got, cubic(LAST - delay));
        whole := cast(int) floor(delay);
        f := delay - whole;
        a := cubic(cast(float64) (LAST - whole));
        b := cubic(cast(float64) (LAST - whole - 1));
        if !assert_that(abs(read_linear(*line, delay) - (a + f * (b - a))), less_than(1.0e-12)) print("linear at %\n", delay);
    }
    // Below 1 the cubic read clamps to 1, as it needs a newer sample.
    expect_equal(read_cubic(*line, 0.3), read(*line, 1));
} @test

// The delay a fractional read gives, from its impulse response h: at DC the group delay, Σ k h[k] / Σ h[k], is the
// delay asked for, for all three reads. Cubic at a fraction of 1/2 has symmetric taps, so it's linear in phase: the
// same delay at 10 kHz. The allpass passes 10 kHz at full level, where linear interpolation at a half sample passes
// cos(w/2), 0.79.
delay_fractional_reads_have_their_group_delay :: (t: *Test) {
    LENGTH :: 400;
    Read_Kind :: enum {
        LINEAR;
        CUBIC;
        ALLPASS;
    }
    impulse_response :: (kind: Read_Kind, delay: float64) -> [] float64 {
        line: Delay_Line(float64);
        init(*line, max_delay = 64);
        defer close(*line);
        h := NewArray(LENGTH, float64,, temp);
        for n: 0..LENGTH - 1 {
            write(*line, ifx n == 0 then 1.0 else 0.0);
            if kind == {
                case .LINEAR; h[n] = read_linear(*line, delay);
                case .CUBIC; h[n] = read_cubic(*line, delay);
                case .ALLPASS; h[n] = read_allpass(*line, delay);
            }
        }
        return h;
    }
    // H(w) = Σ h[k] e^(-iwk), and the group delay Re(Σ k h[k] e^(-iwk) / H(w)).
    response :: (h: [] float64, w: float64) -> magnitude: float64, group_delay: float64 {
        hr, hi, kr, ki: float64;
        for h {
            c := cos(w * it_index);
            s := -sin(w * it_index);
            hr += it * c;
            hi += it * s;
            kr += it_index * it * c;
            ki += it_index * it * s;
        }
        m2 := hr * hr + hi * hi;
        return sqrt(m2), (kr * hr + ki * hi) / m2;
    }
    W_10K :: TAU64 * 10000 / 48000;
    for delay: float64.[3.5, 4.2, 10.75, 20.01] {
        for kind: Read_Kind.[.LINEAR, .CUBIC, .ALLPASS] {
            h := impulse_response(kind, delay);
            _, dc_delay := response(h, 0);
            if !assert_that(abs(dc_delay - delay), less_than(1.0e-9)) print("% at %: group delay at DC %\n", kind, delay, dc_delay);
            magnitude, high_delay := response(h, W_10K);
            if kind == .ALLPASS { if !assert_that(abs(magnitude - 1), less_than(1.0e-9)) print("allpass at %: |H| at 10 kHz %\n", delay, magnitude); }
            if kind == .CUBIC && delay == 3.5 { if !assert_that(abs(high_delay - 3.5), less_than(1.0e-9)) print("cubic at 3.5: delay at 10 kHz %\n", high_delay); }
            if kind == .LINEAR && delay == 3.5 { if !assert_that(abs(magnitude - cos(W_10K / 2)), less_than(1.0e-12)) print("linear at 3.5: |H| at 10 kHz %\n", magnitude); }
        }
    }
} @test

// A delay that moves every sample, from 10 to 30 samples over 2000, as a vibrato's would: each read matches the
// sine at the time it was asked for, sin(w (n - d(n))), within the interpolation's error at 200 Hz.
delay_modulated_reads_follow_the_delay :: (t: *Test) {
    line: Delay_Line(float64);
    init(*line, max_delay = 40);
    defer close(*line);
    W :: TAU64 * 200 / 48000;
    worst_linear, worst_cubic: float64;
    for n: 0..1999 {
        write(*line, sin(W * n));
        d := 10 + 20 * cast(float64) n / 2000;
        if n < 40 continue;
        want := sin(W * (n - d));
        worst_linear = max_or_nan(worst_linear, abs(read_linear(*line, d) - want));
        worst_cubic = max_or_nan(worst_cubic, abs(read_cubic(*line, d) - want));
    }
    // Linear's error is at most w²/8 for a unit sine, cubic's about w⁴ · 3/128.
    if !assert_that(worst_linear, less_than(W * W / 8 + 1.0e-12)) print("linear's worst error %\n", worst_linear);
    if !assert_that(worst_cubic, less_than(W * W * W * W * 3 / 128 + 1.0e-12)) print("cubic's worst error %\n", worst_cubic);
    assert_that(worst_cubic, less_than(worst_linear / 100));
} @test

// init allocates from context.allocator and close frees it; close is safe twice and on a zero value; float32 works.
delay_lifetime :: (t: *Test) {
    zero: Delay_Line;
    close(*zero);
    line: Delay_Line;
    init(*line, 0);
    expect_equal(line.buffer.count, 4);
    write(*line, 0.5);
    expect_equal(read(*line, 0), 0.5);
    expect_equal(read_cubic(*line, 3), 0.5);
    init(*line, 1000); // again: frees the first buffer
    expect_equal(line.buffer.count, 1024);
    close(*line);
    close(*line);
    expect(line.buffer.data == null);
} @test
