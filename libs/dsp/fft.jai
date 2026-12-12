// Fast Fourier transforms of any size, complex and real, in float32 or float64.
//
// A plan holds the twiddle factors and scratch space for one size, so a transform allocates nothing (see
// [Fft_Plan]).
//
// Sizes made of the factors 2, 3, 5 and small primes up to 31 run as a mixed-radix Stockham FFT (radix 4, 2, 3, 5 and
// a general odd radix); any other size uses Bluestein's algorithm through a larger such FFT, so every size from 1 up
// works, in O(n log n). [fft_good_size] gives the next size with only the factors 2, 3 and 5, the fastest ones.
//
// Conventions are NumPy's: the forward transform is `X[k] = sum x[j] e^(-2πi jk/n)`, unscaled unless `norm` says
// otherwise ([Fft_Norm]); a real transform of n samples gives the n/2 + 1 bins from DC to Nyquist (`numpy.fft.rfft`).
//
// A plan isn't for two threads at once (it has scratch space); make one per thread. Plans can be made in `#run`.

// Which direction is scaled, as NumPy's `norm` argument: `BACKWARD` (the default) leaves the forward transform
// unscaled and divides the inverse by n; `ORTHO` scales both by 1/√n, so the transform is unitary; `FORWARD` divides
// the forward transform by n and leaves the inverse unscaled.
Fft_Norm :: enum u8 {
    BACKWARD;
    ORTHO;
    FORWARD;
}

// A plan for complex transforms of `n` points of `Dsp_Complex(T)`. Make it with [make_fft_plan] and release it with
// [close]. The zero value has `n == 0` and stops any transform with an assertion.
//
// ```jai
// #import "Math";
// plan := make_fft_plan(float64, 8);
// defer close(*plan);
// x: [8] Complex64;
// x[0] = .{ 1, 0 }; // an impulse...
// spectrum: [8] Complex64;
// fft_forward(*plan, x, spectrum);
// for spectrum assert(it == Complex64.{ 1, 0 }); // ...has a flat spectrum
// ```
Fft_Plan :: struct(T: Type) #modify {
    return T == float32 || T == float64, "dsp.Fft_Plan: T must be float32 or float64";
} {
    n: int;

    // Private to the module.
    stages: [MAX_FFT_STAGES] Fft_Stage;
    stage_count: int;
    twiddles: [] Dsp_Complex(T); // each stage's twiddles, then each general radix's roots of unity
    scratch: [] Dsp_Complex(T); // n points, for the Stockham ping-pong
    bluestein: *Fft_Bluestein(T); // set when n has a prime factor above MAX_GENERAL_RADIX
    allocator: Allocator;
}

// A plan for real transforms of `n` samples of `T`: forward from n reals to n/2 + 1 bins, inverse back. Make it with
// [make_real_fft_plan] and release it with [close]. The zero value stops any transform with an assertion.
Real_Fft_Plan :: struct(T: Type) #modify {
    return T == float32 || T == float64, "dsp.Real_Fft_Plan: T must be float32 or float64";
} {
    n: int;

    // Private to the module.
    half: Fft_Plan(T); // n/2 points for even n, n points for odd n
    twiddles: [] Dsp_Complex(T); // e^(-2πi k/n) for k in 0..n/4, even n only
    scratch: [] Dsp_Complex(T); // n points, odd n only
    allocator: Allocator;
}

// Makes a plan for complex transforms of `n` points, any `n` from 1. Allocates its twiddles and scratch (about 4n
// values of `Dsp_Complex(T)`, more for a Bluestein size) from `context.allocator`; release them with [close].
//
// ```jai
// plan := make_fft_plan(float32, 1000);
// defer close(*plan);
// assert(plan.n == 1000);
// ```
make_fft_plan :: ($T: Type, n: int) -> Fft_Plan(T) #modify {
    return T == float32 || T == float64, "dsp.make_fft_plan: T must be float32 or float64";
} {
    assert(n >= 1, "dsp.make_fft_plan: n must be at least 1, not %", n);
    plan: Fft_Plan(T);
    plan.n = n;
    plan.allocator = context.allocator;

    if largest_prime_factor(n) > MAX_GENERAL_RADIX {
        plan.bluestein = make_bluestein(T, n);
        return plan;
    }

    // Radix 4 first, then one 2 if left, then the odd primes in increasing order: early stages have short inner
    // loops, so the cheap butterflies go there, and later stages get strides that are multiples of 4.
    factors: [MAX_FFT_STAGES] int;
    count := 0;
    rest := n;
    while rest % 4 == 0 {
        factors[count] = 4;
        count += 1;
        rest /= 4;
    }
    if rest % 2 == 0 {
        factors[count] = 2;
        count += 1;
        rest /= 2;
    }
    prime := 3;
    while rest > 1 {
        while rest % prime == 0 {
            factors[count] = prime;
            count += 1;
            rest /= prime;
        }
        prime += 2;
    }

    // Lay out the twiddles: stage i with radix r and m = n_i / r needs (r - 1) m of them; a general radix also needs
    // its r roots of unity.
    total := 0;
    remaining := n;
    s := 1;
    for i: 0..count - 1 {
        r := factors[i];
        m := remaining / r;
        stage := *plan.stages[i];
        stage.radix = r;
        stage.m = m;
        stage.s = s;
        stage.twiddle_offset = total;
        total += (r - 1) * m;
        if r > 5 {
            stage.root_offset = total;
            total += r;
        }
        remaining = m;
        s *= r;
    }
    plan.stage_count = count;

    plan.twiddles = NewArray(total, Dsp_Complex(T), false);
    plan.scratch = NewArray(n, Dsp_Complex(T));

    for i: 0..count - 1 {
        stage := plan.stages[i];
        r := stage.radix;
        length := r * stage.m;
        for p: 0..stage.m - 1 {
            for j: 1..r - 1 {
                plan.twiddles[stage.twiddle_offset + (j - 1) * stage.m + p] = unit_root(T, p * j, length);
            }
        }
        if r > 5 {
            for k: 0..r - 1 plan.twiddles[stage.root_offset + k] = unit_root(T, k, r);
        }
    }
    return plan;
} @Opens

// Makes a plan for real transforms of `n` samples, any `n` from 1. Even sizes cost about half a complex transform of
// the same size. Allocates from `context.allocator`; release it with [close].
make_real_fft_plan :: ($T: Type, n: int) -> Real_Fft_Plan(T) #modify {
    return T == float32 || T == float64, "dsp.make_real_fft_plan: T must be float32 or float64";
} {
    assert(n >= 1, "dsp.make_real_fft_plan: n must be at least 1, not %", n);
    plan: Real_Fft_Plan(T);
    plan.n = n;
    plan.allocator = context.allocator;
    if n % 2 == 0 {
        plan.half = make_fft_plan(T, n / 2);
        plan.twiddles = NewArray(n / 4 + 1, Dsp_Complex(T), false);
        for k: 0..n / 4 plan.twiddles[k] = unit_root(T, k, n);
    } else {
        plan.half = make_fft_plan(T, n);
        plan.scratch = NewArray(n, Dsp_Complex(T));
    }
    return plan;
} @Opens

// Releases a plan's memory and zeroes it. Safe on a zero plan and twice.
close :: (plan: *Fft_Plan) {
    if plan.n == 0 return;
    push_allocator(plan.allocator);
    array_free(plan.twiddles);
    array_free(plan.scratch);
    if plan.bluestein {
        b := plan.bluestein;
        close(*b.sub);
        array_free(b.chirp);
        array_free(b.filter);
        array_free(b.work);
        free(b);
    }
    plan.* = .{};
}

// Releases a real plan's memory and zeroes it. Safe on a zero plan and twice.
close :: (plan: *Real_Fft_Plan) {
    if plan.n == 0 return;
    push_allocator(plan.allocator);
    close(*plan.half);
    array_free(plan.twiddles);
    array_free(plan.scratch);
    plan.* = .{};
}

// The forward transform of `input` into `output`, both `plan.n` points; they may be the same slice. Allocates
// nothing.
fft_forward :: (plan: *Fft_Plan($T), input: [] Dsp_Complex(T), output: [] Dsp_Complex(T), norm := Fft_Norm.BACKWARD) {
    check_complex(plan, input.count, output.count, "fft_forward");
    run_complex(plan, input.data, output.data, false);
    scale_complex(output, norm_scale(T, norm, plan.n, false));
}

// The inverse transform of `input` into `output`, both `plan.n` points; they may be the same slice. With the default
// norm, `fft_inverse` undoes [fft_forward] exactly (to rounding). Allocates nothing.
fft_inverse :: (plan: *Fft_Plan($T), input: [] Dsp_Complex(T), output: [] Dsp_Complex(T), norm := Fft_Norm.BACKWARD) {
    check_complex(plan, input.count, output.count, "fft_inverse");
    run_complex(plan, input.data, output.data, true);
    scale_complex(output, norm_scale(T, norm, plan.n, true));
}

// The forward transform of `data` in place.
fft_forward :: (plan: *Fft_Plan($T), data: [] Dsp_Complex(T), norm := Fft_Norm.BACKWARD) {
    fft_forward(plan, data, data, norm);
}

// The inverse transform of `data` in place.
fft_inverse :: (plan: *Fft_Plan($T), data: [] Dsp_Complex(T), norm := Fft_Norm.BACKWARD) {
    fft_inverse(plan, data, data, norm);
}

// The forward transform of `plan.n` real samples into `plan.n / 2 + 1` bins, from DC to Nyquist (the layout of
// `numpy.fft.rfft`; the other bins are the conjugates of these). Allocates nothing; `input` is left as it was.
//
// ```jai
// plan := make_real_fft_plan(float64, 4);
// defer close(*plan);
// bins: [3] Complex64;
// fft_forward(*plan, .[1.0, 2, 3, 4], bins);
// assert(bins[0] == Complex64.{ 10, 0 } && bins[1] == Complex64.{ -2, 2 } && bins[2] == Complex64.{ -2, 0 });
// ```
fft_forward :: (plan: *Real_Fft_Plan($T), input: [] T, output: [] Dsp_Complex(T), norm := Fft_Norm.BACKWARD) {
    n := plan.n;
    assert(n > 0, "dsp.fft_forward: the plan isn't made; use make_real_fft_plan");
    assert(input.count == n, "dsp.fft_forward: the input has % samples; the plan is for %", input.count, n);
    assert(output.count == n / 2 + 1, "dsp.fft_forward: the output has % bins; a real plan for % gives %", output.count, n, n / 2 + 1);

    if n % 2 == 1 {
        z := plan.scratch.data;
        for i: 0..n - 1 z[i] = .{ input[i], 0 };
        run_complex(*plan.half, z, z, false);
        for k: 0..n / 2 output[k] = z[k];
        scale_complex(output, norm_scale(T, norm, n, false));
        return;
    }

    // Transform the samples as n/2 complex points (even samples real, odd imaginary), then separate the two halves.
    h := n / 2;
    z := output.data;
    run_complex(*plan.half, cast(*Dsp_Complex(T)) input.data, z, false);
    scale := norm_scale(T, norm, n, false);
    half_scale := scale * 0.5;
    tw := plan.twiddles.data;

    z0 := z[0];
    output[0] = .{ (z0.re + z0.im) * scale, 0 };
    output[h] = .{ (z0.re - z0.im) * scale, 0 };
    // Bins k and h - k together, so the work is in place.
    k := 1;
    while k <= h - k {
        a := z[k];
        b := z[h - k];
        w := tw[k]; // e^(-2πi k/n)
        // X[k] = (a + conj b)/2 + (a - conj b)/(2i) w, and X[h-k] from swapping a and b with w' = -conj w.
        e := Dsp_Complex(T).{ a.re + b.re, a.im - b.im }; // a + conj b
        o := Dsp_Complex(T).{ a.im + b.im, b.re - a.re }; // (a - conj b) / i
        ow := o * w;
        output[k] = .{ (e.re + ow.re) * half_scale, (e.im + ow.im) * half_scale };
        if k != h - k {
            // For h - k: e' = conj e, o' = conj o, w' = -conj w, so o' w' = -conj(o w).
            output[h - k] = .{ (e.re - ow.re) * half_scale, (ow.im - e.im) * half_scale };
        }
        k += 1;
    }
}

// The inverse of the real transform: `plan.n / 2 + 1` bins back to `plan.n` real samples. The imaginary parts of the
// DC bin, and of the Nyquist bin for even n, are ignored, as NumPy's `irfft` does. Allocates nothing; `input` is
// left as it was.
fft_inverse :: (plan: *Real_Fft_Plan($T), input: [] Dsp_Complex(T), output: [] T, norm := Fft_Norm.BACKWARD) {
    n := plan.n;
    assert(n > 0, "dsp.fft_inverse: the plan isn't made; use make_real_fft_plan");
    assert(input.count == n / 2 + 1, "dsp.fft_inverse: the input has % bins; a real plan for % takes %", input.count, n, n / 2 + 1);
    assert(output.count == n, "dsp.fft_inverse: the output has % samples; the plan is for %", output.count, n);
    scale := norm_scale(T, norm, n, true);

    if n % 2 == 1 {
        z := plan.scratch.data;
        z[0] = .{ input[0].re, 0 };
        for k: 1..n / 2 {
            z[k] = input[k];
            z[n - k] = conjugate(input[k]);
        }
        run_complex(*plan.half, z, z, true);
        for i: 0..n - 1 output[i] = z[i].re * scale;
        return;
    }

    h := n / 2;
    z := cast(*Dsp_Complex(T)) output.data;
    tw := plan.twiddles.data;
    // Z[k] = E[k] + i O[k] with E[k] = (X[k] + conj X[h-k]), O[k] = (X[k] - conj X[h-k]) conj(w^k); the 1/2 and the
    // norm's scale are folded in.
    half_scale := scale; // the inverse half transform's sum doubles nothing: Z = (E + iO) with E, O halved below
    x0 := input[0].re;
    xh := input[h].re;
    z[0] = .{ (x0 + xh) * half_scale, (x0 - xh) * half_scale };
    k := 1;
    while k <= h - k {
        a := input[k];
        b := input[h - k];
        w := tw[k];
        e := Dsp_Complex(T).{ a.re + b.re, a.im - b.im }; // a + conj b
        d := Dsp_Complex(T).{ a.re - b.re, a.im + b.im }; // a - conj b
        o := d * conjugate(w);
        // Z[k] = e + i o
        z[k] = .{ (e.re - o.im) * half_scale, (e.im + o.re) * half_scale };
        if k != h - k {
            // For h - k: e' = conj e, d' = -conj d, w' = -conj w so conj(w') = -w, o' = conj(d) w = conj(o).
            z[h - k] = .{ (e.re + o.im) * half_scale, (o.re - e.im) * half_scale };
        }
        k += 1;
    }
    run_complex(*plan.half, z, z, true);
}

// The smallest size at least `n` whose only prime factors are 2, 3 and 5: the sizes the FFT is fastest at. For
// padding a convolution or correlation.
//
// ```jai
// assert(fft_good_size(1000) == 1000 && fft_good_size(1001) == 1024 && fft_good_size(97) == 100);
// ```
fft_good_size :: (n: int) -> int {
    if n <= 1 return 1;
    best := 1;
    while best < n best *= 2; // a power of two always qualifies
    f5 := 1;
    while f5 < best {
        f35 := f5;
        while f35 < best {
            f := f35;
            while f < n f *= 2;
            if f < best best = f;
            f35 *= 3;
        }
        f5 *= 5;
    }
    return best;
} @UseResult

// The frequency in Hz of each of the `n / 2 + 1` bins of a real transform of `n` samples at `rate` Hz, as
// `numpy.fft.rfftfreq(n, 1 / rate)`. Allocates the result from `context.allocator`.
rfft_frequencies :: ($T: Type, n: int, rate: float64) -> [] T {
    result := NewArray(n / 2 + 1, T, false);
    for k: 0..n / 2 result[k] = cast(T) (k * rate / n);
    return result;
}

// The forward transform of `input`, as `numpy.fft.fft`. Makes a plan for the call; allocates the result from
// `context.allocator`. For repeated transforms, keep a plan instead.
fft :: (input: [] Dsp_Complex($T), norm := Fft_Norm.BACKWARD) -> [] Dsp_Complex(T) {
    output := NewArray(input.count, Dsp_Complex(T), false);
    plan := make_fft_plan(T, input.count);
    defer close(*plan);
    fft_forward(*plan, input, output, norm);
    return output;
}

// The inverse transform of `input`, as `numpy.fft.ifft`. Allocates the result from `context.allocator`.
ifft :: (input: [] Dsp_Complex($T), norm := Fft_Norm.BACKWARD) -> [] Dsp_Complex(T) {
    output := NewArray(input.count, Dsp_Complex(T), false);
    plan := make_fft_plan(T, input.count);
    defer close(*plan);
    fft_inverse(*plan, input, output, norm);
    return output;
}

// The real transform of `input`: `input.count / 2 + 1` bins, as `numpy.fft.rfft`. Allocates the result from
// `context.allocator`.
rfft :: (input: [] $T, norm := Fft_Norm.BACKWARD) -> [] Dsp_Complex(T) #modify {
    return T == float32 || T == float64, "dsp.rfft: the input must be float32 or float64";
} {
    output := NewArray(input.count / 2 + 1, Dsp_Complex(T), false);
    plan := make_real_fft_plan(T, input.count);
    defer close(*plan);
    fft_forward(*plan, input, output, norm);
    return output;
}

// `n` real samples from `n / 2 + 1` bins, as `numpy.fft.irfft(input, n)`; `input` must have exactly that many.
// Allocates the result from `context.allocator`.
irfft :: (input: [] Dsp_Complex($T), n: int, norm := Fft_Norm.BACKWARD) -> [] T {
    output := NewArray(n, T, false);
    plan := make_real_fft_plan(T, n);
    defer close(*plan);
    fft_inverse(*plan, input, output, norm);
    return output;
}

#scope_module

MAX_FFT_STAGES :: 64;

// Prime factors up to this run as a general-radix stage; a size with a larger one uses Bluestein's algorithm.
MAX_GENERAL_RADIX :: 31;

Fft_Stage :: struct {
    radix: int;
    m: int; // butterflies per stride group: the stage's length is radix * m
    s: int; // stride: the product of the earlier radices
    twiddle_offset: int;
    root_offset: int; // general radix only
}

// Bluestein's algorithm: X[k] = c[k] sum_j (x[j] c[j]) conj(c[k - j]) with the chirp c[k] = e^(-πi k²/n), a
// convolution done with FFTs of a size m >= 2n - 1 that has only small factors.
Fft_Bluestein :: struct(T: Type) {
    m: int;
    chirp: [] Dsp_Complex(T); // n points
    filter: [] Dsp_Complex(T); // m points: the transform of the conjugate chirp, divided by m
    work: [] Dsp_Complex(T); // m points
    sub: Fft_Plan(T);
}

make_bluestein :: ($T: Type, n: int) -> *Fft_Bluestein(T) {
    b := New(Fft_Bluestein(T));
    m := fft_good_size(2 * n - 1);
    b.m = m;
    b.sub = make_fft_plan(T, m);
    b.chirp = NewArray(n, Dsp_Complex(T), false);
    b.filter = NewArray(m, Dsp_Complex(T));
    b.work = NewArray(m, Dsp_Complex(T), false);

    // k² mod 2n in integers keeps the angle exact for large k.
    for k: 0..n - 1 {
        k2 := (k * k) % (2 * n);
        b.chirp[k] = unit_root(T, k2, 2 * n);
    }
    // The chirp's conjugate at lags -(n-1)..(n-1), wrapped around m, transformed and divided by m so the inverse
    // transform needs no scaling of its own. Done in float64 for float32 plans too.
    big := NewArray(m, Complex64);
    defer array_free(big);
    for k: 0..n - 1 {
        c := conjugate(unit_root(float64, (k * k) % (2 * n), 2 * n));
        big[k] = c;
        if k > 0 big[m - k] = c;
    }
    #if T == float64 {
        fft_forward(*b.sub, big, b.filter);
    } else {
        sub64 := make_fft_plan(float64, m);
        defer close(*sub64);
        fft_forward(*sub64, big, big);
        for k: 0..m - 1 b.filter[k] = .{ cast(T) big[k].re, cast(T) big[k].im };
    }
    inv := cast(T) (1 / cast(float64) m);
    for *b.filter it.* = it.* * inv;
    return b;
}

run_bluestein :: (plan: *Fft_Plan($T), src: *Dsp_Complex(T), dst: *Dsp_Complex(T), $inverse: bool) {
    b := plan.bluestein;
    n := plan.n;
    m := b.m;
    w := b.work.data;
    // The inverse transform is conj(forward(conj x)): conjugate on the way in and out.
    for k: 0..n - 1 {
        x := src[k];
        #if inverse x.im = -x.im;
        w[k] = x * b.chirp[k];
    }
    for k: n..m - 1 w[k] = .{};
    run_complex(*b.sub, w, w, false);
    f := b.filter.data;
    for k: 0..m - 1 w[k] = w[k] * f[k];
    run_complex(*b.sub, w, w, true);
    for k: 0..n - 1 {
        y := w[k] * b.chirp[k];
        #if inverse y.im = -y.im;
        dst[k] = y;
    }
}

// e^(-2πi k/n), computed in float64 from the angle reduced to the first octant for accuracy.
unit_root :: ($T: Type, k: int, n: int) -> Dsp_Complex(T) {
    k = k % n;
    if k < 0 k += n;
    // Reduce by symmetry so the argument of sin and cos is at most π/4.
    angle: float64;
    c, s: float64;
    if 8 * k <= n {
        angle = TAU64 * k / n;
        c = cos(angle);
        s = sin(angle);
    } else if 8 * k <= 3 * n {
        angle = TAU64 * (n - 4 * k) / cast(float64) (4 * n);
        c = sin(angle);
        s = cos(angle); // π/2 - x
    } else if 8 * k <= 5 * n {
        angle = TAU64 * (2 * k - n) / cast(float64) (2 * n);
        c = -cos(angle);
        s = -sin(angle); // π + x
    } else if 8 * k <= 7 * n {
        angle = TAU64 * (3 * n - 4 * k) / cast(float64) (4 * n);
        c = -sin(angle);
        s = -cos(angle); // 3π/2 - x
    } else {
        angle = TAU64 * (n - k) / n;
        c = cos(angle);
        s = -sin(angle); // 2π - x
    }
    return .{ cast(T) c, cast(T) -s };
}

largest_prime_factor :: (n: int) -> int {
    largest := 1;
    rest := n;
    p := 2;
    while p * p <= rest {
        while rest % p == 0 {
            largest = p;
            rest /= p;
        }
        p += 1;
    }
    if rest > 1 largest = rest;
    return largest;
}

check_complex :: (plan: *Fft_Plan, input_count: int, output_count: int, $name: string) {
    assert(plan.n > 0, "dsp.%: the plan isn't made; use make_fft_plan", name);
    assert(input_count == plan.n, "dsp.%: the input has % points; the plan is for %", name, input_count, plan.n);
    assert(output_count == plan.n, "dsp.%: the output has % points; the plan is for %", name, output_count, plan.n);
}

norm_scale :: ($T: Type, norm: Fft_Norm, n: int, inverse: bool) -> T {
    if norm == .ORTHO return cast(T) (1 / sqrt(cast(float64) n));
    if (norm == .BACKWARD) == inverse return cast(T) (1 / cast(float64) n);
    return 1;
}

scale_complex :: (data: [] Dsp_Complex($T), scale: T) {
    if scale == 1 return;
    p := cast(*T) data.data;
    for i: 0..2 * data.count - 1 p[i] *= scale;
}

// The transform of n points from `src` to `dst`, which may be the same. Uses the plan's scratch.
run_complex :: (plan: *Fft_Plan($T), src: *Dsp_Complex(T), dst: *Dsp_Complex(T), inverse: bool) {
    if plan.bluestein {
        if inverse run_bluestein(plan, src, dst, true);
        else run_bluestein(plan, src, dst, false);
        return;
    }
    count := plan.stage_count;
    if count == 0 {
        dst[0] = src[0];
        return;
    }
    // The stages alternate between `dst` and the scratch so that the last one writes `dst`.
    scratch := plan.scratch.data;
    a := src;
    if (count - 1) % 2 == 0 && src == dst {
        memcpy(scratch, src, plan.n * size_of(Dsp_Complex(T)));
        a = scratch;
    }
    for i: 0..count - 1 {
        b := ifx (count - 1 - i) % 2 == 0 then dst else scratch;
        stage := *plan.stages[i];
        tw := plan.twiddles.data + stage.twiddle_offset;
        if inverse run_stage(plan, stage, a, b, tw, true);
        else run_stage(plan, stage, a, b, tw, false);
        a = b;
    }
}

run_stage :: (plan: *Fft_Plan($T), stage: *Fft_Stage, x: *Dsp_Complex(T), y: *Dsp_Complex(T), tw: *Dsp_Complex(T), $inverse: bool) {
    if stage.radix == {
        case 4; radix4(x, y, tw, stage.m, stage.s, inverse);
        case 2; radix2(x, y, tw, stage.m, stage.s, inverse);
        case 3; radix3(x, y, tw, stage.m, stage.s, inverse);
        case 5; radix5(x, y, tw, stage.m, stage.s, inverse);
        case; radix_general(x, y, tw, plan.twiddles.data + stage.root_offset, stage.radix, stage.m, stage.s, inverse);
    }
}

// The twiddle w for the forward transform, conj(w) for the inverse.
twiddle :: inline (z: Dsp_Complex($T), w: Dsp_Complex(T), $inverse: bool) -> Dsp_Complex(T) {
    #if inverse return .{ z.re * w.re + z.im * w.im, z.im * w.re - z.re * w.im };
    else return .{ z.re * w.re - z.im * w.im, z.re * w.im + z.im * w.re };
}

// z times -i for the forward transform, +i for the inverse.
rotate_quarter :: inline (z: Dsp_Complex($T), $inverse: bool) -> Dsp_Complex(T) {
    #if inverse return .{ -z.im, z.re };
    else return .{ z.im, -z.re };
}

// One Stockham stage: for each group p and each q within the stride, a radix-r DFT of x[q + s(p + km)], k < r,
// written to y[q + s(rp + j)] times the twiddle w^(pj), which is tw[(j - 1)m + p].
radix2 :: (x: *Dsp_Complex($T), y: *Dsp_Complex(T), tw: *Dsp_Complex(T), m: int, s: int, $inverse: bool) #no_abc {
    sm := s * m;
    for p: 0..m - 1 {
        w := tw[p];
        xp := x + s * p;
        yp := y + 2 * s * p;
        if p == 0 {
            for q: 0..s - 1 {
                a := xp[q];
                b := xp[q + sm];
                yp[q] = a + b;
                yp[q + s] = a - b;
            }
        } else {
            for q: 0..s - 1 {
                a := xp[q];
                b := xp[q + sm];
                yp[q] = a + b;
                yp[q + s] = twiddle(a - b, w, inverse);
            }
        }
    }
}

radix4 :: (x: *Dsp_Complex($T), y: *Dsp_Complex(T), tw: *Dsp_Complex(T), m: int, s: int, $inverse: bool) #no_abc {
    sm := s * m;
    for p: 0..m - 1 {
        xp := x + s * p;
        yp := y + 4 * s * p;
        if p == 0 {
            for q: 0..s - 1 {
                a0 := xp[q];
                a1 := xp[q + sm];
                a2 := xp[q + 2 * sm];
                a3 := xp[q + 3 * sm];
                t0 := a0 + a2;
                t1 := a0 - a2;
                t2 := a1 + a3;
                t3 := rotate_quarter(a1 - a3, inverse);
                yp[q] = t0 + t2;
                yp[q + s] = t1 + t3;
                yp[q + 2 * s] = t0 - t2;
                yp[q + 3 * s] = t1 - t3;
            }
        } else {
            w1 := tw[p];
            w2 := tw[m + p];
            w3 := tw[2 * m + p];
            for q: 0..s - 1 {
                a0 := xp[q];
                a1 := xp[q + sm];
                a2 := xp[q + 2 * sm];
                a3 := xp[q + 3 * sm];
                t0 := a0 + a2;
                t1 := a0 - a2;
                t2 := a1 + a3;
                t3 := rotate_quarter(a1 - a3, inverse);
                yp[q] = t0 + t2;
                yp[q + s] = twiddle(t1 + t3, w1, inverse);
                yp[q + 2 * s] = twiddle(t0 - t2, w2, inverse);
                yp[q + 3 * s] = twiddle(t1 - t3, w3, inverse);
            }
        }
    }
}

radix3 :: (x: *Dsp_Complex($T), y: *Dsp_Complex(T), tw: *Dsp_Complex(T), m: int, s: int, $inverse: bool) #no_abc {
    SIN_60 :: cast(T) 0.86602540378443864676372317075294;
    sm := s * m;
    for p: 0..m - 1 {
        w1 := tw[p];
        w2 := tw[m + p];
        xp := x + s * p;
        yp := y + 3 * s * p;
        for q: 0..s - 1 {
            a0 := xp[q];
            a1 := xp[q + sm];
            a2 := xp[q + 2 * sm];
            sum := a1 + a2;
            t := a0 - sum * cast(T) 0.5;
            u := rotate_quarter(a1 - a2, inverse) * SIN_60;
            yp[q] = a0 + sum;
            yp[q + s] = twiddle(t + u, w1, inverse);
            yp[q + 2 * s] = twiddle(t - u, w2, inverse);
        }
    }
}

radix5 :: (x: *Dsp_Complex($T), y: *Dsp_Complex(T), tw: *Dsp_Complex(T), m: int, s: int, $inverse: bool) #no_abc {
    C1 :: cast(T) 0.30901699437494742410229341718282; // cos(2π/5)
    C2 :: cast(T) -0.80901699437494742410229341718282; // cos(4π/5)
    S1 :: cast(T) 0.95105651629515357211643933337938; // sin(2π/5)
    S2 :: cast(T) 0.58778525229247312916870595463907; // sin(4π/5)
    sm := s * m;
    for p: 0..m - 1 {
        w1 := tw[p];
        w2 := tw[m + p];
        w3 := tw[2 * m + p];
        w4 := tw[3 * m + p];
        xp := x + s * p;
        yp := y + 5 * s * p;
        for q: 0..s - 1 {
            a0 := xp[q];
            a1 := xp[q + sm];
            a2 := xp[q + 2 * sm];
            a3 := xp[q + 3 * sm];
            a4 := xp[q + 4 * sm];
            t1 := a1 + a4;
            t2 := a2 + a3;
            t3 := a1 - a4;
            t4 := a2 - a3;
            m1 := a0 + t1 * C1 + t2 * C2;
            m2 := a0 + t1 * C2 + t2 * C1;
            n1 := rotate_quarter(t3 * S1 + t4 * S2, inverse); // -i (s1 t3 + s2 t4) forward
            n2 := rotate_quarter(t3 * S2 - t4 * S1, inverse);
            yp[q] = a0 + t1 + t2;
            yp[q + s] = twiddle(m1 + n1, w1, inverse);
            yp[q + 2 * s] = twiddle(m2 + n2, w2, inverse);
            yp[q + 3 * s] = twiddle(m2 - n2, w3, inverse);
            yp[q + 4 * s] = twiddle(m1 - n1, w4, inverse);
        }
    }
}

// A radix-r stage for an odd prime r, as an O(r²) DFT. `roots` holds e^(-2πi k/r) for k < r.
radix_general :: (x: *Dsp_Complex($T), y: *Dsp_Complex(T), tw: *Dsp_Complex(T), roots: *Dsp_Complex(T), r: int, m: int, s: int, $inverse: bool) #no_abc {
    a: [MAX_GENERAL_RADIX] Dsp_Complex(T) = ---;
    sm := s * m;
    for p: 0..m - 1 {
        xp := x + s * p;
        yp := y + r * s * p;
        for q: 0..s - 1 {
            for k: 0..r - 1 a[k] = xp[q + k * sm];
            // Pairs k and r - k share the cosine, so each output needs (r - 1)/2 complex multiply-adds per pair.
            sum := a[0];
            for k: 1..r - 1 sum = sum + a[k];
            yp[q] = sum;
            for j: 1..r - 1 {
                acc := a[0];
                index := 0;
                for k: 1..r - 1 {
                    index += j;
                    if index >= r index -= r;
                    acc = acc + twiddle(a[k], roots[index], inverse);
                }
                yp[q + j * s] = twiddle(acc, tw[(j - 1) * m + p], inverse);
            }
        }
    }
}
