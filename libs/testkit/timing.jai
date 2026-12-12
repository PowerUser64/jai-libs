// Simple timing inside a test: run something N times and take the minimum and median. For a benchmark that `jacket
// bench` reports, use the stdlib's `@bench` instead; this is for a test that compares two timings itself (say, that
// a SIMD path is faster than the portable one) or logs a rough figure.

// The times of N runs, in nanoseconds.
Testkit_Timing :: struct {
    runs: s64;
    min_ns: s64;
    median_ns: s64; // the lower median for an even count
    max_ns: s64;
}

// Runs `body(data)` `runs` times, timing each run with the monotonic clock.
//
// ```jai,ignore
// Work :: struct { input: [] float32; sum: float64; }
// work: Work;
// work.input = signal_sine(1 << 16, 440, 48000);
// timing := time_runs(21, (w: *Work) { for w.input w.sum += it; }, *work);
// log(t, "% ns per sample", ns_per_item(timing.median_ns, work.input.count));
// ```
time_runs :: (runs: s64, body: (data: *$T), data: *T) -> Testkit_Timing {
    assert(runs > 0);
    samples := NewArray(runs, s64,, temp);
    for *samples {
        start := current_time_monotonic();
        body(data);
        it.* = to_nanoseconds(current_time_monotonic() - start);
    }
    return summarize_timings(samples);
}

// [time_runs] for a procedure that takes nothing.
time_runs :: (runs: s64, body: ()) -> Testkit_Timing {
    assert(runs > 0);
    samples := NewArray(runs, s64,, temp);
    for *samples {
        start := current_time_monotonic();
        body();
        it.* = to_nanoseconds(current_time_monotonic() - start);
    }
    return summarize_timings(samples);
}

// The minimum, median and maximum of `samples_ns`, which it leaves as they are.
//
// ```jai
// s := summarize_timings(s64.[50, 10, 40, 20, 30]);
// assert(s.runs == 5 && s.min_ns == 10 && s.median_ns == 30 && s.max_ns == 50);
// ```
summarize_timings :: (samples_ns: [] s64) -> Testkit_Timing {
    result: Testkit_Timing;
    result.runs = samples_ns.count;
    if !samples_ns.count return result;

    sorted := NewArray(samples_ns.count, s64,, temp);
    for samples_ns {
        // Insertion sort: N is a handful of runs.
        j := it_index;
        while j > 0 && sorted[j - 1] > it {
            sorted[j] = sorted[j - 1];
            j -= 1;
        }
        sorted[j] = it;
    }

    result.min_ns = sorted[0];
    result.median_ns = sorted[(sorted.count - 1) / 2];
    result.max_ns = sorted[sorted.count - 1];
    return result;
}

// Nanoseconds per item: `nanoseconds / items`, or a NaN for no items.
//
// ```jai
// assert(ns_per_item(1000, 8) == 125);
// ```
ns_per_item :: (nanoseconds: s64, items: s64) -> float64 {
    nothing: float64;
    if items <= 0 return nothing / nothing;
    return cast(float64) nanoseconds / cast(float64) items;
} @UseResult
