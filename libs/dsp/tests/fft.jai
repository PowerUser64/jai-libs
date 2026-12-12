// FFT tests: closed forms, an O(n²) float64 DFT, and NumPy's output (tests/golden, from tools/oracle/fft_spectral.py).

#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "dsp";
#import,dir "fft_golden";

#scope_file

// The DFT by its definition, in float64, with the angle reduced exactly.
naive_dft :: (x: [] Complex64, inverse := false) -> [] Complex64 {
    n := x.count;
    out := NewArray(n, Complex64,, temp);
    sign: float64 = -1;
    if inverse sign = 1;
    for k: 0..n - 1 {
        acc: Complex64;
        for j: 0..n - 1 {
            angle := sign * TAU64 * ((j * k) % n) / cast(float64) n;
            acc = acc + x[j] * Complex64.{ cos(angle), sin(angle) };
        }
        out[k] = acc;
    }
    return out;
}

// Deterministic test data: a small linear congruential generator, so no Random module state is shared.
fill_test_signal :: (x: [] Dsp_Complex($T), seed: u64) {
    state := seed;
    next :: (state: *u64) -> float64 {
        state.* = state.* * 6364136223846793005 + 1442695040888963407;
        return cast(float64) (state.* >> 11) / cast(float64) (1 << 53) * 2 - 1;
    }
    for *x it.* = .{ cast(T) next(*state), cast(T) next(*state) };
}

max_error :: (a: [] Dsp_Complex($T), b: [] Complex64) -> float64 {
    worst: float64 = 0;
    for a worst = max_or_nan(worst, abs(Complex64.{ cast(float64) it.re, cast(float64) it.im } - b[it_index]));
    return worst;
}

peak_of :: (a: [] Complex64) -> float64 {
    m: float64 = 0;
    for a m = max_or_nan(m, abs(it));
    return m;
}

#scope_export

fft_impulse_gives_a_flat_spectrum :: (t: *Test) {
    for n: int.[1, 2, 3, 4, 5, 6, 8, 16, 30, 37, 64, 97, 100] {
        plan := make_fft_plan(float64, n);
        defer close(*plan);
        x := NewArray(n, Complex64,, temp);
        x[0] = .{ 1, 0 };
        y := NewArray(n, Complex64,, temp);
        fft_forward(*plan, x, y);
        for y { if !assert_that(abs(it - Complex64.{ 1, 0 }), less_than(1.0e-14)) print("n % bin %: %\n", n, it_index, it); }
    }
} @test

fft_constant_goes_to_dc :: (t: *Test) {
    for n: int.[7, 12, 60, 128, 243] {
        plan := make_fft_plan(float32, n);
        defer close(*plan);
        x := NewArray(n, Complex32,, temp);
        for *x it.* = .{ 2, -1 };
        fft_forward(*plan, x);
        if !assert_that(abs(x[0] - Complex32.{ 2.0 * n, cast(float32) -n }), less_than(1.0e-4 * n)) print("n %: DC %\n", n, x[0]);
        for k: 1..n - 1 { if !assert_that(abs(x[k]), less_than(1.0e-4 * n)) print("n % bin %: %\n", n, k, x[k]); }
    }
} @test

fft_complex_exponential_is_one_bin :: (t: *Test) {
    for n: int.[16, 45, 64, 101] {
        f := 5;
        plan := make_fft_plan(float64, n);
        defer close(*plan);
        x := NewArray(n, Complex64,, temp);
        for *x it.* = complex_exp(TAU64 * f * it_index / n);
        fft_forward(*plan, x);
        for k: 0..n - 1 {
            want := ifx k == f then cast(float64) n else 0;
            if !assert_that(abs(x[k] - Complex64.{ want, 0 }), less_than(1.0e-12 * n)) print("n % bin %: %\n", n, k, x[k]);
        }
    }
} @test

fft_matches_the_dft_for_every_size_to_128 :: (t: *Test) {
    for n: 1..128 {
        x := NewArray(n, Complex64,, temp);
        fill_test_signal(x, cast(u64) n);
        want := naive_dft(x);
        got := NewArray(n, Complex64,, temp);
        plan := make_fft_plan(float64, n);
        defer close(*plan);
        fft_forward(*plan, x, got);
        if !assert_that(max_error(got, want), at_most(1.0e-13 * max(cast(float64) 1, peak_of(want)))) print("n % forward: error %\n", n, max_error(got, want));
        fft_inverse(*plan, got);
        if !assert_that(max_error(got, x), at_most(1.0e-14 * 8)) print("n % round trip: error %\n", n, max_error(got, x));

        plan32 := make_fft_plan(float32, n);
        defer close(*plan32);
        x32 := NewArray(n, Complex32,, temp);
        for x x32[it_index] = .{ cast(float32) it.re, cast(float32) it.im };
        fft_forward(*plan32, x32);
        if !assert_that(max_error(x32, want), at_most(2.0e-6 * max(cast(float64) 1, peak_of(want)))) print("n % float32: error %\n", n, max_error(x32, want));
    }
} @test

fft_bluestein_and_large_sizes_round_trip :: (t: *Test) {
    for n: int.[1009, 2048, 3 * 5 * 7 * 11 * 13, 65536, 65537] {
        plan := make_fft_plan(float64, n);
        defer close(*plan);
        x := NewArray(n, Complex64,, temp);
        fill_test_signal(x, 7);
        y := NewArray(n, Complex64,, temp);
        fft_forward(*plan, x, y);
        // Parseval: sum |x|² = sum |X|² / n.
        ex, ey: float64;
        for x ex += abs_squared(it);
        for y ey += abs_squared(it);
        if !assert_that(abs(ex - ey / n), less_than(1.0e-12 * ex)) print("n %: Parseval % vs %\n", n, ex, ey / n);
        fft_inverse(*plan, y);
        if !assert_that(max_error(y, x), less_than(1.0e-13)) print("n %: round trip error %\n", n, max_error(y, x));
    }
    // float32: the survey's 1e-5 relative round trip.
    for n: int.[1000, 4096, 1009] {
        plan := make_fft_plan(float32, n);
        defer close(*plan);
        x := NewArray(n, Complex32,, temp);
        fill_test_signal(x, 3);
        y := NewArray(n, Complex32,, temp);
        fft_forward(*plan, x, y);
        fft_inverse(*plan, y);
        worst: float64 = 0;
        for y worst = max_or_nan(worst, cast(float64) abs(it - x[it_index]));
        if !assert_that(worst, less_than(1.0e-5)) print("float32 n %: round trip error %\n", n, worst);
    }
} @test

fft_matches_numpy :: (t: *Test) {
    for n: int.[8, 12, 97, 1000, 1024] {
        x := golden_complex(tprint("fft.%.input", n));
        plan := make_fft_plan(float64, n);
        defer close(*plan);
        y := NewArray(n, Complex64,, temp);
        fft_forward(*plan, x, y);
        want := golden_complex(tprint("fft.%.forward", n));
        expect_close(y, want, 0, 1.0e-12 * peak_of(want), tprint("numpy.fft.fft n=%", n));
        fft_inverse(*plan, x, y);
        expect_close(y, golden_complex(tprint("fft.%.inverse", n)), 0, 1.0e-15 * peak_of(want), tprint("numpy.fft.ifft n=%", n));
        if n <= 100 {
            fft_forward(*plan, x, y, .ORTHO);
            expect_close(y, golden_complex(tprint("fft.%.ortho", n)), 0, 1.0e-13, tprint("ortho n=%", n));
            fft_forward(*plan, x, y, .FORWARD);
            expect_close(y, golden_complex(tprint("fft.%.forward_norm", n)), 0, 1.0e-14, tprint("norm=forward n=%", n));
        }
        // float32 against the same answers.
        x32 := NewArray(n, Complex32,, temp);
        for x x32[it_index] = .{ cast(float32) it.re, cast(float32) it.im };
        plan32 := make_fft_plan(float32, n);
        defer close(*plan32);
        fft_forward(*plan32, x32);
        expect_close(x32, want, 0, 1.0e-5 * peak_of(want), tprint("float32 n=%", n));
    }
} @test

rfft_matches_numpy :: (t: *Test) {
    for n: int.[1, 2, 15, 16, 100, 1023, 1024] {
        x := golden(tprint("rfft.%.input", n));
        want := golden_complex(tprint("rfft.%.forward", n));
        plan := make_real_fft_plan(float64, n);
        defer close(*plan);
        bins := NewArray(n / 2 + 1, Complex64,, temp);
        fft_forward(*plan, x, bins);
        expect_close(bins, want, 0, 1.0e-13 * max(cast(float64) 1, peak_of(want)), tprint("numpy.fft.rfft n=%", n));

        spectrum := golden_complex(tprint("irfft.%.input", n));
        y := NewArray(n, float64,, temp);
        fft_inverse(*plan, spectrum, y);
        expect_close(y, golden(tprint("irfft.%.output", n)), 0, 1.0e-14, tprint("numpy.fft.irfft n=%", n));
        fft_inverse(*plan, spectrum, y, .ORTHO);
        expect_close(y, golden(tprint("irfft.%.ortho", n)), 0, 1.0e-13, tprint("irfft ortho n=%", n));

        plan32 := make_real_fft_plan(float32, n);
        defer close(*plan32);
        bins32 := NewArray(n / 2 + 1, Complex32,, temp);
        fft_forward(*plan32, to_float32(x), bins32);
        expect_close(bins32, want, 0, 1.0e-5 * max(cast(float64) 1, peak_of(want)), tprint("float32 rfft n=%", n));
    }
} @test

rfft_round_trips :: (t: *Test) {
    for n: int.[2, 3, 64, 101, 480, 4096, 4099] {
        x := NewArray(n, float64,, temp);
        for *x it.* = sin(0.37 * it_index) + 0.25 * cos(1.3 * it_index * it_index);
        plan := make_real_fft_plan(float64, n);
        defer close(*plan);
        bins := NewArray(n / 2 + 1, Complex64,, temp);
        fft_forward(*plan, x, bins);
        y := NewArray(n, float64,, temp);
        fft_inverse(*plan, bins, y);
        worst: float64 = 0;
        for y worst = max_or_nan(worst, abs(it - x[it_index]));
        if !assert_that(worst, less_than(1.0e-13)) print("n %: error %\n", n, worst);
    }
} @test

fft_one_shot_helpers_and_sizes :: (t: *Test) {
    x := Complex64.[.{ 1, 0 }, .{ 2, 0 }, .{ 3, 0 }, .{ 4, 0 }];
    y := fft(x);
    defer array_free(y);
    expect(y[0] == Complex64.{ 10, 0 } && y[1] == Complex64.{ -2, 2 } && y[2] == Complex64.{ -2, 0 } && y[3] == Complex64.{ -2, -2 });
    z := ifft(y);
    defer array_free(z);
    for z assert_that(abs(it - x[it_index]), less_than(1.0e-15));
    r := rfft(float64.[1, 2, 3, 4]);
    defer array_free(r);
    expect(r.count == 3 && r[1] == Complex64.{ -2, 2 });
    back := irfft(r, 4);
    defer array_free(back);
    assert_that(abs(back[3] - 4), less_than(1.0e-15));
    f := rfft_frequencies(float64, 8, 8000);
    defer array_free(f);
    expect(f.count == 5 && f[4] == 4000 && f[1] == 1000);
    for n: int.[1, 2, 7, 11, 97, 1001, 4097] {
        g := fft_good_size(n);
        rest := g;
        for p: int.[2, 3, 5] while rest % p == 0 rest /= p;
        expect(g >= n && rest == 1, tprint("fft_good_size(%) = %", n, g));
        // No smaller 5-smooth size is skipped.
        for m: n..g - 1 {
            r := m;
            for p: int.[2, 3, 5] while r % p == 0 r /= p;
            expect(r != 1, tprint("fft_good_size(%) = % skips %", n, g, m));
        }
    }
} @test

fft_plan_zero_value_and_double_close :: (t: *Test) {
    plan: Fft_Plan(float32);
    close(*plan);
    plan = make_fft_plan(float32, 30);
    close(*plan);
    close(*plan);
    expect(plan.n == 0);
    real: Real_Fft_Plan(float64);
    close(*real);
    real = make_real_fft_plan(float64, 37);
    close(*real);
    close(*real);
    expect(real.n == 0);
} @test

// Made at compile time: twiddles and all. Shows plans, and transforms, run in the interpreter.
compile_time_spectrum :: () -> [5] Complex64 {
    plan := make_real_fft_plan(float64, 8);
    defer close(*plan);
    bins: [5] Complex64;
    fft_forward(*plan, .[1.0, 1, 1, 1, 0, 0, 0, 0], bins);
    return bins;
}

COMPILE_TIME_SPECTRUM :: #run compile_time_spectrum();

fft_plans_work_in_run :: (t: *Test) {
    expect(COMPILE_TIME_SPECTRUM[0] == Complex64.{ 4, 0 });
    assert_that(abs(COMPILE_TIME_SPECTRUM[2] - Complex64.{ 0, 0 }), less_than(1.0e-15));
    assert_that(abs(COMPILE_TIME_SPECTRUM[1] - Complex64.{ 1, -1 - sqrt(cast(float64) 2) }), less_than(1.0e-14));
} @test
