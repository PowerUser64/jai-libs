// Measurements of audio signals, for tests: level, frequency, delay, noise and bad values. Each is computed directly
// from its definition, in float64, with no FFT and nothing from `libs/dsp`, so tests of dsp can use them as an
// independent oracle. They are written for clarity, not speed: costs are given where they matter.
//
// Signals are slices of any number type, one channel; take a channel out of interleaved audio with
// [signal_channel] first.
//
// A NaN in a signal makes every measurement of it a NaN, so that no check of one passes: level, frequency, amplitude, signal-to-noise ratio, and a delay's `fractional` and
// `correlation`.
//
// An infinity in a signal makes its level infinite, and its frequency, amplitude and delay a NaN. The signal-to-noise ratio is -infinity or a NaN.
//
// The level, offset and signal-to-noise ratio of no samples is a NaN too, so that a check of nothing doesn't pass.

// `count` samples of `amplitude * sin(2 pi frequency n / rate + phase)`, from `context.allocator`.
//
// ```jai
// #import "Math";
// tone := signal_sine(48, 1000, 48000, amplitude = 0.5);
// defer array_free(tone);
// assert(tone.count == 48 && abs(tone[12] - 0.5) < 1.0e-7);
// ```
signal_sine :: (count: s64, frequency: float64, rate: float64, amplitude: float64 = 1, phase: float64 = 0, $T: Type = float32) -> [] T {
    result := NewArray(count, T);
    for *result it.* = cast(T) (amplitude * sin(TAU64 * frequency * cast(float64) it_index / rate + phase));
    return result;
}

// Channel `channel` of interleaved audio with `channels` channels, as float64, from `context.allocator`.
//
// ```jai
// #import "Math";
// left := signal_channel(float32.[1, 2, 3, 4], 2, 0);
// defer array_free(left);
// assert(left.count == 2 && left[1] == 3);
// ```
signal_channel :: (interleaved: [] $T, channels: s64, channel: s64) -> [] float64 {
    assert(channels > 0 && channel >= 0 && channel < channels);
    result := NewArray(interleaved.count / channels, float64);
    for *result it.* = cast(float64) interleaved[it_index * channels + channel];
    return result;
}

// The root mean square of `x`, or a NaN for no samples.
//
// ```jai
// #import "Math";
// assert(abs(signal_rms(float64.[1, -1, 1, -1]) - 1) < 1.0e-12);
// ```
signal_rms :: (x: [] $T) -> float64 {
    sum: float64;
    if !x.count return sum / sum;
    for x sum += cast(float64) it * cast(float64) it;
    if is_nan(sum) return sum;      // before sqrt: it isn't known what that gives for a NaN on the official compiler
    return sqrt(sum / cast(float64) x.count);
} @UseResult

// The largest absolute value in `x`, or a NaN for no samples.
signal_peak :: (x: [] $T) -> float64 {
    peak: float64;
    if !x.count return peak / peak;
    for x {
        v := abs(cast(float64) it);
        if is_nan(v) return v;
        if v > peak peak = v;
    }
    return peak;
} @UseResult

// The mean of `x`: its DC offset. A NaN for no samples.
signal_dc_offset :: (x: [] $T) -> float64 {
    sum: float64;
    if !x.count return sum / sum;
    for x sum += cast(float64) it;
    return sum / cast(float64) x.count;
} @UseResult

// An amplitude ratio in decibels, `20 log10(ratio)`: -infinity for 0.
//
// ```jai
// #import "Math";
// assert(abs(level_db(0.5) - -6.0205999) < 1.0e-6);
// ```
level_db :: (ratio: float64) -> float64 {
    if is_nan(ratio) return ratio;
    if ratio <= 0 return -FLOAT64_INFINITY;
    return 20 * log(ratio) / LOG_10;
} @UseResult

// [signal_rms] in dB relative to 1 (dBFS for floats in [-1, 1]); a full-scale sine is about -3.01.
signal_rms_db :: (x: [] $T) -> float64 { return level_db(signal_rms(x)); } @UseResult

// [signal_peak] in dB relative to 1.
signal_peak_db :: (x: [] $T) -> float64 { return level_db(signal_peak(x)); } @UseResult

// The frequency, in Hz, of the strongest sinusoid in `x` between `low` and `high` Hz (`high` < 0 means half of
// `rate`), and its amplitude. The mean is removed and a Hann window applied; every DFT bin in the range is evaluated
// directly (Goertzel), and the strongest one is then refined to the peak of the windowed spectrum by golden-section
// search, which for a steady tone gives the frequency to far better than a bin: measured, under 0.01 Hz
// with more than 20 periods in the samples looked at, and as many below half of `rate`. With fewer it gets worse: up to
// a 400th of a bin with 3 to 5 periods, and a whole bin with less than one. Returns 0, 0 for fewer than 4
// samples, an empty range, and silence or a constant.
//
// Check the amplitude too: without a tone in the range, the frequency is that of whatever is strongest there, such as
// the rest of a tone outside it.
//
// Cost: samples times bins. Longer signals use their middle `max_samples` samples (8192 by default: bins of about
// 6 Hz at 48 kHz, before refining).
//
// ```jai
// #import "Math";
// tone := signal_sine(4096, 1234.5, 48000, amplitude = 0.25);
// defer array_free(tone);
// frequency, amplitude := signal_dominant_frequency(tone, 48000);
// assert(abs(frequency - 1234.5) < 0.01 && abs(amplitude - 0.25) < 0.001);
// ```
signal_dominant_frequency :: (x: [] $T, rate: float64, low: float64 = 0, high: float64 = -1, max_samples := 8192) -> frequency: float64, amplitude: float64 {
    for x { v := cast(float64) it; if is_nan(v) || is_infinite(v) { nan := v - v; return nan, nan; } }
    samples := x;
    if samples.count > max_samples {
        samples.data += (samples.count - max_samples) / 2;
        samples.count = max_samples;
    }

    n := samples.count;
    if n < 4 return 0, 0;

    mean := signal_dc_offset(samples);
    if is_nan(mean) || is_infinite(mean) { nan := mean - mean; return nan, nan; }
    // In parts of the largest distance from the mean, so that no power is too large or too small for a float64.
    largest, scale: float64;
    for samples {
        v := cast(float64) it;
        if abs(v) > largest largest = abs(v);
        if abs(v - mean) > scale scale = abs(v - mean);
    }
    if is_infinite(scale) { nan := scale - scale; return nan, nan; }
    // What's left of a constant is the mean's own rounding.
    if scale <= 1.0e-12 * largest return 0, 0; // no NaN: looked for above, in the samples and the mean

    y := NewArray(n, float64,, temp);
    window_sum: float64;
    for i: 0..n - 1 {
        w := 0.5 - 0.5 * cos(TAU64 * cast(float64) i / cast(float64) n);
        y[i] = (cast(float64) samples[i] - mean) / scale * w;
        window_sum += w;
    }

    top := ifx high < 0 then rate / 2 else min(high, rate / 2);
    first_bin := max(1, cast(s64) ceil(low * cast(float64) n / rate));
    last_bin := min(n / 2, cast(s64) floor(top * cast(float64) n / rate));
    if first_bin > last_bin return 0, 0;

    best_bin := first_bin;
    best_power: float64 = -1;
    for k: first_bin..last_bin {
        power := goertzel_power(y, TAU64 * cast(float64) k / cast(float64) n);
        if power > best_power {
            best_power = power;
            best_bin = k;
        }
    }

    // The peak of the main lobe lies within half a bin of the strongest bin; search a bin either side.
    a := max(cast(float64) best_bin - 1, cast(float64) first_bin - 0.5);
    b := min(cast(float64) best_bin + 1, cast(float64) last_bin + 0.5);
    RATIO :: 0.6180339887498949;
    c := b - RATIO * (b - a);
    d := a + RATIO * (b - a);
    pc := goertzel_power(y, TAU64 * c / cast(float64) n);
    pd := goertzel_power(y, TAU64 * d / cast(float64) n);
    for 1..80 {
        if pc > pd {
            b = d; d = c; pd = pc;
            c = b - RATIO * (b - a);
            pc = goertzel_power(y, TAU64 * c / cast(float64) n);
        } else {
            a = c; c = d; pc = pd;
            d = a + RATIO * (b - a);
            pd = goertzel_power(y, TAU64 * d / cast(float64) n);
        }
    }

    bin := (a + b) / 2;
    power := goertzel_power(y, TAU64 * bin / cast(float64) n);
    return bin * rate / cast(float64) n, 2 * sqrt(power) / window_sum * scale;
}

// The frequency, in Hz, from the upward zero crossings of `x`, each placed by linear interpolation between the two
// samples around it: (crossings - 1) periods over the time from the first crossing to the last. Knows nothing of the
// frequency expected; good for a clean tone, misled by noise or harmonics that add crossings. 0 with fewer than two
// crossings.
//
// ```jai
// #import "Math";
// tone := signal_sine(48000, 440, 48000, phase = 0.3);
// defer array_free(tone);
// assert(abs(signal_zero_crossing_frequency(tone, 48000) - 440) < 0.01);
// ```
signal_zero_crossing_frequency :: (x: [] $T, rate: float64) -> float64 {
    first, last: float64 = -1, -1;
    crossings := 0;
    for x { v := cast(float64) it; if is_nan(v) || is_infinite(v) return v - v; }
    for n: 1..x.count - 1 {
        a := cast(float64) x[n - 1];
        b := cast(float64) x[n];
        if a < 0 && b >= 0 {
            at := cast(float64) (n - 1) + a / (a - b);
            if first < 0 first = at;
            last = at;
            crossings += 1;
        }
    }
    if crossings < 2 return 0;
    return cast(float64) (crossings - 1) * rate / (last - first);
} @UseResult

// How far `delayed` lags behind `reference`, found by cross-correlation: `samples` is the lag L in
// [-max_lag, max_lag] that maximizes the sum of reference[n] * delayed[n + L], so `delayed[n]` is about
// `reference[n - samples]` and a positive value means `delayed` comes later. `fractional` refines it by a parabola
// through the correlation either side, and `correlation` is the peak normalized by both signals' whole energy: near
// 1 for a pure delay, lower when the signals differ or the overlap is short.
Testkit_Delay :: struct {
    samples: s64;
    fractional: float64;
    correlation: float64;
}

// See [Testkit_Delay]. Cost: samples times (2 max_lag + 1). A silent signal gives a correlation of 0, and then the lag
// means nothing. So check the correlation too.
//
// ```jai
// #import "Math";
// a := float64.[0, 0, 1, 0.5, -0.25, 0, 0, 0, 0, 0];
// b := float64.[0, 0, 0, 0, 0, 1, 0.5, -0.25, 0, 0];
// d := signal_delay(a, b, 5);
// assert(d.samples == 3 && abs(d.correlation - 1) < 1.0e-12);
// ```
signal_delay :: (reference: [] $T, delayed: [] $U, max_lag: s64) -> Testkit_Delay {
    energy_a, energy_b: float64;
    for reference energy_a += cast(float64) it * cast(float64) it;
    for delayed energy_b += cast(float64) it * cast(float64) it;
    energy := energy_a * energy_b;

    best: Testkit_Delay;
    if is_nan(energy) || is_infinite(energy) { nan := energy - energy; best.fractional = nan; best.correlation = nan; return best; }
    scale := sqrt(energy);
    best_sum: float64 = -FLOAT64_INFINITY;
    for lag: -max_lag..max_lag {
        sum := correlation_at(reference, delayed, lag);
        if sum > best_sum {
            best_sum = sum;
            best.samples = lag;
        }
    }

    best.fractional = cast(float64) best.samples;
    if best.samples > -max_lag && best.samples < max_lag {
        before := correlation_at(reference, delayed, best.samples - 1);
        after := correlation_at(reference, delayed, best.samples + 1);
        curve := before - 2 * best_sum + after;
        if curve < 0 best.fractional += 0.5 * (before - after) / curve;
    }

    best.correlation = ifx scale > 0 then best_sum / scale else 0;
    return best;
}

// The signal-to-noise ratio of `got` against `reference`, in dB: the reference's energy over the energy of their
// difference. +infinity when they are equal, and a NaN when there are no samples, or the energy is too large for a
// float64. The two must be the same length.
//
// ```jai
// #import "Math";
// assert(abs(signal_snr_db(float64.[1.1, -1], float64.[1, -1]) - 23.0103) < 1.0e-4);
// ```
signal_snr_db :: (got: [] $T, reference: [] $U) -> float64 {
    assert(got.count == reference.count, "signal_snr_db: got % samples and a reference of %", got.count, reference.count);
    signal, noise: float64;
    if !reference.count return noise / noise;
    for reference {
        r := cast(float64) it;
        d := cast(float64) got[it_index] - r;
        signal += r * r;
        noise += d * d;
    }
    if is_nan(noise) return noise;
    if noise == 0 return FLOAT64_INFINITY; // no NaN: looked for above
    if is_infinite(signal) return signal - signal;
    if signal == 0 return -FLOAT64_INFINITY; // no NaN: there'd be one in `noise` too
    return 10 * log(signal / noise) / LOG_10;
} @UseResult

// How many NaNs, infinities and denormals (subnormals) a float slice holds, and where the first of each is (-1 for
// none).
Testkit_Float_Census :: struct {
    nans: s64;
    infinities: s64;
    denormals: s64;
    first_nan: s64 = -1;
    first_infinity: s64 = -1;
    first_denormal: s64 = -1;
}

// Counts the NaNs, infinities and denormals in `x`, by their bits.
//
// ```jai
// #import "Math";
// c := float_census(float32.[1, FLOAT32_NAN, FLOAT32_INFINITY, cast(float32) 1.0e-40, 0]);
// assert(c.nans == 1 && c.infinities == 1 && c.denormals == 1 && c.first_denormal == 3);
// ```
float_census :: (x: [] $T) -> Testkit_Float_Census {
    #assert(T == float32 || T == float64) "float_census takes float32 or float64";
    c: Testkit_Float_Census;
    for x {
        value := it;
        #if T == float32 {
            bits := (cast(*u32) *value).*;
            exponent := (bits >> 23) & 0xff;
            mantissa := bits & 0x7f_ffff;
            all_ones :: 0xff;
        } else {
            bits := (cast(*u64) *value).*;
            exponent := (bits >> 52) & 0x7ff;
            mantissa := bits & 0xf_ffff_ffff_ffff;
            all_ones :: 0x7ff;
        }

        if exponent == all_ones {
            if mantissa {
                c.nans += 1;
                if c.first_nan < 0 c.first_nan = it_index;
            } else {
                c.infinities += 1;
                if c.first_infinity < 0 c.first_infinity = it_index;
            }
        } else if exponent == 0 && mantissa {
            c.denormals += 1;
            if c.first_denormal < 0 c.first_denormal = it_index;
        }
    }
    return c;
}

// Checks that `x` holds no NaN or infinity, reporting how many and the first of each.
//
// ```jai
// #import "Math";
// expect_all_finite(float32.[0, 1, -1]);
// ```
expect_all_finite :: (x: [] $T, message := "", loc := #caller_location) -> bool {
    c := float_census(x);
    if !c.nans && !c.infinities return true;
    text := tprint("% NaNs (first at [%]) and % infinities (first at [%]) in % samples", c.nans, c.first_nan, c.infinities, c.first_infinity, x.count);
    return expect(false, ifx message then tprint("%: %", message, text) else text, loc);
}

// Checks that `x` holds no denormals, which are slow on many CPUs and a sign that something should flush to zero. It
// says nothing of NaNs and infinities: that's [expect_all_finite].
expect_no_denormals :: (x: [] $T, message := "", loc := #caller_location) -> bool {
    c := float_census(x);
    if !c.denormals return true;
    text := tprint("% denormals in % samples, the first at [%]", c.denormals, x.count, c.first_denormal);
    return expect(false, ifx message then tprint("%: %", message, text) else text, loc);
}

#scope_module

LOG_10: float64 : 2.302585092994045684;

// The sum of reference[n] * delayed[n + lag] over the samples both have.
correlation_at :: (reference: [] $T, delayed: [] $U, lag: s64) -> float64 {
    sum: float64;
    start := max(0, -lag);
    end := min(reference.count, delayed.count - lag);
    for n: start..end - 1 sum += cast(float64) reference[n] * cast(float64) delayed[n + lag];
    return sum;
}

// |sum of y[n] e^(-i omega n)|^2, by Goertzel's recurrence; exact for any omega, not only bin centres.
goertzel_power :: (y: [] float64, omega: float64) -> float64 {
    coefficient := 2 * cos(omega);
    s1, s2: float64;
    for y {
        s := it + coefficient * s1 - s2;
        s2 = s1;
        s1 = s;
    }
    return s1 * s1 + s2 * s2 - coefficient * s1 * s2;
}
