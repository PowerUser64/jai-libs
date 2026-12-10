// Window functions, as `scipy.signal.get_window` computes them.
//
// Periodic windows (the default, SciPy's `fftbins=True`) are for spectral analysis and STFTs: an n-point periodic
// window is the (n+1)-point symmetric one without its last point, so its overlapped copies sum to a constant.
// Symmetric windows are for filter design.

// A window's shape. `KAISER` takes `beta` and `TUKEY` takes `alpha` (see [fill_window]); the others take nothing.
Dsp_Window :: enum u8 {
    RECTANGULAR; // all ones (SciPy's boxcar)
    HANN; // 0.5 - 0.5 cos: first sidelobe -31 dB
    HAMMING; // 0.54 - 0.46 cos: first sidelobe -43 dB
    BLACKMAN; // three terms: -58 dB
    BLACKMAN_HARRIS; // four terms: -92 dB
    FLAT_TOP; // five terms (SciPy's flattop): amplitude error under 0.01 dB, for measuring levels
    KAISER; // I0(beta sqrt(1 - x²)) / I0(beta); beta 8.6 is close to Blackman
    TUKEY; // flat, with cosine tapers over the fraction `alpha` of its length; 0 is rectangular, 1 Hann
}

// Fills `out` with the window `kind` of `out.count` points, periodic unless `symmetric`. `beta` is the Kaiser
// window's shape and `alpha` the Tukey window's taper fraction; other windows ignore them. Allocates nothing, and works
// in `#run`. Values are computed in float64.
fill_window :: (out: [] $T, kind: Dsp_Window, symmetric := false, beta: float64 = 8.6, alpha: float64 = 0.5) #modify {
    return T == float32 || T == float64, "dsp.fill_window: the output must be float32 or float64";
} {
    n := out.count;
    if n == 0 return;
    if n == 1 {
        out[0] = 1;
        return;
    }
    // A periodic window of n points is the symmetric one of n + 1 points, cut short.
    m := ifx symmetric then n else n + 1;
    for i: 0..n - 1 out[i] = cast(T) window_value(kind, i, m, beta, alpha);
}

// A new window of `n` points: see [fill_window]. Allocates from `context.allocator`.
//
// ```jai
// w := make_window(float32, .KAISER, 51, symmetric = true, beta = 5);
// defer array_free(w);
// assert(w[25] == 1 && w[0] == w[50]);
// ```
//
// ```jai
// #import "Math";
// w := make_window(float64, .HANN, 8);
// defer array_free(w);
// assert(w[0] == 0 && w[4] == 1); // periodic, the default: the peak is at n/2
// s := make_window(float64, .HANN, 9, symmetric = true);
// defer array_free(s);
// assert(s[0] == 0 && s[8] == 0 && s[4] == 1);
// ```
make_window :: ($T: Type, kind: Dsp_Window, n: int, symmetric := false, beta: float64 = 8.6, alpha: float64 = 0.5) -> [] T #modify {
    return T == float32 || T == float64, "dsp.make_window: T must be float32 or float64";
} {
    out := NewArray(n, T, false);
    fill_window(out, kind, symmetric, beta, alpha);
    return out;
}

#scope_file

// Point i of the symmetric window of m points (m >= 2).
window_value :: (kind: Dsp_Window, i: int, m: int, beta: float64, alpha: float64) -> float64 {
    if kind == {
        case .RECTANGULAR; return 1;
        case .HANN; return cosine_sum(i, m, .[0.5, 0.5]);
        case .HAMMING; return cosine_sum(i, m, .[0.54, 0.46]);
        case .BLACKMAN; return cosine_sum(i, m, .[0.42, 0.50, 0.08]);
        case .BLACKMAN_HARRIS; return cosine_sum(i, m, .[0.35875, 0.48829, 0.14128, 0.01168]);
        case .FLAT_TOP; return cosine_sum(i, m, .[0.21557895, 0.41663158, 0.277263158, 0.083578947, 0.006947368]);
        case .KAISER;
            half := cast(float64) (m - 1) / 2;
            x := (i - half) / half;
            r := 1 - x * x;
            if r < 0 r = 0;
            return bessel_i0(beta * sqrt(r)) / bessel_i0(beta);
        case .TUKEY;
            if alpha <= 0 return 1;
            if alpha >= 1 return cosine_sum(i, m, .[0.5, 0.5]);
            // As SciPy: tapers over the first and last floor(alpha (m - 1) / 2) + 1 points.
            width := cast(int) floor(alpha * (m - 1) / 2);
            if i <= width return 0.5 * (1 + cos(PI64 * (-1 + 2 * cast(float64) i / alpha / (m - 1))));
            if i >= m - width - 1 return 0.5 * (1 + cos(PI64 * (-2 / alpha + 1 + 2 * cast(float64) i / alpha / (m - 1))));
            return 1;
    }
    return 1;
}

// sum_k a[k] cos(k x) with x from -π to π across the window: SciPy's general_cosine.
cosine_sum :: (i: int, m: int, a: [] float64) -> float64 {
    x := -PI64 + TAU64 * i / cast(float64) (m - 1);
    sum: float64 = 0;
    for a sum += it * cos(it_index * x);
    return sum;
}

#scope_module

// The modified Bessel function of the first kind, order 0, by its power series, which converges for every x and is
// accurate to rounding for the |x| < 100 Kaiser windows use.
bessel_i0 :: (x: float64) -> float64 {
    sum: float64 = 1;
    term: float64 = 1;
    q := x * x / 4;
    k := 1;
    while k < 2000 { // Far past any finite answer, so that a beta of NaN or infinity still ends
        term *= q / cast(float64) (k * k);
        sum += term;
        if term < sum * 1.0e-17 break;
        k += 1;
    }
    return sum;
}
