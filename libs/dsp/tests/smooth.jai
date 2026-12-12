// Parameter smoothers: time constants, ramp lengths and sample-accurate retargeting.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "dsp";

exponential_smoother_covers_1_minus_1_over_e_in_its_time :: (t: *Test) {
    // 10 ms at 48 kHz: 480 samples.
    d64: Smoother(float64);
    init(*d64, time_ms = 10, rate = 48000);
    set_target(*d64, 1);
    f32: Smoother(float32);
    init(*f32, time_ms = 10, rate = 48000);
    set_target(*f32, 1);
    for 1..479 {
        tick(*d64);
        tick(*f32);
    }
    expect_near(tick(*d64), 1 - exp(cast(float64) -1), 1.0e-12);
    expect_near(tick(*f32), 1 - exp(cast(float64) -1), 1.0e-5);
    // Two time constants: 1 - 1/e^2. From a nonzero start, the same fraction of the distance.
    for 1..480 tick(*d64);
    expect_near(d64.current, 1 - exp(cast(float64) -2), 1.0e-12);
    reset(*d64, 3);
    set_target(*d64, -1);
    for 1..480 tick(*d64);
    expect_near(d64.current, 3 - 4 * (1 - exp(cast(float64) -1)), 1.0e-12);
} @test

exponential_smoother_lands_exactly :: (t: *Test) {
    // In float32 the remaining distance would stall a few ulps short; the smoother lands instead.
    s: Smoother;
    init(*s, time_ms = 1, rate = 48000, value = 0.1);
    set_target(*s, 0.7);
    for 1..20000 tick(*s);
    expect_equal(s.current, cast(float32) 0.7);
    expect(!is_smoothing(s));
} @test

linear_smoother_ramps_in_whole_samples :: (t: *Test) {
    s: Smoother(float64);
    init(*s, time_ms = 2, rate = 10000, mode = .LINEAR, value = 1); // 20 samples
    set_target(*s, 3);
    for 1..19 {
        expect_near(tick(*s), 1 + 2 * it / cast(float64) 20, 1.0e-12);
        expect(is_smoothing(s));
    }
    expect_equal(tick(*s), 3.0);
    expect(!is_smoothing(s));
    expect_equal(tick(*s), 3.0);
    // Retargeting mid-ramp starts a new full-length ramp from where it is, at the very next sample.
    set_target(*s, 5);
    for 1..10 tick(*s);
    expect_near(s.current, 4, 1.0e-12);
    set_target(*s, 0);
    expect_near(tick(*s), 4 - 4 / cast(float64) 20, 1.0e-12);
    for 1..19 tick(*s);
    expect_equal(s.current, 0.0);
} @test

smoother_changes_are_sample_accurate :: (t: *Test) {
    // A target set between samples k-1 and k moves sample k and nothing before it.
    buffer: [64] float64;
    s: Smoother(float64);
    init(*s, time_ms = 1, rate = 48000);
    for i: 0..63 {
        if i == 40 set_target(*s, 1);
        buffer[i] = tick(*s);
    }
    for 0..39 expect_equal(buffer[it], 0.0);
    assert_that(buffer[40], greater_than(0));
    expect_near(buffer[40], 1 - exp(-1 / cast(float64) 48), 1.0e-15);
} @test

smoother_zero_value_jumps :: (t: *Test) {
    s: Smoother;
    set_target(*s, 0.25);
    expect_equal(tick(*s), cast(float32) 0.25);
    linear: Smoother;
    init(*linear, time_ms = 0, rate = 48000, mode = .LINEAR);
    set_target(*linear, 2);
    expect_equal(tick(*linear), cast(float32) 2);
} @test

smoother_fills_and_applies_blocks :: (t: *Test) {
    a, b: Smoother(float64);
    init(*a, time_ms = 1, rate = 8000, mode = .LINEAR); // 8 samples
    init(*b, time_ms = 1, rate = 8000, mode = .LINEAR);
    set_target(*a, 1);
    set_target(*b, 1);
    ramp: [12] float64;
    process(*a, ramp);
    gain: [12] float64;
    for *gain it.* = 2;
    apply(*b, gain);
    for ramp {
        expect_near(it, min(cast(float64) 1, (it_index + 1) / cast(float64) 8), 1.0e-15);
        expect_near(gain[it_index], 2 * it, 1.0e-15);
    }
    // When settled, apply multiplies by the constant.
    apply(*b, gain);
    for gain expect_near(it, 2 * ramp[it_index], 1.0e-15);
} @test

// A plugin sets the target every block with its parameter's value. That mustn't restart the ramp, which would then
// only ever cover a fraction of what's left, and never arrive. It lands on sample 960 of a 20 ms ramp at 48 kHz.
smoother_set_to_the_same_target_keeps_its_ramp :: (t: *Test) {
    s: Smoother;
    init(*s, time_ms = 20, rate = 48000, mode = .LINEAR);
    arrived := -1;
    for n: 0..4799 {
        if n % 64 == 0 set_target(*s, 1);
        if tick(*s) == 1 && arrived < 0 arrived = n + 1;
    }
    expect_equal(arrived, 960);
    // The ramp is straight: halfway at 480, as if set once.
    reset(*s, 0);
    set_target(*s, 1);
    value: float;
    for 1..480 {
        set_target(*s, 1);
        value = tick(*s);
    }
    if !assert_that(abs(value - 0.5), less_than(1.0e-4)) print("% at 480 samples\n", value);
    // A different target does start a new ramp of the same length, from where it is.
    set_target(*s, 0);
    for 1..959 value = tick(*s);
    assert_that(value, greater_than(0)); expect(is_smoothing(s));
    expect_equal(tick(*s), cast(float) 0);
    expect(!is_smoothing(s));
} @test
