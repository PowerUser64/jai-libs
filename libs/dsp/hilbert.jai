// The Hilbert transform and the analytic signal, as `scipy.signal.hilbert` computes them: by FFT, zeroing the
// negative frequencies.
//
// The analytic signal x + i H(x) has the signal's envelope as its magnitude and its instantaneous phase as its
// argument. The transform treats the input as one period of a periodic signal, so a signal that doesn't fit a whole
// number of cycles shows ripples near its ends; taper or pad it first.

// The analytic signal of `x` into `out`, both `plan.n` points, using a complex plan of that size. Allocates nothing.
analytic_signal :: (plan: *Fft_Plan($T), x: [] T, out: [] Dsp_Complex(T)) {
    n := plan.n;
    assert(n > 0, "dsp.analytic_signal: the plan isn't made; use make_fft_plan");
    assert(x.count == n && out.count == n, "dsp.analytic_signal: the plan is for % points, but x has % and out %", n, x.count, out.count);
    for i: 0..n - 1 out[i] = .{ x[i], 0 };
    fft_forward(plan, out);
    // Keep DC (and Nyquist for even n), double the positive frequencies, zero the negative ones.
    half := (n + 1) / 2;
    for k: 1..half - 1 out[k] = out[k] * cast(T) 2;
    first_negative := ifx n % 2 == 0 then n / 2 + 1 else half;
    for k: first_negative..n - 1 out[k] = .{};
    fft_inverse(plan, out);
}

// The analytic signal of `x`, as `scipy.signal.hilbert(x)`. Allocates the result from `context.allocator`.
analytic_signal :: (x: [] $T) -> [] Dsp_Complex(T) #modify {
    return T == float32 || T == float64, "dsp.analytic_signal: x must be float32 or float64";
} {
    out := NewArray(x.count, Dsp_Complex(T), false);
    if x.count == 0 return out;
    plan := make_fft_plan(T, x.count);
    defer close(*plan);
    analytic_signal(*plan, x, out);
    return out;
}

// The Hilbert transform of `x`: the imaginary part of its analytic signal, each frequency shifted by -90°. Allocates
// the result from `context.allocator`.
//
// ```jai
// #import "Math";
// n := 64;
// x := NewArray(n, float64);
// defer array_free(x);
// for *x it.* = cos(TAU64 * 4 * it_index / n);
// h := hilbert_transform(x);
// defer array_free(h);
// for h assert(abs(it - sin(TAU64 * 4 * it_index / n)) < 1.0e-12); // the Hilbert transform of cos is sin
// ```
hilbert_transform :: (x: [] $T) -> [] T #modify {
    return T == float32 || T == float64, "dsp.hilbert_transform: x must be float32 or float64";
} {
    z := analytic_signal(x);
    defer array_free(z);
    out := NewArray(x.count, T, false);
    for z out[it_index] = it.im;
    return out;
}

// The envelope of `x`: the magnitude of its analytic signal. Allocates the result from `context.allocator`.
hilbert_envelope :: (x: [] $T) -> [] T #modify {
    return T == float32 || T == float64, "dsp.hilbert_envelope: x must be float32 or float64";
} {
    z := analytic_signal(x);
    defer array_free(z);
    out := NewArray(x.count, T, false);
    for z out[it_index] = abs(it);
    return out;
}
