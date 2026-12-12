// SPDX-License-Identifier: GPL-2.0-or-later
// Checks the port against Audacity's C++, using values tools/make_golden.jai recorded from it.
//
// The hash is bit-exact. It's from the C++ built with the port's own sin, cos, atan2 and exp2, as C libraries round those
// differently and upstream's output changes with them. This port shows no difference at all against that build, across
// every case, so any difference here is a real change.
//
// The RMS is from the unmodified C++. The largest difference measured is 0.143%, in the formant path, with the others
// under 0.00004%. These come from the C library's rounding: see "Agreement with Audacity" in README.md.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "staffpad-timestretch";

RMS_TOLERANCE :: 0.002;

matches_the_reference_for_every_case :: (t: *Test) {
    expect_equal(CASES.count, GOLDEN.count);
    for c, index: CASES {
        auto_release_temp();
        input, channels := make_signal(c.signal, c.frames, c.rate,, temp);
        output := run_case(c, input, channels,, temp);
        golden := GOLDEN[index];
        name := case_name(c);
        expect_equal(output.count, golden.samples, name);
        expect_equal(hash_samples(output), golden.hash, name);
        actual := rms(output);
        limit := golden.stock_rms * RMS_TOLERANCE + 1.0e-12;
        if !assert_that(abs(actual - golden.stock_rms), at_most(limit)) print("% RMS %, reference %\n", name, actual, golden.stock_rms);
    }
} @test

// From oracle latency 4096 2.0 and the like: getLatencySamples then getLatencySamplesForStretchRatio.
latency_matches_the_reference :: (t: *Test) {
    LATENCIES :: struct {
        fft_size: int;
        stretch: float32;
        samples: int;
        for_ratio: int;
    } .[
.{ 4096, 2.0, 3075, 5125 },
.{ 4096, 0.5, 3075, 2562 },
.{ 2048, 1.0, 1539, 1539 },
.{ 8192, 1.5, 6147, 8195 },
];
    for LATENCIES {
        s: Time_And_Pitch;
        ok, error := init(*s, it.fft_size);
        expect(ok, error);
        defer deinit(*s);
        expect_equal(latency_samples(*s), it.samples);
        expect_equal(latency_samples_for_stretch_ratio(*s, it.stretch), it.for_ratio);
    }
} @test
