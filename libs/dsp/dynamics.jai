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
// ```jai
// #import "Math";
// f: Envelope_Follower;
// init(*f, sample_rate = 1000, attack_ms = 10, release_ms = 100);
// level: float;
// for 1..10 level = tick(*f, 1);          // 10 samples, one attack time
// assert(abs(level - (1 - exp(-1.0))) < 1.0e-5);
// ```
Envelope_Follower :: struct (T: Type = float32) {
    #assert(T == float32 || T == float64, "dsp.Envelope_Follower: T is float32 or float64");
    mode: Dsp_Follower_Mode;
    attack: T;              // the smoother's coefficient while rising, exp(-1 / attack time in samples)
    release: T;             // and while falling
    state: T;               // the level, or the mean square for RMS
}

// Sets the mode and times, with the level at 0. A time of 0 follows at once.
init :: (f: *Envelope_Follower, sample_rate: float64, attack_ms: float64, release_ms: float64, mode := Dsp_Follower_Mode.PEAK) {
    f.mode = mode;
    set_times(f, sample_rate, attack_ms, release_ms);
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
    f.state = ifx f.mode == .RMS then level * level else level;
}

// Takes one sample and returns the level after it. Doesn't allocate.
tick :: (f: *Envelope_Follower($T), x: T) -> T {
    v := ifx f.mode == .RMS then x * x else abs(x);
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
