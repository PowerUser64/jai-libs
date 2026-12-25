// A Moog-style ladder lowpass: four one-pole lowpasses in a row with the output fed back, negated, to the input,
// which makes the resonance. Each pole is trapezoidal-integrated and the feedback is solved for within the sample
// (Zavalishin, "The Art of VA Filter Design", 2018, chapter 5: the topology-preserving transform), so the cutoff and
// resonance may move every sample, and the filter is exactly the bilinear transform of the analog ladder, prewarped
// at the cutoff. Mixing the poles' outputs gives the other modes (chapter 5.6).
//
// The ladder here is linear: no saturation, so loud input and full resonance don't soften as an analog one's do.
// With `resonance` 1 it oscillates for ever, at the cutoff. At `resonance` r the lowpass passes DC at 1 / (1 + 4r),
// as the analog circuit does.

// What a [Ladder] gives. L is one pole's lowpass, 1 / (1 + s/ωc); each mode is a polynomial in it, through the
// feedback loop.
Dsp_Ladder_Mode :: enum u8 {
    LOWPASS_24; // L⁴
    LOWPASS_12; // L²
    BANDPASS_12; // 2 (L - L²): at the cutoff, 1 without resonance
    HIGHPASS_12; // (1 - L)²
    HIGHPASS_24; // (1 - L)⁴
}

// A ladder filter. `set_cutoff`, `set_resonance` and `set_mode` may be called every sample. Nothing here allocates.
//
// ```jai
// #import "Math";
// f: Ladder(float64);
// init(*f, .LOWPASS_24, cutoff = 1000, rate = 48000, resonance = 0.5);
// y: float64;
// for 1..48000 y = tick(*f, 1);
// assert(abs(y - 1 / cast(float64) 3) < 1.0e-9); // DC through resonance 0.5: 1 / (1 + 2)
// ```
Ladder :: struct(T: Type = float32) {
    #assert T == float32 || T == float64 "dsp.Ladder: T is float32 or float64";
    mode: Dsp_Ladder_Mode;
    rate: float64;
    cutoff: float64;
    resonance: float64; // From 0 to 1; the feedback is 4 times it
    G: T; // g / (1 + g), with g = tan(π cutoff / rate)
    k: T;
    s: [4] T; // The poles' states
}

// Sets the mode, cutoff (Hz), rate and resonance (0 to 1), and clears the state.
init :: (f: *Ladder($T), mode: Dsp_Ladder_Mode, cutoff: float64, rate: float64, resonance: float64 = 0.0) {
    assert(rate == rate && rate > 0, "dsp.init: the ladder's rate must be above 0, not %", rate);
    f.mode = mode;
    f.rate = rate;
    set_resonance(f, resonance);
    set_cutoff(f, cutoff);
    reset(f);
}

// Moves the cutoff, clamped to between 1 Hz and just under half the rate, keeping the state. Doesn't allocate.
set_cutoff :: (f: *Ladder($T), cutoff: float64) {
    f.cutoff = clamp(cutoff, 1.0, 0.4999 * f.rate);
    g := tan(PI64 * f.cutoff / f.rate);
    f.G = cast(T) (g / (1 + g));
}

// Sets the resonance, clamped to 0 to 1, keeping the state. Doesn't allocate.
set_resonance :: (f: *Ladder($T), resonance: float64) {
    f.resonance = clamp(resonance, 0.0, 1.0);
    f.k = cast(T) (4 * f.resonance);
}

// Changes the mode, keeping the state.
set_mode :: (f: *Ladder, mode: Dsp_Ladder_Mode) {
    f.mode = mode;
}

// Clears the state.
reset :: (f: *Ladder) {
    for *f.s it.* = 0;
}

// Filters one sample. Doesn't allocate.
tick :: (f: *Ladder($T), x: T) -> T {
    G := f.G;
    b := 1 - G; // Each pole is y = G u + (1 - G) s
    // The output of the four poles is G⁴ u + S, with S from the states; u = x - k y4 then gives y4 at once.
    S := b * (((G * f.s[0] + f.s[1]) * G + f.s[2]) * G + f.s[3]);
    G4 := G * G * G * G;
    y4 := (G4 * x + S) / (1 + f.k * G4);
    u := x - f.k * y4;
    y1 := pole(*f.s[0], G, u);
    y2 := pole(*f.s[1], G, y1);
    y3 := pole(*f.s[2], G, y2);
    y4 = pole(*f.s[3], G, y3);
    if f.mode == {
        case .LOWPASS_12; return y2;
        case .BANDPASS_12; return 2 * (y1 - y2);
        case .HIGHPASS_12; return u - 2 * y1 + y2;
        case .HIGHPASS_24; return u - 4 * y1 + 6 * y2 - 4 * y3 + y4;
    }
    return y4;
}

// Filters `input` into `output`, which must be as long; they may be the same. Doesn't allocate.
process :: (f: *Ladder($T), input: [] T, output: [] T) {
    assert(output.count == input.count, "dsp.process: output holds % samples, input %", output.count, input.count);
    for input output[it_index] = tick(f, it);
}

// Filters `buffer` in place.
process :: (f: *Ladder($T), buffer: [] T) {
    process(f, buffer, buffer);
}

#scope_file

pole :: inline (s: *$T, G: T, u: T) -> T {
    v := (u - s.*) * G;
    y := v + s.*;
    s.* = y + v;
    return y;
}
