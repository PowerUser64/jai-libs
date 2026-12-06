// Cross-correlation tests: scipy.signal.correlate and correlation_lags, and lag finding.

#import "dsp"; // before Math, whose own `Complex` would otherwise be the one these files see
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import,dir "fft_golden";

correlate_matches_scipy :: (t: *Test) {
    for pair: [2] int.[.[50, 7], .[7, 20], .[300, 120]] {
        na, nb := pair[0], pair[1];
        a := golden(tprint("convolve.%.%.a", na, nb));
        b := golden(tprint("convolve.%.%.b", na, nb));
        for mode: Dsp_Convolve_Mode.[.FULL, .SAME, .VALID] {
            name := tprint("correlate.%.%.%", na, nb, mode_name(mode));
            c := cross_correlate(a, b, mode);
            defer array_free(c);
            expect_close(c, golden(name), 0, 1.0e-12, name);
        }
        for mode: Dsp_Convolve_Mode.[.FULL, .VALID] {
            lags := correlation_lags(na, nb, mode);
            defer array_free(lags);
            want := golden(tprint("correlate.%.%.lags_%", na, nb, mode_name(mode)));
            require(lags.count == want.count);
            for lags expect(cast(float64) it == want[it_index]);
        }
    }
} @test

correlation_lags_follow_the_output :: (t: *Test) {
    // In SAME mode each value sits at its lag in the FULL output (SciPy's own correlation_lags is one off here
    // for even nb).
    for pair: [2] int.[.[4, 3], .[5, 4], .[10, 4], .[4, 6], .[3, 8]] {
        na, nb := pair[0], pair[1];
        a := NewArray(na, float64,, temp);
        for *a it.* = cast(float64) (it_index + 1);
        b := NewArray(nb, float64,, temp);
        for *b it.* = cast(float64) ((it_index + 1) * (it_index + 1));
        full := cross_correlate(a, b);
        defer array_free(full);
        same := cross_correlate(a, b, .SAME);
        defer array_free(same);
        lags := correlation_lags(na, nb, .SAME);
        defer array_free(lags);
        for same expect(it == full[lags[it_index] + nb - 1], tprint("% % point %", na, nb, it_index));
    }
} @test

find_lag_finds_known_shifts :: (t: *Test) {
    n := 2000;
    x := NewArray(n, float64,, temp);
    state: u64 = 99;
    for *x {
        state = state * 6364136223846793005 + 1442695040888963407;
        it.* = cast(float64) (state >> 11) / cast(float64) (1 << 53) - 0.5;
    }
    for shift: int.[0, 1, 37, -250, 999] {
        y := NewArray(n, float64,, temp);
        for i: 0..n - 1 if i - shift >= 0 && i - shift < n y[i] = x[i - shift];
        lag, refined := find_lag(x, y);
        expect(lag == shift, tprint("shift %: found %", shift, lag));
        expect(abs(refined - shift) < 0.5, tprint("shift %: refined %", shift, refined));
        limited := find_lag(x, y, max_lag = 100);
        if abs(shift) <= 100 expect(limited == shift);
        else expect(abs(limited) <= 100);
    }
    // A half-sample delay of a smooth pulse: the refined lag lands between samples.
    pulse := NewArray(64, float64,, temp);
    later := NewArray(64, float64,, temp);
    for i: 0..63 {
        pulse[i] = exp(-((i - 20.0) * (i - 20.0)) / 18);
        later[i] = exp(-((i - 25.5) * (i - 25.5)) / 18);
    }
    lag, refined := find_lag(pulse, later);
    expect(lag == 5 || lag == 6);
    expect(abs(refined - 5.5) < 0.05, tprint("refined %", refined));
} @test
