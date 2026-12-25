// Dynamics: envelope followers, which say how loud a signal is, sample by sample, and the processors built on them: a
// compressor, a brick-wall limiter, and a gate that is also an expander.
//
// The compressor's gain computer is the soft-knee curve of Giannoulis, Massberg and Reiss, "Digital dynamic range
// compressor design: a tutorial and analysis", JAES 60(6), 2012, eq. 4. The limiter's gain is a running minimum over
// the lookahead followed by a moving average of the same length, which can't let a sample through above the ceiling.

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
// A window leaves a ripple at twice the signal's frequency: for a sine of frequency f, with window time constant w in
// seconds, the mean square swings by about a = 1 / sqrt(1 + (4 pi f w)^2) of itself, and once settled the level stays
// between RMS sqrt(1 - a) and RMS sqrt(1 + a), whatever the attack and release, which choose where in that range it
// sits. So 1 kHz through 50 ms reads within 0.08% of the RMS, and 100 Hz through 10 ms only within 4%.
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
    #assert T == float32 || T == float64 "dsp.Envelope_Follower: T is float32 or float64";
    mode: Dsp_Follower_Mode;
    attack: T; // the smoother's coefficient while rising, exp(-1 / attack time in samples)
    release: T; // and while falling
    state: T; // the level, or the mean square for RMS without a window
    rms_window_ms: float64; // RMS only: the mean square's time constant; 0 for no window
    window: T; // The coefficient for that, exp(-1 / window in samples)
    mean_square: T; // RMS with a window: the mean square
}

// Sets the mode and times, with the level at 0. A time of 0 follows at once. `rms_window_ms` is for `.RMS` only.
init :: (f: *Envelope_Follower($T), sample_rate: float64, attack_ms: float64, release_ms: float64, mode := Dsp_Follower_Mode.PEAK, rms_window_ms: float64 = 0) {
    f.mode = mode;
    f.rms_window_ms = rms_window_ms;
    set_times(f, sample_rate, attack_ms, release_ms);
    reset(f);
}

// Changes the sample rate and the attack and release times, in milliseconds, keeping the level and `rms_window_ms`.
set_times :: (f: *Envelope_Follower($T), sample_rate: float64, attack_ms: float64, release_ms: float64) {
    assert(sample_rate == sample_rate && sample_rate > 0, "dsp.set_times: the sample rate must be above 0, not %", sample_rate);
    f.attack = cast(T) time_coefficient(attack_ms, sample_rate);
    f.release = cast(T) time_coefficient(release_ms, sample_rate);
    f.window = ifx f.mode == .RMS then cast(T) time_coefficient(f.rms_window_ms, sample_rate) else 0;
}

// Sets the level, as a level even for RMS.
reset :: (f: *Envelope_Follower($T), level: T = 0) {
    windowed := f.window > 0;
    f.state = ifx f.mode == .RMS && !windowed then level * level else level;
    f.mean_square = level * level;
}

// The largest size a follower takes in: 1e15, or 300 dB over full scale, whose square a float32 still holds.
FOLLOWER_LIMIT :: 1.0e15;

// Takes one sample and returns the level after it. A NaN counts as 0, and a sample larger than [FOLLOWER_LIMIT],
// infinity too, as that. Doesn't allocate.
tick :: (f: *Envelope_Follower($T), x: T) -> T {
    // A NaN counts as 0 and anything beyond FOLLOWER_LIMIT, infinity too, as that, so the state stays a number.
    a := abs(x);
    if !(a == a) a = 0;
    if a > FOLLOWER_LIMIT a = FOLLOWER_LIMIT;
    v := ifx f.mode == .RMS then a * a else a;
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

// The gain in decibels, 0 or below, that a compressor's curve gives a level in decibels: nothing below the knee, the
// ratio above it, and across a knee `knee_db` wide, centred on the threshold, a parabola that joins the two. A
// `ratio` of 1 does nothing, and a very large one limits. This is eq. 4 of Giannoulis, Massberg and Reiss (2012),
// less the input.
//
// ```jai
// assert(compressor_gain_db(-10, threshold_db = -20, ratio = 4) == -7.5);     // 10 dB over, 4:1: 2.5 dB over
// assert(compressor_gain_db(-20, threshold_db = -20, ratio = 4, knee_db = 0) == 0);
// assert(compressor_gain_db(-20, threshold_db = -20, ratio = 4, knee_db = 8) == -0.75); // Half of 1 dB at the middle
// ```
compressor_gain_db :: (level_db: float64, threshold_db: float64, ratio: float64, knee_db: float64 = 0.0) -> float64 {
    over := level_db - threshold_db;
    slope := 1 / max(ratio, 1.0) - 1;
    if knee_db > 0 {
        if 2 * abs(over) <= knee_db {
            x := over + knee_db / 2;
            return slope * x * x / (2 * knee_db);
        }
    }
    if over > 0 return slope * over;
    return 0;
} @UseResult

// A feed-forward compressor: an [Envelope_Follower] reads the level of its key, which is the input or a sidechain,
// [compressor_gain_db] turns the level into a gain, and the make-up gain is added. Attack and release are the
// follower's: its level rises to 63% of a step in the attack time. Give the follower `.RMS` and `rms_window_ms` for
// an RMS compressor.
//
// The threshold, ratio, knee and make-up may be changed at any sample; set_times changes attack and release. With a
// lookahead, the audio is delayed and the key isn't, so the gain can come down before a transient arrives: report
// [compressor_latency] to the host. [init] allocates only for a lookahead, and [close] frees it; nothing else
// allocates.
//
// Channels are linked: [process_channels] takes the largest |x| of all channels, or of all sidechain channels, as the
// key, and gives every channel the same gain, so the stereo image doesn't move.
//
// A NaN in the key counts as 0, and a key above 1000 (60 dB over full scale), infinity too, as 1000: one wild sample
// pulls the gain down only as far as such a level does, and it comes back at the release time. The audio itself
// passes as it is.
//
// ```jai
// #import "Math";
// c: Compressor;
// init(*c, sample_rate = 48000, attack_ms = 0, release_ms = 0); // An instant follower, to show the curve
// c.threshold_db = -20;
// c.ratio = 4;
// c.knee_db = 0;
// y := tick(*c, 1);             // 0 dB in, 20 dB over: 5 dB over out
// assert(abs(amplitude_to_db(y) + 15) < 1.0e-4);
// ```
Compressor :: struct(T: Type = float32) {
    #assert T == float32 || T == float64 "dsp.Compressor: T is float32 or float64";
    threshold_db: float64 = -20;
    ratio: float64 = 4; // 1 does nothing; below 1 counts as 1
    knee_db: float64 = 6; // The soft knee's width; 0 is a hard knee
    makeup_db: float64;
    detector: Envelope_Follower(T);
    gain_db: float64; // What the curve took off at the last sample, 0 or below, without the make-up: for a meter
    lookahead: int; // In samples
    // Private: the level under which the curve does nothing, and the make-up as a gain, with the settings they were
    // worked out from, so that a quiet passage costs no log or exp.
    quiet_level: float64;
    quiet_for: [2] float64 = .[NOT_YET, NOT_YET]; // threshold_db and knee_db
    makeup: float64 = 1;
    makeup_for: float64;
    delays: [] Delay_Line(T); // One per channel, with a lookahead
    allocator: Allocator;
}

// Sets the times, the detector and the channels, and clears the state. `detector` and `rms_window_ms` are the
// [Envelope_Follower]'s. A `lookahead_ms` above 0 allocates a delay for each of `channels` from `context.allocator`:
// call [close] then. Calling it again frees the old delays first.
init :: (c: *Compressor($T), sample_rate: float64, attack_ms: float64 = 5.0, release_ms: float64 = 100.0, detector := Dsp_Follower_Mode.PEAK, rms_window_ms: float64 = 0.0, channels := 1, lookahead_ms: float64 = 0.0) {
    assert(sample_rate == sample_rate && sample_rate > 0, "dsp.init: the compressor's sample rate must be above 0, not %", sample_rate);
    assert(channels >= 1, "dsp.init: a compressor needs 1 channel or more, not %", channels);
    close(c);
    init(*c.detector, sample_rate, attack_ms, release_ms, detector, rms_window_ms);
    c.lookahead = cast(int) (max(lookahead_ms, 0.0) * 0.001 * sample_rate + 0.5);
    if c.lookahead > 0 {
        c.allocator = context.allocator;
        c.delays = NewArray(channels, Delay_Line(T));
        for *c.delays init(it, c.lookahead);
    }
} @Opens

// Frees the lookahead's delays. Safe twice and on a zero value. The settings stay.
close :: (c: *Compressor) {
    if c.delays.data {
        push_allocator(c.allocator);
        for *c.delays close(it);
        array_free(c.delays);
    }
    c.delays = .[];
    c.lookahead = 0;
}

// Clears the level, the meter and the lookahead's delays, keeping the settings.
reset :: (c: *Compressor) {
    reset(*c.detector);
    c.gain_db = 0;
    for *c.delays reset(it);
}

// Changes attack and release, keeping the level.
set_times :: (c: *Compressor, sample_rate: float64, attack_ms: float64, release_ms: float64) {
    set_times(*c.detector, sample_rate, attack_ms, release_ms);
}

// How many samples late the output is: the lookahead.
compressor_latency :: (c: Compressor) -> int {
    return c.lookahead;
} @UseResult

// Takes one sample of the key and returns the linear gain for it, make-up included. For linking channels yourself:
// give it the largest |x| of them, and multiply each by the gain. This doesn't apply the lookahead. Doesn't allocate.
tick_gain :: (c: *Compressor($T), key: T) -> T {
    k := dynamics_key(key);
    level := cast(float64) tick(*c.detector, k);
    if !(c.quiet_for[0] == c.threshold_db && c.quiet_for[1] == c.knee_db) {
        c.quiet_for[0], c.quiet_for[1] = c.threshold_db, c.knee_db;
        c.quiet_level = exp((c.threshold_db - 0.5 * max(c.knee_db, 0.0)) * (LN_10 / 20));
    }
    if !(c.makeup_for == c.makeup_db) {
        c.makeup_for = c.makeup_db;
        c.makeup = exp(c.makeup_db * (LN_10 / 20));
    }
    if level <= c.quiet_level {
        c.gain_db = 0;
        return cast(T) c.makeup;
    }
    level_db := 20 * log(level) / LN_10;
    c.gain_db = compressor_gain_db(level_db, c.threshold_db, c.ratio, c.knee_db);
    return cast(T) exp((c.gain_db + c.makeup_db) * (LN_10 / 20));
}

// Compresses one sample of a single channel, keyed by itself. Doesn't allocate.
tick :: (c: *Compressor($T), x: T) -> T {
    return tick(c, x, x);
}

// Compresses one sample of a single channel, keyed by `key`, as from a sidechain. Doesn't allocate.
tick :: (c: *Compressor($T), x: T, key: T) -> T {
    g := tick_gain(c, key);
    if c.lookahead > 0 return tick(*c.delays[0], x, c.lookahead) * g;
    return x * g;
}

// Compresses `input` into `output`, which must be as long; they may be the same. With `sidechain`, as long too, that
// is the key. Doesn't allocate.
process :: (c: *Compressor($T), input: [] T, output: [] T, sidechain: [] T = .[]) {
    assert(output.count == input.count, "dsp.process: output holds % samples, input %", output.count, input.count);
    if sidechain.count {
        assert(sidechain.count == input.count, "dsp.process: the sidechain holds % samples, input %", sidechain.count, input.count);
        for input output[it_index] = tick(c, it, sidechain[it_index]);
    } else {
        for input output[it_index] = tick(c, it, it);
    }
}

// Compresses channels in place, linked: the key is the largest |x| of `channels`, or of `sidechain` if it has any
// channels. Every channel, and every sidechain channel, must be as long as the first. With a lookahead, there may be
// no more channels than [init] was given. Doesn't allocate.
process_channels :: (c: *Compressor($T), channels: [] [] T, sidechain: [] [] T = .[]) {
    if !channels.count return;
    assert(c.lookahead == 0 || channels.count <= c.delays.count, "dsp.process_channels: % channels, but init was given %", channels.count, c.delays.count);
    frames := channels[0].count;
    for channels assert(it.count == frames, "dsp.process_channels: channel % holds % samples, channel 0 %", it_index, it.count, frames);
    for sidechain assert(it.count == frames, "dsp.process_channels: sidechain channel % holds % samples, not %", it_index, it.count, frames);
    keys := ifx sidechain.count then sidechain else channels;
    for i: 0..frames - 1 {
        key: T = 0;
        for keys {
            a := abs(it[i]);
            if a > key key = a;
        }
        g := tick_gain(c, key);
        if c.lookahead > 0 {
            for channels it[i] = tick(*c.delays[it_index], it[i], c.lookahead) * g;
        } else {
            for channels it[i] *= g;
        }
    }
}

// The largest sample a [Limiter] takes in, in size: 1e15, or 300 dB over full scale.
LIMITER_INPUT_LIMIT :: 1.0e15;

// A brick-wall limiter with a lookahead: no sample of the output is above the ceiling, in size, whatever the input.
//
// Each sample's key, the largest |x| of all channels, asks for the gain `ceiling / key` (or 1). The gain is held at
// the smallest asked for over the lookahead and the sample itself, released towards 1 with a one-pole of
// `release_ms`, and then averaged over as many samples. The audio is delayed by the lookahead, so the gain comes
// down in a straight line over the lookahead before a peak and is at or under what the peak needs when it passes.
// A final clamp removes what rounding leaves, at most a unit in the last place of a float64, and the limiter keeps the
// most it took off in `largest_trim`.
//
// With `true_peak`, the key also has the peaks between samples, from 4-times oversampling by a 48-tap windowed
// sinc, so that the signal after a converter or a resampler stays under the ceiling too; that adds 6 samples of
// latency. It estimates: ACCURACY.md says by how much it can read too low. The samples themselves stay under the
// ceiling either way.
//
// Input that isn't a number comes out as 0, and samples larger than [LIMITER_INPUT_LIMIT], 1e15 or 300 dB over full
// scale, infinities too, are taken as that size: they come out at or under the ceiling, with their sign, or as 0
// where the gain they need, 1e-15 or less, is lost in the rounding of the moving average.
//
// [init] allocates the delays and the running minimum; [close] frees them. Nothing else allocates.
//
// ```jai
// #import "Math";
// l: Limiter;
// init(*l, sample_rate = 48000, ceiling_db = -1, lookahead_ms = 1);
// defer close(*l);
// block: [480] float;
// for *block it.* = ifx it_index == 200 then 4.0 else 0.5;
// process(*l, block);
// for block assert(abs(it) <= db_to_amplitude(-1.0));
// ```
Limiter :: struct(T: Type = float32) {
    #assert T == float32 || T == float64 "dsp.Limiter: T is float32 or float64";
    ceiling: T = 1; // Linear: set it with set_ceiling_db
    true_peak: bool;
    lookahead: int; // In samples, 1 or more
    release: float64; // The release one-pole's coefficient
    gain: float64 = 1; // The gain applied to the last sample, for a meter
    largest_trim: float64; // The most the final clamp has taken off a sample since init or reset, relative to the ceiling

    delays: [] Delay_Line(T); // One per channel
    // The running minimum: a queue of (time, gain) with gains rising from front to back, in a ring.
    queue_gain: [] float64;
    queue_time: [] int;
    queue_front: int;
    queue_count: int;
    // The moving average: the last lookahead + 1 released gains, in a ring, and their sum.
    window: [] float64;
    window_position: int;
    window_sum: float64;
    asked: [] float64; // The gains asked for over the last lookahead + 1 samples, in the same ring as `window`
    released: float64 = 1;
    now: int;
    // True peak: each channel's last 12 samples, and the largest peak between samples in the last interval.
    history: [] T;
    history_position: int;
    last_between: float64;
    between_now: float64;
    taps: [3][TRUE_PEAK_TAPS] float64;
    allocator: Allocator;
}

// Sets the ceiling, lookahead, release and channels, allocates from `context.allocator`, and clears the state. A
// lookahead under 1 sample is 1. Calling it again frees the old buffers first.
init :: (l: *Limiter($T), sample_rate: float64, ceiling_db: float64 = -0.3, lookahead_ms: float64 = 5.0, release_ms: float64 = 50.0, channels := 1, true_peak := false) {
    assert(sample_rate == sample_rate && sample_rate > 0, "dsp.init: the limiter's sample rate must be above 0, not %", sample_rate);
    assert(channels >= 1, "dsp.init: a limiter needs 1 channel or more, not %", channels);
    close(l);
    l.allocator = context.allocator;
    l.true_peak = true_peak;
    set_ceiling_db(l, ceiling_db);
    set_release(l, sample_rate, release_ms);
    l.lookahead = max(1, cast(int) (max(lookahead_ms, 0.0) * 0.001 * sample_rate + 0.5));
    l.delays = NewArray(channels, Delay_Line(T));
    for *l.delays init(it, limiter_latency(l));
    l.queue_gain = NewArray(l.lookahead + 2, float64);
    l.queue_time = NewArray(l.lookahead + 2, int);
    l.window = NewArray(l.lookahead + 1, float64);
    l.asked = NewArray(l.lookahead + 1, float64);
    if true_peak {
        l.history = NewArray(channels * TRUE_PEAK_TAPS, T);
        l.taps = true_peak_taps();
    }
    reset(l);
} @Opens

// Frees the buffers. Safe twice and on a zero value.
close :: (l: *Limiter) {
    if l.window.data {
        push_allocator(l.allocator);
        for *l.delays close(it);
        array_free(l.delays);
        array_free(l.queue_gain);
        array_free(l.queue_time);
        array_free(l.window);
        array_free(l.asked);
        array_free(l.history);
    }
    l.* = .{};
}

// Clears the delays and the gain's state, keeping the settings.
reset :: (l: *Limiter) {
    for *l.delays reset(it);
    for *l.history it.* = 0;
    for *l.window it.* = 1;
    for *l.asked it.* = 1;
    l.window_sum = cast(float64) l.window.count;
    l.window_position = 0;
    l.queue_front = 0;
    l.queue_count = 0;
    l.released = 1;
    l.gain = 1;
    l.now = 0;
    l.history_position = 0;
    l.last_between = 0;
    l.between_now = 0;
    l.largest_trim = 0;
}

// Sets the ceiling in dBFS, from the next sample. Doesn't allocate.
set_ceiling_db :: (l: *Limiter($T), ceiling_db: float64) {
    l.ceiling = cast(T) db_to_amplitude(ceiling_db);
}

// Sets the release time, the time constant of the gain's return towards 1. Doesn't allocate.
set_release :: (l: *Limiter, sample_rate: float64, release_ms: float64) {
    l.release = time_coefficient(release_ms, sample_rate);
}

// How many samples late the output is: the lookahead, and 6 more with `true_peak`.
limiter_latency :: (l: Limiter) -> int {
    return l.lookahead + ifx l.true_peak then TRUE_PEAK_DELAY else 0;
} @UseResult

// Limits one sample of a single channel. Doesn't allocate.
tick :: (l: *Limiter($T), sample: T) -> T {
    x := limiter_input(sample);
    key := key_of(l, 0, x);
    if l.true_peak key = true_peak_key(l, key);
    g := limiter_gain(l, key);
    return limit_sample(l, tick(*l.delays[0], x, limiter_latency(l)), g);
}

// Limits `input` into `output`, which must be as long; they may be the same. Doesn't allocate.
process :: (l: *Limiter($T), input: [] T, output: [] T) {
    assert(output.count == input.count, "dsp.process: output holds % samples, input %", output.count, input.count);
    for input output[it_index] = tick(l, it);
}

// Limits `buffer` in place.
process :: (l: *Limiter($T), buffer: [] T) {
    process(l, buffer, buffer);
}

// Limits channels in place, linked: every channel gets the same gain, from the largest peak of them all. There may
// be no more channels than [init] was given, and each must be as long as the first. Give it the same channels every
// block: one left out keeps its last samples in its delay, and they would come out later at another sample's gain.
// Doesn't allocate.
process_channels :: (l: *Limiter($T), channels: [] [] T) {
    if !channels.count return;
    assert(channels.count <= l.delays.count, "dsp.process_channels: % channels, but init was given %", channels.count, l.delays.count);
    frames := channels[0].count;
    for channels assert(it.count == frames, "dsp.process_channels: channel % holds % samples, channel 0 %", it_index, it.count, frames);
    latency := limiter_latency(l);
    for i: 0..frames - 1 {
        key: float64 = 0;
        for channels {
            it[i] = limiter_input(it[i]);
            k := key_of(l, it_index, it[i]);
            if k > key key = k;
        }
        if l.true_peak key = true_peak_key(l, key);
        g := limiter_gain(l, key);
        for channels it[i] = limit_sample(l, tick(*l.delays[it_index], it[i], latency), g);
    }
}

// A noise gate that is also a downward expander. The key's level, from a peak follower that rises at once and falls
// over `detector_release_ms`, opens the gate when it reaches `threshold_db`. Once open, the gate stays open until the
// level has stayed below `threshold_db - hysteresis_db` for `hold_ms`; a level between the two neither opens nor
// closes it, so a signal near the threshold doesn't make it chatter.
//
// Open, the gain is 0 dB. Closed, it is `range_db` for a gate (`ratio` 0, the default), or, for an expander, the
// level's distance below the threshold times `ratio - 1`, but never under `range_db`: a ratio of 2 turns 10 dB below
// the threshold into 20 dB below. The gain moves towards its target with a one-pole: `attack_ms` while it rises (the
// gate opening) and `release_ms` while it falls.
//
// The settings are fields, which may be changed at any sample, but for the times: [set_times]. A NaN in the key
// counts as 0, and a key above 1000, infinity too, as 1000. Nothing here allocates.
//
// ```jai
// g: Gate;
// init(*g, sample_rate = 1000, attack_ms = 0, release_ms = 0, hold_ms = 0);
// g.threshold_db = -40;
// g.range_db = -80;
// assert(tick(*g, 0.001) < 0.001 * 0.0002); // -60 dB: closed, 80 dB down
// assert(tick(*g, 0.1) == 0.1);              // -20 dB: open
// ```
Gate :: struct(T: Type = float32) {
    #assert T == float32 || T == float64 "dsp.Gate: T is float32 or float64";
    threshold_db: float64 = -50; // Where it opens
    hysteresis_db: float64 = 6; // It closes this far under the threshold
    range_db: float64 = -80; // The most it turns down, 200 dB at most
    ratio: float64; // 0 for a gate; above 1 for an expander
    hold: int; // In samples: how long the level has to stay under the closing threshold
    open: bool; // Whether the gate is open now
    below: int; // Samples the level has been under the closing threshold, while open
    detector: Envelope_Follower(T);
    attack: float64; // The gain's coefficients
    release: float64;
    gain: float64; // Linear, the gain applied to the last sample: amplitude_to_db of it for a meter
    // Private: the thresholds and the range as amplitudes, with the settings they were worked out from, so that only
    // an expander needs a log and an exp each sample.
    open_level: float64;
    close_level: float64;
    levels_for: [2] float64 = .[NOT_YET, NOT_YET]; // threshold_db and hysteresis_db
    floor: float64;
    floor_for: float64 = NOT_YET; // range_db
}

// Sets the times and clears the state, with the gate closed. `hold_ms` is rounded to whole samples.
init :: (g: *Gate($T), sample_rate: float64, attack_ms: float64 = 1.0, release_ms: float64 = 100.0, hold_ms: float64 = 20.0, detector_release_ms: float64 = 10.0) {
    assert(sample_rate == sample_rate && sample_rate > 0, "dsp.init: the gate's sample rate must be above 0, not %", sample_rate);
    init(*g.detector, sample_rate, 0, detector_release_ms);
    set_times(g, sample_rate, attack_ms, release_ms, hold_ms);
    reset(g);
}

// Changes the gain's attack and release and the hold, keeping the state.
set_times :: (g: *Gate, sample_rate: float64, attack_ms: float64, release_ms: float64, hold_ms: float64) {
    g.attack = time_coefficient(attack_ms, sample_rate);
    g.release = time_coefficient(release_ms, sample_rate);
    g.hold = cast(int) (max(hold_ms, 0.0) * 0.001 * sample_rate + 0.5);
}

// Closes the gate, with the gain at `range_db`.
reset :: (g: *Gate) {
    reset(*g.detector);
    g.open = false;
    g.below = 0;
    g.gain = exp(max(g.range_db, -200.0) * (LN_10 / 20));
}

// Takes one sample of the key and returns the gain for it. For linking channels or a sidechain: give it the largest
// |x| of the key's channels, and multiply each channel by the gain. Doesn't allocate.
tick_gain :: (g: *Gate($T), key: T) -> T {
    k := dynamics_key(key);
    level := cast(float64) tick(*g.detector, k);
    if !(g.levels_for[0] == g.threshold_db && g.levels_for[1] == g.hysteresis_db) {
        g.levels_for[0], g.levels_for[1] = g.threshold_db, g.hysteresis_db;
        g.open_level = exp(g.threshold_db * (LN_10 / 20));
        g.close_level = exp((g.threshold_db - max(g.hysteresis_db, 0.0)) * (LN_10 / 20));
    }
    if !(g.floor_for == g.range_db) {
        g.floor_for = g.range_db;
        g.floor = exp(max(g.range_db, -200.0) * (LN_10 / 20));
    }
    if level >= g.open_level {
        g.open = true;
        g.below = 0;
    } else if g.open {
        if level < g.close_level {
            g.below += 1;
            if g.below > g.hold {
                g.open = false;
                g.below = 0;
            }
        } else {
            g.below = 0;
        }
    } else {
        g.below = 0;
    }
    target: float64 = 1;
    if !g.open {
        target = g.floor;
        if g.ratio > 1 && level > 1.0e-10 {
            // An expander: the level's distance under the threshold, times ratio - 1, but not under the range.
            target_db := (20 * log(level) / LN_10 - g.threshold_db) * (g.ratio - 1);
            if target_db > g.range_db target = exp(target_db * (LN_10 / 20));
        }
    }
    c := ifx target > g.gain then g.attack else g.release;
    g.gain = target + c * (g.gain - target);
    return cast(T) g.gain;
}

// Gates one sample, keyed by itself. Doesn't allocate.
tick :: (g: *Gate($T), x: T) -> T {
    return x * tick_gain(g, x);
}

// Gates `input` into `output`, which must be as long; they may be the same. With `sidechain`, as long too, that is
// the key. Doesn't allocate.
process :: (g: *Gate($T), input: [] T, output: [] T, sidechain: [] T = .[]) {
    assert(output.count == input.count, "dsp.process: output holds % samples, input %", output.count, input.count);
    if sidechain.count {
        assert(sidechain.count == input.count, "dsp.process: the sidechain holds % samples, input %", sidechain.count, input.count);
        for input output[it_index] = it * tick_gain(g, sidechain[it_index]);
    } else {
        for input output[it_index] = it * tick_gain(g, it);
    }
}

// Gates channels in place, linked, keyed by the largest |x| of `channels`, or of `sidechain` if it has any channels,
// which must all be as long as the first. Doesn't allocate.
process_channels :: (g: *Gate($T), channels: [] [] T, sidechain: [] [] T = .[]) {
    if !channels.count return;
    frames := channels[0].count;
    for channels assert(it.count == frames, "dsp.process_channels: channel % holds % samples, channel 0 %", it_index, it.count, frames);
    for sidechain assert(it.count == frames, "dsp.process_channels: sidechain channel % holds % samples, not %", it_index, it.count, frames);
    keys := ifx sidechain.count then sidechain else channels;
    for i: 0..frames - 1 {
        key: T = 0;
        for keys {
            a := abs(it[i]);
            if a > key key = a;
        }
        gain := tick_gain(g, key);
        for channels it[i] *= gain;
    }
}

#scope_module

NOT_YET :: 1.0e300; // A setting nobody gives: what the caches start from

TRUE_PEAK_TAPS :: 12; // Taps per phase of the true-peak interpolator, which looks 6 samples ahead
TRUE_PEAK_DELAY :: 6;
TRUE_PEAK_BETA :: 3.0; // Its Kaiser window's: 3 read the peaks near 20 kHz better than 5 did (ACCURACY.md)

// The interpolator's taps, for the points 1/4, 2/4 and 3/4 of the way from x[n-6] to x[n-5], tap j for x[n-j]: a
// sinc under a Kaiser window 12 samples wide, each phase scaled to pass DC at 1. No d is whole, so none is 0.
true_peak_taps :: () -> [3][TRUE_PEAK_TAPS] float64 {
    taps: [3][TRUE_PEAK_TAPS] float64;
    beta: float64 = TRUE_PEAK_BETA;
    for p: 0..2 {
        f: float64 = 0.25 * (p + 1);
        sum: float64 = 0;
        for j: 0..TRUE_PEAK_TAPS - 1 {
            d: float64 = f - TRUE_PEAK_DELAY + j;
            r: float64 = d / TRUE_PEAK_DELAY;
            taps[p][j] = sin(PI64 * d) / (PI64 * d) * bessel_i0(beta * sqrt(max(1 - r * r, 0.0))) / bessel_i0(beta);
            sum += taps[p][j];
        }
        for j: 0..TRUE_PEAK_TAPS - 1 taps[p][j] /= sum;
    }
    return taps;
}

// A limiter's key from one channel's sample: |x|, or with true peak, the size of x[n-6] and of the three points
// after it, which it also keeps for the next sample's key.
key_of :: (l: *Limiter($T), channel: int, x: T) -> float64 {
    if !l.true_peak return abs(cast(float64) x);
    h := l.history.data + channel * TRUE_PEAK_TAPS;
    position := l.history_position;
    h[position] = x;
    peak := abs(cast(float64) h[(position - TRUE_PEAK_DELAY + TRUE_PEAK_TAPS) % TRUE_PEAK_TAPS]);
    between: float64 = 0;
    for p: 0..2 {
        v: float64 = 0;
        for j: 0..TRUE_PEAK_TAPS - 1 v += l.taps[p][j] * h[(position - j + TRUE_PEAK_TAPS) % TRUE_PEAK_TAPS];
        a := abs(v);
        if a > between between = a;
    }
    if between > l.between_now l.between_now = between;
    if between > peak peak = between;
    return peak;
}

// Ends a sample with true peak: adds the peaks between the sample before and this one, and moves the history on.
true_peak_key :: (l: *Limiter, key: float64) -> float64 {
    k := key;
    if l.last_between > k k = l.last_between;
    l.last_between = l.between_now;
    l.between_now = 0;
    l.history_position = (l.history_position + 1) % TRUE_PEAK_TAPS;
    return k;
}

// The limiter's gain for the sample `limiter_latency` ago, from this sample's key.
limiter_gain :: (l: *Limiter, key: float64) -> float64 {
    k := key;
    if !(k == k) k = 0;
    c := cast(float64) l.ceiling;
    wanted: float64 = 1;
    if k > c wanted = c / k;
    // The running minimum over this sample and the lookahead before it.
    n := l.now;
    l.now += 1;
    size := l.queue_gain.count;
    while l.queue_count > 0 {
        back := (l.queue_front + l.queue_count - 1) % size;
        if l.queue_gain[back] < wanted break;
        l.queue_count -= 1;
    }
    back := (l.queue_front + l.queue_count) % size;
    l.queue_gain[back] = wanted;
    l.queue_time[back] = n;
    l.queue_count += 1;
    while l.queue_time[l.queue_front] < n - l.lookahead {
        l.queue_front = (l.queue_front + 1) % size;
        l.queue_count -= 1;
    }
    held := l.queue_gain[l.queue_front];
    // Down at once, up with the release.
    if held < l.released l.released = held;
    else l.released = held + l.release * (l.released - held);
    // The moving average over as many samples, summed again once a round so that rounding can't build up.
    position := l.window_position;
    l.window_sum += l.released - l.window[position];
    l.window[position] = l.released;
    l.asked[position] = wanted;
    position += 1;
    if position == l.window.count {
        position = 0;
        sum: float64 = 0;
        for l.window sum += it;
        l.window_sum = sum;
    }
    l.window_position = position;
    // The average is at most what the sample going out now asked for, which is the oldest in the ring, but for
    // rounding: take the smaller, so that the product with the sample rounds to the ceiling at most.
    // Under 0 only by cancelling in the sum, next to gains of 1e-15: 0 then, so that no sample turns over.
    l.gain = max(min(l.window_sum / l.window.count, l.asked[position]), 0.0);
    return l.gain;
}

// A NaN as 0, and anything larger than [LIMITER_INPUT_LIMIT], infinity too, as that, with its sign.
limiter_input :: inline (x: $T) -> T {
    if !(x == x) return 0;
    if x > LIMITER_INPUT_LIMIT return LIMITER_INPUT_LIMIT;
    if x < -LIMITER_INPUT_LIMIT return -LIMITER_INPUT_LIMIT;
    return x;
}

// A compressor's or gate's key: its size, with a NaN as 0 and anything beyond DYNAMICS_KEY_LIMIT, 60 dB over full
// scale, as that, so that one wild sample can't hold the gain down for long.
dynamics_key :: inline (key: $T) -> T {
    k := abs(key);
    if !(k == k) return 0;
    if k > DYNAMICS_KEY_LIMIT return DYNAMICS_KEY_LIMIT;
    return k;
}
DYNAMICS_KEY_LIMIT :: 1000.0;

// Applies the gain, and clamps to the ceiling what rounding left above it.
limit_sample :: (l: *Limiter($T), x: T, gain: float64) -> T {
    y := cast(T) (cast(float64) x * gain);
    c := l.ceiling;
    if abs(y) > c {
        trim := (cast(float64) abs(y) - c) / c;
        if trim > l.largest_trim l.largest_trim = trim;
        if y > 0 y = c;
        else y = -c;
    }
    return y;
}

time_coefficient :: (ms: float64, sample_rate: float64) -> float64 {
    if ms <= 0 return 0;
    return exp(-1000.0 / (ms * sample_rate));
}
