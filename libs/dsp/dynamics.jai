// Envelope followers: how loud a signal is, sample by sample, rising at an attack time and falling at a release time.

// What an [Envelope_Follower] follows: the peak, |x|, or the RMS, the square root of a running mean of x².
Dsp_Follower_Mode :: enum u8 {
    PEAK;
    RMS;
}

// Follows a signal's level with a one-pole smoother on |x| (PEAK) or x² (RMS), using the attack time while the level
// rises and the release time while it falls. A time is the time constant: a step from 0 to 1 reaches 1 - 1/e, 63.2%,
// after the attack time, and a fall to 0 reaches 1/e after the release time (for RMS, these hold for the mean square).
// Nothing here allocates. The zero value follows instantly, with both times 0.
//
// RMS with a fast attack and a slow release reads a sine near its peak, not its RMS, because the mean square climbs on
// each crest and hardly falls between them: 0.47 for a sine of peak 0.5 at 5 and 100 ms, not 0.354. For a level meter
// or a compressor's RMS detector, give `rms_window_ms` (10 to 50 ms is usual). The mean square is then averaged
// symmetrically over that time constant, and attack and release act on its square root.
//
// ```jai
// #import "Math";
// f: Envelope_Follower;
// init(*f, sample_rate = 1000, attack_ms = 10, release_ms = 100);
// level: float;
// for 1..10 level = tick(*f, 1); // 10 samples, one attack time
// assert(abs(level - (1 - exp(-1.0))) < 1.0e-5);
// ```
Envelope_Follower :: struct(T: Type = float32) {
    #assert(T == float32 || T == float64, "dsp.Envelope_Follower: T is float32 or float64");
    mode: Dsp_Follower_Mode;
    attack: T; // the smoother's coefficient while rising, exp(-1 / attack time in samples)
    release: T; // and while falling
    state: T; // the level, or the mean square for RMS without a window
    window: T; // RMS with a window: the mean square's coefficient, exp(-1 / window in samples); 0 for no window
    mean_square: T; // RMS with a window: the mean square
}

// Sets the mode and times, with the level at 0. A time of 0 follows at once. `rms_window_ms` is for `.RMS` only.
init :: (f: *Envelope_Follower($T), sample_rate: float64, attack_ms: float64, release_ms: float64, mode := Dsp_Follower_Mode.PEAK, rms_window_ms: float64 = 0) {
    f.mode = mode;
    set_times(f, sample_rate, attack_ms, release_ms);
    f.window = ifx mode == .RMS then cast(T) time_coefficient(rms_window_ms, sample_rate) else 0;
    reset(f);
}

// Changes the attack and release times, in milliseconds, keeping the level.
set_times :: (f: *Envelope_Follower($T), sample_rate: float64, attack_ms: float64, release_ms: float64) {
    assert(sample_rate > 0, "dsp.set_times: the sample rate must be above 0, not %", sample_rate);
    f.attack = cast(T) time_coefficient(attack_ms, sample_rate);
    f.release = cast(T) time_coefficient(release_ms, sample_rate);
}

// Sets the level, as a level even for RMS.
reset :: (f: *Envelope_Follower($T), level: T = 0) {
    windowed := f.window > 0;
    f.state = ifx f.mode == .RMS && !windowed then level * level else level;
    f.mean_square = level * level;
}

// Takes one sample and returns the level after it. Doesn't allocate.
tick :: (f: *Envelope_Follower($T), x: T) -> T {
    v := ifx f.mode == .RMS then x * x else abs(x);
    if f.window > 0 {
        f.mean_square = v + f.window * (f.mean_square - v);
        v = sqrt(f.mean_square);
        c := ifx v > f.state then f.attack else f.release;
        f.state = v + c * (f.state - v);
        return f.state;
    }
    c := ifx v > f.state then f.attack else f.release;
    f.state = v + c * (f.state - v);
    if f.mode == .RMS return sqrt(f.state);
    return f.state;
}

// Writes the level after each sample of `input` to `levels`, which may be `input` itself and must be as long.
// Doesn't allocate.
process :: (f: *Envelope_Follower($T), input: [] T, levels: [] T) {
    assert(levels.count >= input.count, "dsp.process: levels holds % samples, input %", levels.count, input.count);
    for input levels[it_index] = tick(f, it);
}

#scope_file

time_coefficient :: (ms: float64, sample_rate: float64) -> float64 {
    if ms <= 0 return 0;
    return exp(-1000.0 / (ms * sample_rate));
}
