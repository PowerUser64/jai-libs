// Modulation effects: chorus and flanger, a delay swept by a sine, read between samples with a cubic; and a phaser,
// a chain of first-order allpass filters whose corner a sine sweeps.
//
// Both run any number of channels with one sine, each channel `spread` of a cycle behind the one before, so a stereo
// pair moves apart. Both mix linearly: `mix` 0 is the input alone, 1 the effect alone, and 0.5 the classic sound,
// where the flanger's and the phaser's notches are deepest.

// A chorus or a flanger: each channel goes through a [Delay_Line] whose delay a sine sweeps between
// `delay_ms - depth_ms` and `delay_ms + depth_ms`, read by cubic (Lagrange) interpolation. `feedback`, from -0.95 to
// 0.95, sends the delayed signal back into the line.
//
// | Sound | delay_ms | depth_ms | rate_hz | feedback | mix |
// |---|---|---|---|---|---|
// | Chorus | 10 to 25 | 2 to 5 | 0.2 to 1 | 0 | 0.3 to 0.5 |
// | Flanger | 1 to 5 | 0.5 to 3 | 0.1 to 0.5 | 0.5 to 0.9, or below 0 | 0.5 |
// | Vibrato | 5 | 1 to 3 | 4 to 7 | 0 | 1 |
//
// The fields may be changed at any sample, but for the rate ([set_rate]) and `max_delay_ms`. The delay is at least
// 2 samples. [init] allocates the lines; [close] frees them.
//
// ```jai
// c: Chorus;
// init(*c, sample_rate = 48000, channels = 2);
// defer close(*c);
// left, right: [256] float;
// left[0] = 1;
// right[0] = 1;
// channels := ([] float).[left, right];
// process_channels(*c, channels); // In place
// ```
Chorus :: struct(T: Type = float32) {
    #assert T == float32 || T == float64 "dsp.Chorus: T is float32 or float64";
    delay_ms: float64 = 15;
    depth_ms: float64 = 3;
    feedback: float64;
    mix: float64 = 0.5;
    spread: float64 = 0.25; // Each channel's sine lags the one before by this part of a cycle
    sample_rate: float64;
    phase: float64; // Of the sine, from 0 up to 1
    increment: float64;
    lines: [] Delay_Line(T); // One per channel
    allocator: Allocator;
}

// Sets the rate, the channels and the longest delay, allocates a line for each channel from `context.allocator`, and
// clears the state. The other settings keep their values. Calling it again frees the old lines first.
init :: (c: *Chorus($T), sample_rate: float64, channels := 1, rate_hz: float64 = 0.5, max_delay_ms: float64 = 50.0) {
    assert(sample_rate == sample_rate && sample_rate > 0, "dsp.init: the chorus's sample rate must be above 0, not %", sample_rate);
    assert(channels >= 1, "dsp.init: a chorus needs 1 channel or more, not %", channels);
    close(c);
    c.sample_rate = sample_rate;
    c.allocator = context.allocator;
    c.lines = NewArray(channels, Delay_Line(T));
    longest := cast(int) (max(max_delay_ms, 0.0) * 0.001 * sample_rate) + 4;
    for *c.lines init(it, longest);
    set_rate(c, rate_hz);
    reset(c);
} @Opens

// Frees the lines. Safe twice and on a zero value. The settings stay.
close :: (c: *Chorus) {
    if c.lines.data {
        push_allocator(c.allocator);
        for *c.lines close(it);
        array_free(c.lines);
    }
    c.lines = .[];
}

// Clears the lines and starts the sine at phase 0.
reset :: (c: *Chorus) {
    for *c.lines reset(it);
    c.phase = 0;
}

// Sets the sine's rate in Hz, keeping its phase.
set_rate :: (c: *Chorus, rate_hz: float64) {
    c.increment = clamp(rate_hz / c.sample_rate, 0.0, 0.5);
}

// One sample of one channel, at the sine's present phase. [process] and [process_channels] move the phase on.
tick :: (c: *Chorus($T), x: T, channel: int = 0) -> T {
    line := *c.lines[channel];
    lfo := sin(TAU64 * (c.phase - channel * c.spread));
    delay := (c.delay_ms + c.depth_ms * lfo) * 0.001 * c.sample_rate;
    // Read before the write, so a read of d - 1 is a delay of d.
    wet := read_cubic(line, max(delay, 2.0) - 1);
    write(line, x + cast(T) c.feedback * wet);
    return cast(T) ((1 - c.mix) * x + c.mix * wet);
}

// Moves the sine on by one sample.
advance :: (c: *Chorus) {
    c.phase += c.increment;
    if c.phase >= 1 c.phase -= 1;
}

// Processes one channel, `input` into `output`, which must be as long; they may be the same. Doesn't allocate.
process :: (c: *Chorus($T), input: [] T, output: [] T) {
    assert(output.count == input.count, "dsp.process: output holds % samples, input %", output.count, input.count);
    for input {
        output[it_index] = tick(c, it);
        advance(c);
    }
}

// Processes channels in place, one sine for all. There may be no more channels than [init] was given, and each must
// be as long as the first. Doesn't allocate.
process_channels :: (c: *Chorus($T), channels: [] [] T) {
    if !channels.count return;
    assert(channels.count <= c.lines.count, "dsp.process_channels: % channels, but init was given %", channels.count, c.lines.count);
    frames := channels[0].count;
    for channels assert(it.count == frames, "dsp.process_channels: channel % holds % samples, channel 0 %", it_index, it.count, frames);
    for i: 0..frames - 1 {
        for channels it[i] = tick(c, it[i], it_index);
        advance(c);
    }
}

// The most channels a [Phaser] runs, and the most stages it has.
PHASER_MAX_CHANNELS :: 8;
PHASER_MAX_STAGES :: 12;

// A phaser: `stages` first-order allpass filters in a chain, trapezoidal-integrated so their corner may move every
// sample, with the corner swept by a sine from `low_hz` to `high_hz` and back, evenly in octaves. Mixed half and
// half with the input, each pair of stages makes a notch. `feedback`, from -0.95 to 0.95, sends the chain's output
// of the last sample back to its input, which sharpens the notches.
//
// The fields may be changed at any sample, but for the rate ([set_rate]). Up to [PHASER_MAX_CHANNELS] channels and
// [PHASER_MAX_STAGES] stages, held inline: nothing allocates.
//
// ```jai
// p: Phaser;
// init(*p, sample_rate = 48000, rate_hz = 0.3);
// p.stages = 6;
// p.feedback = 0.5;
// block: [256] float;
// block[0] = 1;
// process(*p, block, block);
// ```
Phaser :: struct(T: Type = float32) {
    #assert T == float32 || T == float64 "dsp.Phaser: T is float32 or float64";
    stages := 4;
    low_hz: float64 = 200;
    high_hz: float64 = 2000;
    feedback: float64;
    mix: float64 = 0.5;
    spread: float64 = 0.25;
    sample_rate: float64;
    phase: float64;
    increment: float64;
    states: [PHASER_MAX_CHANNELS][PHASER_MAX_STAGES] T;
    last: [PHASER_MAX_CHANNELS] T; // The chain's last output, for the feedback
}

// Sets the sample rate and the sine's rate, and clears the state.
init :: (p: *Phaser($T), sample_rate: float64, rate_hz: float64 = 0.5) {
    assert(sample_rate == sample_rate && sample_rate > 0, "dsp.init: the phaser's sample rate must be above 0, not %", sample_rate);
    p.sample_rate = sample_rate;
    set_rate(p, rate_hz);
    reset(p);
}

// Clears the filters and starts the sine at phase 0.
reset :: (p: *Phaser) {
    for *p.states for *it.* it.* = 0;
    for *p.last it.* = 0;
    p.phase = 0;
}

// Sets the sine's rate in Hz, keeping its phase.
set_rate :: (p: *Phaser, rate_hz: float64) {
    p.increment = clamp(rate_hz / p.sample_rate, 0.0, 0.5);
}

// Moves the sine on by one sample.
advance :: (p: *Phaser) {
    p.phase += p.increment;
    if p.phase >= 1 p.phase -= 1;
}

// One sample of one channel, at the sine's present phase. [process] and [process_channels] move the phase on.
tick :: (p: *Phaser($T), x: T, channel: int = 0) -> T {
    assert(channel >= 0 && channel < PHASER_MAX_CHANNELS, "dsp.tick: a phaser has channels 0 to %, not %", PHASER_MAX_CHANNELS - 1, channel);
    lfo := sin(TAU64 * (p.phase - channel * p.spread));
    low := clamp(p.low_hz, 1.0, 0.49 * p.sample_rate);
    high := clamp(p.high_hz, 1.0, 0.49 * p.sample_rate);
    corner := low * exp(log(high / low) * 0.5 * (1 + lfo));
    g := tan(PI64 * corner / p.sample_rate);
    G := cast(T) (g / (1 + g));
    u := x + cast(T) p.feedback * p.last[channel];
    state := *p.states[channel];
    for s: 0..clamp(p.stages, 1, PHASER_MAX_STAGES) - 1 {
        // A one-pole lowpass; 2 low - u is the allpass.
        v := (u - state.*[s]) * G;
        lowpass := v + state.*[s];
        state.*[s] = lowpass + v;
        u = 2 * lowpass - u;
    }
    p.last[channel] = u;
    return cast(T) ((1 - p.mix) * x + p.mix * u);
}

// Processes one channel, `input` into `output`, which must be as long; they may be the same. Doesn't allocate.
process :: (p: *Phaser($T), input: [] T, output: [] T) {
    assert(output.count == input.count, "dsp.process: output holds % samples, input %", output.count, input.count);
    for input {
        output[it_index] = tick(p, it);
        advance(p);
    }
}

// Processes up to [PHASER_MAX_CHANNELS] channels in place, one sine for all; each must be as long as the first.
// Doesn't allocate.
process_channels :: (p: *Phaser($T), channels: [] [] T) {
    if !channels.count return;
    assert(channels.count <= PHASER_MAX_CHANNELS, "dsp.process_channels: a phaser takes up to % channels, not %", PHASER_MAX_CHANNELS, channels.count);
    frames := channels[0].count;
    for channels assert(it.count == frames, "dsp.process_channels: channel % holds % samples, channel 0 %", it_index, it.count, frames);
    for i: 0..frames - 1 {
        for channels it[i] = tick(p, it[i], it_index);
        advance(p);
    }
}
