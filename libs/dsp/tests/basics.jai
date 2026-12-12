#import "Basic";
#import "Extensions/Testing";
#import "dsp";

version_is_the_constant :: (t: *Test) {
    expect_equal(dsp_version(), DSP_VERSION);
} @test

// The name that programs written for Jacket use, and the one that works on both compilers, are the same type.
the_older_name_of_complex_still_works :: (t: *Test) {
    #if #exists(BUILD_OS) {
        real_part :: (z: Complex($T)) -> T { return z.re; }
        z: Complex(float32) = .{ 1, 2 };
        same: Dsp_Complex(float32) = z;
        expect_equal(real_part(same), cast(float32) 1);
        expect_equal(3 - z, Dsp_Complex(float32).{ 2, -2 });
        expect_equal(z - z, Dsp_Complex(float32).{ 0, 0 });
    }
} @test
