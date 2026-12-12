// Decibels, and flush-to-zero: the flags reach the CPU, a denormal flushes inside and survives outside, and the mode
// is put back.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "dsp";

levels_decibels :: (t: *Test) {
    assert_that(abs(db_to_amplitude(-6.0206) - 0.5), less_than(1.0e-6));
    expect_equal(db_to_amplitude(0), 1.0);
    assert_that(abs(db_to_amplitude(20) - 10), less_than(1.0e-5));
    assert_that(abs(amplitude_to_db(0.5) - -6.0206), less_than(1.0e-4));
    // float64 in, float64 out, to float64's precision: 20 log10(2) = 6.020599913279624.
    d: float64 = 2;
    assert_that(abs(amplitude_to_db(d) - 6.020599913279624), less_than(1.0e-13));
    assert_that(abs(db_to_amplitude(-6.020599913279624) - 0.5), less_than(1.0e-15));
    expect(type_of(db_to_amplitude(d)) == float64);
    expect(type_of(db_to_amplitude(3)) == float32);
    g: float = -12;
    expect(type_of(db_to_amplitude(g)) == float32);
    // 0 is -infinity.
    z := amplitude_to_db(0);
    assert_that(z, less_than(-1.0e30));
} @test

levels_flush_to_zero :: (t: *Test) {
    expect(FLUSH_TO_ZERO_FLAGS != 0, "this CPU has no flush-to-zero mode here");
    before := float_mode();
    expect_equal(before & FLUSH_TO_ZERO_FLAGS, 0, "the test should start with denormals on");
    // The smallest normal float32, 2^-126, times 0.5 is a denormal unless they flush to zero.
    smallest: [1] float32 = .[1.1754944e-38];
    half: [1] float32 = .[0.5];
    inside_mode: u64;
    product_inside: float32;
    with_denormals_flushed(#code {
        inside_mode = float_mode();
        product_inside = smallest[0] * half[0];
    });
    expect_equal(inside_mode & FLUSH_TO_ZERO_FLAGS, FLUSH_TO_ZERO_FLAGS);
    expect_equal(product_inside, 0.0);
    expect_equal(float_mode(), before);
    product_outside := smallest[0] * half[0];
    if !assert_that(product_outside, greater_than(0)) print("denormals were left flushing\n");
    set_float_mode(before | FLUSH_TO_ZERO_FLAGS);
    expect_equal(float_mode() & FLUSH_TO_ZERO_FLAGS, FLUSH_TO_ZERO_FLAGS);
    set_float_mode(before);
    expect_equal(float_mode(), before);
} @test @native_only
