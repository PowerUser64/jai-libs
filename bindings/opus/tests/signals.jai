// Shared by the test files: generated signals and measurements on them. Nothing here reads committed media.
#import "opus";
#import "Basic";
#import "Math";

// `seconds` of a sine at `hz` and `amplitude`, `channels` copies interleaved.
sine :: (hz: float64, amplitude: float64, sample_rate: int, samples: int, channels := 1) -> [] float32 {
    out := NewArray(samples * channels, float32);
    for i: 0..samples - 1 {
        v := cast(float32) (amplitude * sin(TAU64 * hz * i / sample_rate));
        for c: 0..channels - 1 out[i * channels + c] = v;
    }
    return out;
}

// Reproducible white noise, uniform in -amplitude..amplitude.
noise :: (amplitude: float64, samples: int, seed: u64 = 12345) -> [] float32 {
    out := NewArray(samples, float32);
    state := seed;
    for * out {
        state = state * 6364136223846793005 + 1442695040888963407;
        it.* = cast(float32) (amplitude * ((cast(float64) (state >> 11) / cast(float64) (1 << 53)) * 2 - 1));
    }
    return out;
}

// One channel of interleaved samples.
channel :: (x: [] float32, channels: int, c: int) -> [] float32 {
    out := NewArray(x.count / channels, float32);
    for * out it.* = x[it_index * channels + c];
    return out;
}

// The amplitude of the component of `x` at `hz`, by correlation with a sine and a cosine over a whole number of
// periods' worth of samples.
amplitude_at :: (x: [] float32, hz: float64, sample_rate: int) -> float64 {
    re, im: float64;
    for x {
        phase := TAU64 * hz * it_index / sample_rate;
        re += it * cos(phase);
        im += it * sin(phase);
    }
    return 2 * sqrt(re * re + im * im) / x.count;
}

// The frequency of a sine, from the time between its first and last upward zero crossings, interpolated.
zero_crossing_frequency :: (x: [] float32, sample_rate: int) -> float64 {
    first, last: float64 = -1, -1;
    crossings := 0;
    for 1..x.count - 1 {
        if x[it - 1] < 0 && x[it] >= 0 {
            t := (it - 1) + x[it - 1] / (x[it - 1] - x[it]);
            if first < 0 first = t;
            last = t;
            crossings += 1;
        }
    }
    if crossings < 2 return 0;
    return (crossings - 1) * sample_rate / (last - first);
}

rms :: (x: [] float32) -> float64 {
    sum: float64;
    for x sum += it * it;
    return sqrt(sum / max(x.count, 1));
}

// Signal-to-noise ratio in dB of `got` against `want`, sample for sample.
snr_db :: (want: [] float32, got: [] float32) -> float64 {
    signal, error: float64;
    for 0..min(want.count, got.count) - 1 {
        signal += want[it] * want[it];
        d := got[it] - want[it];
        error += d * d;
    }
    return 10 * log(signal / max(error, 1.0e-30)) / log(10.0);
}

// The lag, 0 to `max_lag`, at which `got` best matches `want`, by normalized cross-correlation.
best_lag :: (want: [] float32, got: [] float32, max_lag: int) -> int {
    best := -1;
    best_score: float64 = -1;
    n := min(want.count, got.count - max_lag);
    for lag: 0..max_lag {
        dot, energy: float64;
        for 0..n - 1 {
            dot += want[it] * got[it + lag];
            energy += got[it + lag] * got[it + lag];
        }
        score := dot / sqrt(max(energy, 1.0e-30));
        if score > best_score { best_score = score; best = lag; }
    }
    return best;
}

// Encodes `pcm` frame by frame and decodes it again, returning all the packets and the decoded samples.
round_trip :: (e: *Opus_Encoder, d: *Opus_Decoder, pcm: [] float32, frame: int) -> packets: [..] [] u8, decoded: [..] float32 {
    packets: [..] [] u8;
    decoded: [..] float32;
    step := frame * e.channels;
    out := NewArray(5760 * d.channels, float32,, temp);
    i := 0;
    while i + step <= pcm.count {
        packet, error := encode(e, array_view(pcm, i, step));
        assert(!error.kind, "%", error_text(error));
        array_add(*packets, packet);
        n, decode_error := decode(d, packet, out);
        assert(!decode_error.kind, "%", error_text(decode_error));
        array_add(*decoded, ..array_view(out, 0, n * d.channels));
        i += step;
    }
    return packets, decoded;
}

free_all :: (packets: *[..] [] u8) {
    for packets.* array_free(it);
    array_free(packets.*);
}

db :: (x: float64) -> float64 { return 20 * log(x) / log(10.0); }
