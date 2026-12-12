// Helpers for the synthesis tests: a plain O(N²) DFT, independent of the library's FFT, and spectra built on it.
#import "Basic";
#import "testkit";
#import "Math";

// |X[k]|² for k in 0..bins-1 of the DFT of `x`, X[k] = Σ x[n] e^(-2πikn/N). In temporary storage.
dft_power :: (x: [] float64, bins: int) -> [] float64 {
    n := x.count;
    cosines := NewArray(n, float64,, temp);
    sines := NewArray(n, float64,, temp);
    for i: 0..n - 1 {
        cosines[i] = cos(TAU64 * i / n);
        sines[i] = sin(TAU64 * i / n);
    }
    power := NewArray(bins, float64,, temp);
    for k: 0..bins - 1 {
        re, im: float64;
        index := 0;
        for i: 0..n - 1 {
            re += x[i] * cosines[index];
            im -= x[i] * sines[index];
            index += k;
            if index >= n index -= n;
        }
        power[k] = re * re + im * im;
    }
    return power;
}

// The mean power spectrum of `segments` consecutive Hann-windowed pieces of `size` samples of `x`, bins 0..bins-1.
// In temporary storage.
averaged_power :: (x: [] float64, size: int, segments: int, bins: int) -> [] float64 {
    assert(x.count >= size * segments);
    sum := NewArray(bins, float64,, temp);
    piece := NewArray(size, float64,, temp);
    for s: 0..segments - 1 {
        for i: 0..size - 1 piece[i] = x[s * size + i] * (0.5 - 0.5 * cos(TAU64 * i / size));
        p := dft_power(piece, bins);
        for p sum[it_index] += it / segments;
    }
    return sum;
}

// The slope in dB per octave of a power spectrum, from the mean power in octave bands [first, 2 first), [2 first,
// 4 first), ..., for `octaves` bands, fitted by least squares; and the furthest any band is from that line, in dB.
octave_slope_db :: (power: [] float64, first: int, octaves: int) -> slope: float64, worst_residual: float64 {
    xs, ys: [..] float64;
    xs.allocator = temp;
    ys.allocator = temp;
    low := first;
    for o: 0..octaves - 1 {
        mean: float64;
        for k: low..2 * low - 1 mean += power[k];
        mean /= low;
        array_add(*xs, cast(float64) o);
        array_add(*ys, 10 * log(mean) / log(10.0));
        low *= 2;
    }
    mx, my: float64;
    for xs {
        mx += it;
        my += ys[it_index];
    }
    mx /= xs.count;
    my /= xs.count;
    num, den: float64;
    for xs {
        num += (it - mx) * (ys[it_index] - my);
        den += (it - mx) * (it - mx);
    }
    slope := num / den;
    worst: float64;
    for xs worst = max_or_nan(worst, abs(ys[it_index] - (my + slope * (it - mx))));
    return slope, worst;
}

// Copies any float slice into float64, in temporary storage.
to_float64 :: (x: [] $T) -> [] float64 {
    out := NewArray(x.count, float64,, temp);
    for x out[it_index] = cast(float64) it;
    return out;
}

decibels :: (power_ratio: float64) -> float64 {
    return 10 * log(power_ratio) / log(10.0);
}
