// Linkwitz-Riley crossovers: a lowpass and a highpass at one frequency whose sum has a flat magnitude, for splitting
// a signal into bands that add back up. LR4, 24 dB an octave, is two Butterworth biquads in a row (Q 1/√2) on each
// side, and its sum is a second-order allpass; LR2, 12 dB an octave, is two first-order sections on each side, and
// its high band is turned upside down, as in every LR2 crossover, so that the sum is a first-order allpass and not a
// notch. Both bands are 6 dB down at the crossover.
//
// The sections are trapezoidal-integrated state-variable filters (Zavalishin's topology-preserving transform), so
// the frequency may move every sample. They are the bilinear transform of the analog filters, prewarped at the
// crossover: ACCURACY.md has the comparison with SciPy.

// A two-band Linkwitz-Riley crossover of order 2 or 4. For three or more bands, split again, and run the bands that
// don't go through the later split through a [tick_allpass] of its own at that frequency, so their phase matches.
// Nothing here allocates.
//
// ```jai
// #import "Math";
// x: Crossover(float64);
// init(*x, order = 4, frequency = 1000, rate = 48000);
// low, high := tick(*x, 1);
// // Through both bands and added up, an impulse keeps its energy: the sum is an allpass.
// ```
Crossover :: struct(T: Type = float32) {
    #assert T == float32 || T == float64 "dsp.Crossover: T is float32 or float64";
    order := 4;
    rate: float64;
    frequency: float64;
    // Coefficients: LR4 uses Simper's a1, a2, a3 and k; LR2 only G = g / (1 + g).
    a1: T;
    a2: T;
    a3: T;
    G: T;
    // State: three sections of two integrators. The first splits, the second makes the low band, the third the high.
    s: [3][2] T;
}

// Sets the order (2 or 4), the frequency in Hz and the rate, and clears the state.
init :: (x: *Crossover($T), order: int, frequency: float64, rate: float64) {
    assert(order == 2 || order == 4, "dsp.init: a Linkwitz-Riley crossover has order 2 or 4, not %", order);
    assert(rate == rate && rate > 0, "dsp.init: the crossover's rate must be above 0, not %", rate);
    x.order = order;
    x.rate = rate;
    set_frequency(x, frequency);
    reset(x);
}

// Moves the crossover frequency, clamped to between 1 Hz and just under half the rate, keeping the state. Doesn't
// allocate.
set_frequency :: (x: *Crossover($T), frequency: float64) {
    x.frequency = clamp(frequency, 1.0, 0.4999 * x.rate);
    g := tan(PI64 * x.frequency / x.rate);
    x.G = cast(T) (g / (1 + g));
    a1 := 1 / (1 + g * (g + LR_K));
    x.a1 = cast(T) a1;
    x.a2 = cast(T) (g * a1);
    x.a3 = cast(T) (g * g * a1);
}

// Clears the state.
reset :: (x: *Crossover) {
    for *x.s for *it.* it.* = 0;
}

// Splits one sample. `low + high` is `tick_allpass` of the same input. Doesn't allocate.
tick :: (x: *Crossover($T), sample: T) -> low: T, high: T {
    if x.order == 2 {
        l1 := one_pole(*x.s[0][0], x.G, sample);
        h1 := sample - l1;
        low := one_pole(*x.s[1][0], x.G, l1);
        high := h1 - one_pole(*x.s[2][0], x.G, h1);
        return low, -high;
    }
    first := svf(*x.s[0], x, sample);
    low := svf(*x.s[1], x, first.low).low;
    high := svf(*x.s[2], x, first.high).high;
    return low, high;
}

// What `low + high` would be, through one section: a first-order allpass for LR2, a second-order one for LR4, with
// the crossover's frequency. For the bands of a multi-band split that skip this crossover. Use a Crossover for it
// alone: this and [tick] share the first section's state. Doesn't allocate.
tick_allpass :: (x: *Crossover($T), sample: T) -> T {
    if x.order == 2 return 2 * one_pole(*x.s[0][0], x.G, sample) - sample;
    return sample - cast(T) (2 * LR_K) * svf(*x.s[0], x, sample).band;
}

// Splits `input` into `low` and `high`, which must be as long. `input` may be one of them. Doesn't allocate.
process :: (x: *Crossover($T), input: [] T, low: [] T, high: [] T) {
    assert(low.count == input.count && high.count == input.count, "dsp.process: input, low and high differ in length");
    for i: 0..input.count - 1 {
        l, h := tick(x, input[i]);
        low[i] = l;
        high[i] = h;
    }
}

#scope_file

LR_K :: 1.41421356237309504880; // 1 / Q for Q = 1/√2

// A trapezoidal one-pole lowpass with G = g / (1 + g), and its state.
one_pole :: inline (s: *$T, G: T, x: T) -> T {
    v := (x - s.*) * G;
    low := v + s.*;
    s.* = low + v;
    return low;
}

// Simper's state-variable filter at Q 1/√2, one sample: the lowpass, the bandpass (s / (s² + k s + 1), whose peak is
// 1/k) and the highpass.
Svf_Outputs :: struct(T: Type) { low: T; band: T; high: T; }

svf :: inline (s: *[2] $T, x: *Crossover(T), v0: T) -> Svf_Outputs(T) {
    v3 := v0 - s.*[1];
    v1 := x.a1 * s.*[0] + x.a2 * v3;
    v2 := s.*[1] + x.a2 * s.*[0] + x.a3 * v3;
    s.*[0] = 2 * v1 - s.*[0];
    s.*[1] = 2 * v2 - s.*[1];
    return .{ v2, v1, v0 - cast(T) LR_K * v1 - v2 };
}
