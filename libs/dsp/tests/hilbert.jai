// Hilbert transform tests: closed forms and scipy.signal.hilbert.

#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "dsp";
#import,dir "fft_golden";

hilbert_of_cos_is_sin :: (t: *Test) {
    for n: int.[64, 100, 101, 127] {
        x := NewArray(n, float64,, temp);
        for *x it.* = cos(TAU64 * 7 * it_index / n);
        h := hilbert_transform(x);
        defer array_free(h);
        for h { if !assert_that(abs(it - sin(TAU64 * 7 * it_index / n)), less_than(1.0e-13)) print("n % at %: %\n", n, it_index, it); }
        // and of sin is -cos
        for *x it.* = sin(TAU64 * 3 * it_index / n);
        g := hilbert_transform(x);
        defer array_free(g);
        for g assert_that(abs(it + cos(TAU64 * 3 * it_index / n)), less_than(1.0e-13));
    }
} @test

hilbert_envelope_of_am_signal :: (t: *Test) {
    // (1 + 0.5 cos(2π 2t)) cos(2π 40t): the envelope is the modulator exactly, both being periodic in the frame.
    n := 512;
    x := NewArray(n, float32,, temp);
    for *x it.* = cast(float32) ((1 + 0.5 * cos(TAU64 * 2 * it_index / n)) * cos(TAU64 * 40 * it_index / n));
    e := hilbert_envelope(x);
    defer array_free(e);
    for e { if !assert_that(abs(it - (1 + 0.5 * cos(TAU64 * 2 * it_index / n))), less_than(1.0e-5)) print("at %: %\n", it_index, it); }
} @test

hilbert_matches_scipy :: (t: *Test) {
    for n: int.[100, 101] {
        x := golden(tprint("hilbert.%.input", n));
        z := analytic_signal(x);
        defer array_free(z);
        expect_close(z, golden_complex(tprint("hilbert.%.analytic", n)), 0, 1.0e-13, tprint("scipy.signal.hilbert n=%", n));
        // The planned form, twice on one plan, allocating nothing.
        plan := make_fft_plan(float64, n);
        defer close(*plan);
        out := NewArray(n, Complex64,, temp);
        analytic_signal(*plan, x, out);
        analytic_signal(*plan, x, out);
        expect_close(out, golden_complex(tprint("hilbert.%.analytic", n)), 0, 1.0e-13, tprint("planned n=%", n));
        // The real part is the signal.
        for out assert_that(abs(it.re - x[it_index]), less_than(1.0e-14));
    }
} @test
