// Loaded by the integration test and the demo, to tell whose speech, and which words, a recording holds.
//
// How alike the RMS of each equal part of `samples`, taken as `length` long, is to `expected`: the cosine between them, so
// overall gain doesn't matter. Near 1 for the same sound, and 0 for silence.
loudness_match :: (samples: [] float32, length: int, expected: [] float64) -> float64 {
    dot, got, want: float64;
    for part, i: expected {
        first := length * i / expected.count;
        after := length * (i + 1) / expected.count;
        sum: float64;
        for first..after - 1 if it < samples.count sum += samples[it] * samples[it];
        rms := sqrt(sum / (after - first));
        dot += rms * part;
        got += rms * rms;
        want += part * part;
    }
    return ifx got then dot / sqrt(got * want) else 0;
}
