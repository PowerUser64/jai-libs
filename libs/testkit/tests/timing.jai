// Timing: the summary statistics on known samples, and that time_runs runs its body the number of times asked.
#import "Basic";
#import "Extensions/Testing";
#import "testkit";

summary_of_known_samples :: (t: *Test) {
    odd := summarize_timings(s64.[50, 10, 40, 20, 30]);
    expect_equal(odd, Testkit_Timing.{ runs = 5, min_ns = 10, median_ns = 30, max_ns = 50 });

    even := summarize_timings(s64.[7, 1, 3, 5]);
    expect_equal(even.median_ns, 3, "the lower median of an even count");
    expect_equal(even.min_ns, 1);
    expect_equal(even.max_ns, 7);

    samples := s64.[3, 1, 2];
    summarize_timings(samples);
    expect_equal(samples, s64.[3, 1, 2], "the samples must be left as they are");

    expect_equal(summarize_timings(s64.[]).runs, 0);
    expect_equal(ns_per_item(1000, 8), 125.0);
    expect_equal(float_census(float64.[ns_per_item(1000, 0)]).nans, 1);
} @test

Counter :: struct {
    calls: s64;
    sum: float64;
}

calls := 0;

each_run_is_timed :: (t: *Test) {
    counter: Counter;
    timing := time_runs(7, (c: *Counter) {
        c.calls += 1;
        for 1..1000 c.sum += cast(float64) it;
    }, *counter);
    expect_equal(counter.calls, 7);
    expect_equal(timing.runs, 7);
    expect(timing.min_ns >= 0 && timing.min_ns <= timing.median_ns && timing.median_ns <= timing.max_ns, tprint("%", timing));

    plain := time_runs(3, () { calls += 1; });
    expect_equal(calls, 3);
    expect_equal(plain.runs, 3);
} @test
