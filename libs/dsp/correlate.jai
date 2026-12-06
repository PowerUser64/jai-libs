// Cross-correlation, and finding how far one signal lags another.

// The cross-correlation c[k] = sum_n a[n + k] b[n] for real `a` and `b`, as `scipy.signal.correlate(a, b, mode)`. In
// `FULL` mode, point i is the lag i - (b.count - 1); [correlation_lags] lists the lags of any mode. Uses an FFT when
// both inputs are longer than 64 points, direct sums otherwise. Allocates the result from `context.allocator`.
cross_correlate :: (a: [] $T, b: [] T, mode := Dsp_Convolve_Mode.FULL) -> [] T #modify {
    return T == float32 || T == float64, "dsp.cross_correlate: the inputs must be float32 or float64";
} {
    reversed := NewArray(b.count, T, false);
    defer array_free(reversed);
    for b reversed[b.count - 1 - it_index] = it;
    if a.count > 64 && b.count > 64 return convolve_fft(a, reversed, mode);
    return convolve_direct(a, reversed, mode);
}

// The lag of each point of `cross_correlate(a, b, mode)` for inputs of `na` and `nb` points. The same as
// `scipy.signal.correlation_lags` except in `SAME` mode with an even `nb`, where SciPy's lags are one off from what
// its own `correlate` returns and these follow `correlate`. Allocates the result from `context.allocator`.
correlation_lags :: (na: int, nb: int, mode := Dsp_Convolve_Mode.FULL) -> [] int {
    count := convolution_length(na, nb, mode);
    first := -(nb - 1);
    if mode == .SAME first += (na + nb - 1 - count) / 2;
    if mode == .VALID first = ifx na >= nb then 0 else na - nb;
    result := NewArray(count, int, false);
    for *result it.* = first + it_index;
    return result;
}

// How many samples `delayed` lags `reference`: the d with `delayed[n] ≈ reference[n - d]`, negative if it leads, found
// at the peak of their cross-correlation. `max_lag`, if not negative, limits the search to -max_lag..max_lag.
// `refined` adds a parabola's fit through the peak and its neighbours, for a lag between samples; `peak` is the
// correlation there. Allocates only temporary working space, from `context.allocator`.
//
// ```jai
// #import "Math";
// reference := float64.[0, 1, 3, 1, 0, 0, 0, 0];
// delayed := float64.[0, 0, 0, 1, 3, 1, 0, 0];
// lag := find_lag(reference, delayed);
// assert(lag == 2);
// ```
find_lag :: (reference: [] $T, delayed: [] T, max_lag := -1) -> lag: int, refined: float64, peak: T #modify {
    return T == float32 || T == float64, "dsp.find_lag: the inputs must be float32 or float64";
} {
    if reference.count == 0 || delayed.count == 0 return 0, 0, 0;
    c := cross_correlate(delayed, reference);
    defer array_free(c);
    zero := reference.count - 1; // the index of lag 0
    best := -1;
    for c {
        lag := it_index - zero;
        if max_lag >= 0 && (lag > max_lag || lag < -max_lag) continue;
        if best < 0 || it > c[best] best = it_index;
    }
    if best < 0 return 0, 0, 0;
    refined := cast(float64) (best - zero);
    if best > 0 && best < c.count - 1 {
        y0 := cast(float64) c[best - 1];
        y1 := cast(float64) c[best];
        y2 := cast(float64) c[best + 1];
        d := y0 - 2 * y1 + y2;
        if d < 0 refined += 0.5 * (y0 - y2) / d;
    }
    return best - zero, refined, c[best];
}
