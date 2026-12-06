#import "Basic";
#import "Extensions/Testing";
#import "dsp";

version_is_the_constant :: (t: *Test) {
    expect_equal(dsp_version(), DSP_VERSION);
} @test
