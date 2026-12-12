// Window tests: scipy.signal.get_window's values, and the properties windows are chosen for.

#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "dsp";
#import,dir "fft_golden";

window_matches_scipy :: (t: *Test) {
    Case :: struct {
        name: string;
        kind: Dsp_Window;
        beta: float64 = 8.6;
        alpha: float64 = 0.5;
    }
    cases := Case.[
        .{ "rectangular", .RECTANGULAR, 8.6, 0.5 }, .{ "hann", .HANN, 8.6, 0.5 }, .{ "hamming", .HAMMING, 8.6, 0.5 }, .{ "blackman", .BLACKMAN, 8.6, 0.5 },
        .{ "blackman_harris", .BLACKMAN_HARRIS, 8.6, 0.5 }, .{ "flat_top", .FLAT_TOP, 8.6, 0.5 }, .{ "kaiser6", .KAISER, 6, 0.5 },
        .{ "kaiser14", .KAISER, 14, 0.5 }, .{ "tukey03", .TUKEY, 8.6, 0.3 }, .{ "tukey05", .TUKEY, 8.6, 0.5 },
    ];
    for c: cases {
        for n: int.[1, 2, 16, 17] {
            for symmetric: bool.[false, true] {
                w := make_window(float64, c.kind, n, symmetric, c.beta, c.alpha);
                defer array_free(w);
                name := tprint("window.%.%.%", c.name, n, ifx symmetric then "symmetric" else "periodic");
                expect_close(w, golden(name), 0, 1.0e-14, name);
                w32 := make_window(float32, c.kind, n, symmetric, c.beta, c.alpha);
                defer array_free(w32);
                expect_close(w32, golden(name), 0, 1.0e-7, tprint("float32 %", name));
            }
        }
    }
} @test

window_symmetry_endpoints_and_gain :: (t: *Test) {
    for kind: Dsp_Window.[.HANN, .HAMMING, .BLACKMAN, .BLACKMAN_HARRIS, .FLAT_TOP, .KAISER, .TUKEY] {
        w := make_window(float64, kind, 33, symmetric = true);
        defer array_free(w);
        for i: 0..16 { if !assert_that(abs(w[i] - w[32 - i]), less_than(1.0e-15)) print("% not symmetric at %\n", kind, i); }
        if !assert_that(abs(w[16] - 1), less_than(1.0e-3)) print("% peak %\n", kind, w[16]); // flat-top's peak is 1.000000003
    }
    // Hann: zero ends, coherent gain (mean) exactly 1/2 for the periodic window.
    w := make_window(float64, .HANN, 64);
    defer array_free(w);
    expect(w[0] == 0 && w[32] == 1);
    sum: float64;
    for w sum += it;
    if !assert_that(abs(sum / 64 - 0.5), less_than(1.0e-15)) print("Hann coherent gain %\n", sum / 64);
    // Tukey's limits.
    a := make_window(float64, .TUKEY, 20, alpha = 0);
    defer array_free(a);
    for a expect(it == 1);
    b := make_window(float64, .TUKEY, 20, alpha = 1);
    defer array_free(b);
    c := make_window(float64, .HANN, 20);
    defer array_free(c);
    for b assert_that(abs(it - c[it_index]), less_than(1.0e-15));
} @test

window_cola :: (t: *Test) {
    hann := make_window(float64, .HANN, 512);
    defer array_free(hann);
    expect(check_cola(hann, 256) && check_cola(hann, 128), "periodic Hann at hops of n/2 and n/4");
    expect(!check_cola(hann, 200), "periodic Hann at an uneven hop");
    sym := make_window(float64, .HANN, 512, symmetric = true);
    defer array_free(sym);
    expect(!check_cola(sym, 256), "symmetric Hann isn't COLA");
    hamming := make_window(float64, .HAMMING, 512);
    defer array_free(hamming);
    expect(check_cola(hamming, 256), "periodic Hamming at a hop of n/2");
    blackman := make_window(float64, .BLACKMAN, 512);
    defer array_free(blackman);
    expect(!check_cola(blackman, 256), "Blackman at n/2");
    expect(check_cola(make_window(float64, .BLACKMAN, 513,, temp), 171), "periodic Blackman at a hop of n/3");
    expect(check_nola(hann, 256) && !check_nola(hann, 512)); // one Hann per 512 has a zero at its start
    // The COLA sum of Hann at 75% is exactly 2: four windows of mean 1/2.
    sum: float64;
    for i: 0..3 sum += hann[i * 128 + 5];
    if !assert_that(abs(sum - 2), less_than(1.0e-14)) print("Hann sum at a hop of n/4: %\n", sum);
} @test

WINDOW_AT_COMPILE_TIME :: #run make_window(float32, .BLACKMAN_HARRIS, 8);

window_works_in_run :: (t: *Test) {
    w := make_window(float32, .BLACKMAN_HARRIS, 8);
    defer array_free(w);
    for w expect(it == WINDOW_AT_COMPILE_TIME[it_index]);
} @test

// A beta that isn't a number gives back what it is rather than hanging, and one past float64's range for I0 ends too.
kaiser_ends_whatever_beta_is :: (t: *Test) {
    zero: float64 = 0;
    for beta: float64.[zero / zero, 1 / zero, 1.0e6] {
        w := make_window(float64, .KAISER, 9, beta = beta);
        array_free(w);
        h, error := fir_kaiser(9, 100, 1000, beta);
        array_free(h);
    }
    // And a finite one still has its value: I0(90) over I0(0)'s worth, at the window's middle and end.
    w := make_window(float64, .KAISER, 9, symmetric = true, beta = 90);
    defer array_free(w);
    expect_equal(w[4], 1.0);
    if !assert_that(w[0], greater_than(0)) || !assert_that(w[0], less_than(1.0e-30)) print("end of the window %\n", w[0]);
} @test
