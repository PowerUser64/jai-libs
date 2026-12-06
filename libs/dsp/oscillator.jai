// Oscillators: sine, and saw, square and triangle made band-limited with PolyBLEP and PolyBLAMP.
//
// A naive saw, `2 * phase - 1`, jumps once a cycle, and the jump's harmonics run past Nyquist and fold back as
// inharmonic aliases. PolyBLEP (Välimäki and Huovilainen, "Antialiasing oscillators in subtractive synthesis", IEEE
// Signal Processing Magazine, 2007) adds a two-sample polynomial residual around each jump, the difference between a
// band-limited step and the naive one, which removes most of that energy for almost no work. Its integral, PolyBLAMP
// (Esqueda, Välimäki and Bilbao, 2016), does the same for the corners of a triangle. Both are written here from those
// papers' definitions: with x the distance from the jump in samples, the residual of a unit step is
// `x - x²/2 - 1/2` for 0 <= x < 1 and `x²/2 + x + 1/2` for -1 < x < 0, and of a unit change of slope `(1 - |x|)³/6`.

// The shape a [Poly_Blep_Oscillator] makes. Each starts its cycle at phase 0:
//
// - SINE: `sin(2π phase)`.
// - SAW: rising from -1 to 1, falling back at phase 0.
// - SQUARE: 1 for phase below `pulse_width`, then -1.
// - TRIANGLE: in step with the sine: 0 at phase 0, 1 at 1/4, -1 at 3/4.
Dsp_Waveform :: enum u8 {
    SINE;
    SAW;
    SQUARE;
    TRIANGLE;
}

// An oscillator of one [Dsp_Waveform], producing samples of type `T`, `float32` or `float64`, between -1 and 1. Its
// phase and increment are kept in `float64` whatever `T` is, so the pitch doesn't drift over a long note.
//
// [set_frequency] and [set_waveform] take effect at the next [tick], so a change between two ticks lands on its
// sample. Nothing here allocates. The zero value is silent until [init] gives it a sample rate.
//
// ```jai
// osc: Poly_Blep_Oscillator;
// init(*osc, sample_rate = 48000, frequency = 375, waveform = .SAW);
// block: [128] float;
// process(*osc, block);            // one cycle of 375 Hz is exactly 128 samples
// assert(osc.phase == 0);
// ```
Poly_Blep_Oscillator :: struct (T: Type = float32) {
    #assert(T == float32 || T == float64, "dsp.Poly_Blep_Oscillator: T is float32 or float64");
    waveform: Dsp_Waveform;
    phase: float64;                 // where the next sample falls in the cycle, from 0 up to 1
    increment: float64;             // phase per sample: frequency / sample_rate, from 0 up to 1/2
    pulse_width: float64 = 0.5;     // SQUARE's high part of each cycle, from 0.01 to 0.99
    sample_rate: float64;
}

// Starts an oscillator at `phase`, from 0 up to 1, with a frequency in Hz. See [set_frequency] for the range.
init :: (osc: *Poly_Blep_Oscillator, sample_rate: float64, frequency: float64, waveform := Dsp_Waveform.SINE, phase: float64 = 0) {
    assert(sample_rate > 0, "dsp.init: the oscillator's sample rate must be above 0, not %", sample_rate);
    osc.sample_rate = sample_rate;
    osc.waveform = waveform;
    set_frequency(osc, frequency);
    reset(osc, phase);
}

// Sets the frequency in Hz from the next sample on, keeping the phase, so the waveform carries on without a jump. It's
// clamped to 0 up to just under half the sample rate, where PolyBLEP's two-sample corrections would overlap.
set_frequency :: (osc: *Poly_Blep_Oscillator, frequency: float64) {
    if osc.sample_rate <= 0 return;
    osc.increment = clamp(frequency / osc.sample_rate, 0.0, MAX_INCREMENT);
}

// The frequency in Hz, as [set_frequency] left it after clamping.
oscillator_frequency :: (osc: Poly_Blep_Oscillator) -> float64 {
    return osc.increment * osc.sample_rate;
} @UseResult

// Changes the waveform from the next sample on, keeping the phase.
set_waveform :: (osc: *Poly_Blep_Oscillator, waveform: Dsp_Waveform) {
    osc.waveform = waveform;
}

// Sets SQUARE's high part of each cycle, from 0.01 to 0.99; 0.5 is a square wave.
set_pulse_width :: (osc: *Poly_Blep_Oscillator, width: float64) {
    osc.pulse_width = clamp(width, 0.01, 0.99);
}

// Moves the phase to `phase`, wrapped into 0 up to 1, as for a note's start or hard sync. The jump this makes isn't
// band-limited, so reset where the waveform is near its starting value, or at a note's start.
reset :: (osc: *Poly_Blep_Oscillator, phase: float64 = 0) {
    osc.phase = phase - floor(phase);
    if osc.phase >= 1 osc.phase = 0;
}

// The next sample, from -1 to 1 (PolyBLEP's correction can overshoot the naive shape slightly, as a band-limited
// wave does). Doesn't allocate.
tick :: (osc: *Poly_Blep_Oscillator($T)) -> T {
    t := osc.phase;
    dt := osc.increment;
    value: float64 = ---;
    if osc.waveform == {
        case .SINE;
            value = sin(TAU64 * t);
        case .SAW;
            value = 2 * t - 1;
            value -= 2 * poly_blep(t, dt);                  // the fall of 2 at phase 0
        case .SQUARE;
            pw := osc.pulse_width;
            value = ifx t < pw then 1.0 else -1.0;
            value += 2 * poly_blep(t, dt);                  // the rise of 2 at phase 0
            value -= 2 * poly_blep(t - pw, dt);             // the fall at pulse_width
        case .TRIANGLE;
            if t < 0.25      value = 4 * t;
            else if t < 0.75 value = 2 - 4 * t;
            else             value = 4 * t - 4;
            // The slope, 4 a cycle, so 4 dt a sample, turns down by 8 dt at 1/4 and up by 8 dt at 3/4.
            value -= 8 * dt * poly_blamp(t - 0.25, dt);
            value += 8 * dt * poly_blamp(t - 0.75, dt);
        case;
            value = 0;
    }
    osc.phase = t + dt;
    if osc.phase >= 1 osc.phase -= 1;
    return cast(T) value;
}

// Fills `out` with the next `out.count` samples. Doesn't allocate.
process :: (osc: *Poly_Blep_Oscillator($T), out: [] T) {
    for * out it.* = tick(osc);
}

#scope_module

MAX_INCREMENT :: 0.4999;

// Wraps a distance in phase into -1/2 up to 1/2.
wrap_half :: inline (d: float64) -> float64 {
    if d < -0.5 return d + 1;
    if d >= 0.5 return d - 1;
    return d;
}

// PolyBLEP: the residual of a unit step at phase distance `d` from the sample, in a cycle `dt` per sample.
poly_blep :: inline (d: float64, dt: float64) -> float64 {
    d = wrap_half(d);
    if d >= 0 && d < dt {
        x := d / dt;
        return x - x * x * 0.5 - 0.5;
    }
    if d < 0 && d > -dt {
        x := d / dt;
        return x * x * 0.5 + x + 0.5;
    }
    return 0;
}

// PolyBLAMP: the residual, in samples, of a unit change of slope per sample at phase distance `d`.
poly_blamp :: inline (d: float64, dt: float64) -> float64 {
    d = wrap_half(d);
    if d > -dt && d < dt {
        y := 1 - abs(d) / dt;
        return y * y * y / 6.0;
    }
    return 0;
}
