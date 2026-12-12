// Oscillators: pitch by zero crossings, exact phase, phase reset, frequency changes on their sample, the waveforms'
// values, and how much aliasing PolyBLEP removes, measured with a plain DFT.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "dsp";
#import,dir "synth_helpers";

// Upward zero crossings of a 1234.5 Hz wave over two seconds, interpolated between samples, give its frequency.
oscillator_frequency_by_zero_crossings :: (t: *Test) {
    RATE :: 48000.0;
    F :: 1234.5;
    for waveform: Dsp_Waveform.[.SINE, .SAW, .SQUARE, .TRIANGLE] {
        osc: Poly_Blep_Oscillator(float64);
        // Start a little after the crossing, so none falls on the first sample.
        init(*osc, RATE, F, waveform, phase = 0.6);
        first, last: float64 = -1;
        count := 0;
        previous := tick(*osc);
        for n: 1..cast(int) (2 * RATE) {
            x := tick(*osc);
            if previous < 0 && x >= 0 {
                at := (n - 1) + previous / (previous - x);
                if first < 0 first = at;
                last = at;
                count += 1;
            }
            previous = x;
        }
        measured := (count - 1) * RATE / (last - first);
        if !assert_that(abs(measured - F), less_than(0.01)) print("% measured % Hz\n", waveform, measured);
        expect_equal(count, 2469, tprint("% crossings", waveform)); // 2 s of 1234.5 Hz
    }
} @test

// With an increment a power of two, 375 Hz at 48 kHz being 1/128 a sample, the phase adds up exactly: the sine is
// sin(2π n / 128) to the last bit after a second, and the phase is back at 0 after each cycle.
oscillator_phase_is_exact :: (t: *Test) {
    osc: Poly_Blep_Oscillator(float64);
    init(*osc, 48000, 375, .SINE);
    expect_equal(osc.increment, 1.0 / 128);
    exact := true;
    for n: 0..47999 {
        x := tick(*osc);
        if x != sin(TAU64 * (n % 128) / 128.0) exact = false;
    }
    expect(exact, "the sine drifted from sin(2π n / 128)");
    expect_equal(osc.phase, 0.0);
    expect_equal(oscillator_frequency(osc), 375.0);
} @test

// reset moves the phase at once, wrapping it, and the next sample is from there.
oscillator_phase_reset :: (t: *Test) {
    osc: Poly_Blep_Oscillator(float64);
    init(*osc, 48000, 100, .SINE);
    for 1..77 tick(*osc);
    reset(*osc, 1.25);
    expect_equal(osc.phase, 0.25);
    expect_equal(tick(*osc), 1.0); // sin(π/2)
    set_waveform(*osc, .SAW);
    reset(*osc, 0.25);
    expect_equal(tick(*osc), -0.5); // 2 * 0.25 - 1, far from the jump
    reset(*osc, -0.125);
    expect_equal(osc.phase, 0.875);
} @test

// A frequency change between two ticks applies from the next sample, with the phase carried over: each sample is the
// sine of the phase summed from the increments, the first 100 at 375 Hz and the rest at 750 Hz.
oscillator_frequency_changes_on_its_sample :: (t: *Test) {
    osc: Poly_Blep_Oscillator(float64);
    init(*osc, 48000, 375, .SINE);
    phase := 0.0;
    exact := true;
    for n: 0..299 {
        if n == 100 set_frequency(*osc, 750);
        x := tick(*osc);
        if x != sin(TAU64 * phase) exact = false;
        phase += ifx n < 100 then 1.0 / 128 else 1.0 / 64;
        if phase >= 1 phase -= 1;
    }
    expect(exact, "the change didn't land on sample 100");
    // Above Nyquist is clamped to just under it.
    set_frequency(*osc, 30000);
    assert_that(osc.increment, less_than(0.5)); assert_that(osc.increment, greater_than(0.499));
    set_frequency(*osc, -5);
    expect_equal(osc.increment, 0.0);
} @test

// Away from the jumps and corners, each waveform is its naive shape.
oscillator_waveform_values :: (t: *Test) {
    value_at :: (waveform: Dsp_Waveform, phase: float64) -> float64 {
        osc: Poly_Blep_Oscillator(float64);
        init(*osc, 48000, 100, waveform, phase);
        return tick(*osc);
    }
    expect_equal(value_at(.SAW, 0.5), 0.0);
    expect_equal(value_at(.SAW, 0.75), 0.5);
    expect_equal(value_at(.SQUARE, 0.25), 1.0);
    expect_equal(value_at(.SQUARE, 0.75), -1.0);
    expect_equal(value_at(.TRIANGLE, 0.125), 0.5);
    expect_equal(value_at(.TRIANGLE, 0.5), 0.0);
    expect_equal(value_at(.TRIANGLE, 0.625), -0.5);
    expect_equal(value_at(.TRIANGLE, 0.875), -0.5);
    // At the jump the saw is halfway, as a band-limited step is.
    assert_that(abs(value_at(.SAW, 0)), less_than(1.0e-12));
    osc: Poly_Blep_Oscillator(float64);
    init(*osc, 48000, 100, .SQUARE);
    set_pulse_width(*osc, 0.25);
    reset(*osc, 0.5);
    expect_equal(tick(*osc), -1.0);
    reset(*osc, 0.125);
    expect_equal(tick(*osc), 1.0);
} @test

// The measurement that ACCURACY.md quotes. A 5 kHz wave at 48 kHz repeats every 48 samples, so a 960-point DFT puts every
// line, harmonic or alias, on a bin of 50 Hz. The true harmonics are 5, 10, 15 and 20 kHz; everything else is
// aliasing. PolyBLEP's saw has 12.7 dB less alias power than the naive saw above Nyquist/2 (12 kHz), where the aliases
// of harmonics just past Nyquist land and two-sample PolyBLEP helps least, and 34.5 dB less below it; the square
// 11.5 and 41.8 dB, and the triangle, whose naive aliases are already weak, 10.1 and 42.1 dB. The textbook PolyBLEP
// saw written separately in Python gives the saw's figures within 0.1 dB. The saw's fundamental is 0.31 dB under the ideal 2/π: PolyBLEP's
// correction is a gentle lowpass too.
oscillator_poly_blep_reduces_aliasing :: (t: *Test) {
    RATE :: 48000.0;
    N :: 960;
    BINS :: N / 2 + 1;
    HALF :: 241; // the first bin above 12 kHz

    // Power in bins from..to-1, leaving out DC and the harmonics, the multiples of 100 bins.
    alias_power :: (power: [] float64, from: int, to: int) -> float64 {
        sum: float64;
        for k: from..to - 1 if k % 100 != 0 sum += power[k];
        return sum;
    }

    naive := NewArray(N, float64,, temp);
    blep := NewArray(N, float64,, temp);
    for waveform: Dsp_Waveform.[.SAW, .SQUARE, .TRIANGLE] {
        for n: 0..N - 1 {
            p := 5000.0 * n / RATE;
            p -= floor(p);
            if waveform == {
                case .SAW; naive[n] = 2 * p - 1;
                case .SQUARE; naive[n] = ifx p < 0.5 then 1.0 else -1.0;
                case; naive[n] = ifx p < 0.25 then 4 * p else ifx p < 0.75 then 2 - 4 * p else 4 * p - 4;
            }
        }
        osc: Poly_Blep_Oscillator(float64);
        init(*osc, RATE, 5000, waveform);
        process(*osc, blep);
        p_naive := dft_power(naive, BINS);
        p_blep := dft_power(blep, BINS);
        above := decibels(alias_power(p_naive, HALF, BINS) / alias_power(p_blep, HALF, BINS));
        below := decibels(alias_power(p_naive, 1, HALF) / alias_power(p_blep, 1, HALF));
        print("    % at 5 kHz/48 kHz: alias power % dB below naive above 12 kHz, % dB below it\n", waveform, formatFloat(above, trailing_width = 1), formatFloat(below, trailing_width = 1));
        if waveform == {
            case .SAW;
                if !assert_that(above, greater_than(12)) || !assert_that(below, greater_than(33)) print("the saw's aliasing went down by % dB above 12 kHz and % below\n", above, below);
                // The fundamental's amplitude against a band-limited saw's, 2/π.
                amplitude := 2 * sqrt(p_blep[100]) / N;
                loss := decibels(4 / (PI64 * PI64)) - decibels(amplitude * amplitude);
                if !assert_that(loss, greater_than(0.2)) || !assert_that(loss, less_than(0.4)) print("the fundamental is % dB under 2/π\n", loss);
            case .SQUARE;
                if !assert_that(above, greater_than(11)) || !assert_that(below, greater_than(40)) print("the square's aliasing went down by % dB above 12 kHz and % below\n", above, below);
            case;
                if !assert_that(above, greater_than(9.5)) || !assert_that(below, greater_than(40)) print("the triangle's aliasing went down by % dB above 12 kHz and % below\n", above, below);
        }
    }
} @test
