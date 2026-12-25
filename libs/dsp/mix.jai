// Mixing: pan laws, stereo width, and a dry/wet mixer whose dry path waits for the wet one.

// How a pan position becomes two gains. With t = (pan + 1) / 2, from 0 (left) to 1 (right):
//
// | Law | Left, right | At the centre |
// |---|---|---|
// | `CONSTANT_POWER` | cos(t π/2), sin(t π/2): left² + right² = 1 | -3.01 dB |
// | `MINUS_4_5_DB` | sqrt((1 - t) cos(t π/2)), sqrt(t sin(t π/2)): between the two above and below | -4.52 dB |
// | `MINUS_6_DB` | cos²(t π/2), sin²(t π/2): left + right = 1, with gentle ends | -6.02 dB |
// | `LINEAR` | 1 - t, t: left + right = 1 | -6.02 dB |
// | `BALANCE` | min(1, 2 - 2t), min(1, 2t): the far side fades, the near one stays | 0 dB |
//
// Every law gives 1 and 0 at the ends. `CONSTANT_POWER` keeps the loudness of a sound as it moves between speakers;
// `MINUS_6_DB` and `LINEAR` keep its level when the two channels are summed to mono.
Dsp_Pan_Law :: enum u8 {
    CONSTANT_POWER;
    MINUS_4_5_DB;
    MINUS_6_DB;
    LINEAR;
    BALANCE;
}

// The left and right gains for `pan`, from -1 (left) to 1 (right), clamped. See [Dsp_Pan_Law].
//
// ```jai
// #import "Math";
// l, r := pan_gains(0, .CONSTANT_POWER);
// half := sqrt(cast(float64) 0.5);
// assert(abs(l - half) < 1.0e-15 && abs(r - half) < 1.0e-15);
// l, r = pan_gains(-1, .LINEAR);
// assert(l == 1 && r == 0);
// ```
pan_gains :: (pan: float64, law := Dsp_Pan_Law.CONSTANT_POWER) -> left: float64, right: float64 {
    // How far towards each side, each from 0 to 1, worked out alike so that -pan gives the gains swapped, exactly.
    p := clamp(pan, -1.0, 1.0);
    a := (1 - p) * 0.5;
    b := (1 + p) * 0.5;
    if law == {
        case .LINEAR;
            return a, b;
        case .BALANCE;
            return min(2 * a, 1.0), min(2 * b, 1.0);
    }
    // The others come from the quarter sine: cos(t π/2) is sin((1 - t) π/2).
    l, r := quarter_sine(a), quarter_sine(b);
    if law == {
        case .MINUS_4_5_DB;
            return sqrt(a * l), sqrt(b * r);
        case .MINUS_6_DB;
            return l * l, r * r;
    }
    return l, r;
} @UseResult

// Pans a mono signal into two channels, or moves a stereo one, with the pan position smoothed so that moving it
// doesn't click. Nothing here allocates.
//
// ```jai
// p: Panner;
// init(*p, sample_rate = 48000, law = .LINEAR);
// set_pan(*p, 1); // Glides right over smoothing_ms
// mono: [4] float = .[1, 1, 1, 1];
// left, right: [4] float;
// process(*p, mono, left, right);
// ```
Panner :: struct(T: Type = float32) {
    #assert T == float32 || T == float64 "dsp.Panner: T is float32 or float64";
    law: Dsp_Pan_Law;
    position: Smoother(float64);
    left: float64 = 1; // The gains at the present position
    right: float64 = 1;
}

// Sets the law and the smoothing time and puts the pan at the centre, or at `pan`.
init :: (p: *Panner, sample_rate: float64, law := Dsp_Pan_Law.CONSTANT_POWER, smoothing_ms: float64 = 20.0, pan: float64 = 0.0) {
    p.law = law;
    init(*p.position, smoothing_ms, sample_rate, .LINEAR, clamp(pan, -1.0, 1.0));
    p.left, p.right = pan_gains(pan, law);
}

// Moves the pan, from -1 to 1, over the smoothing time.
set_pan :: (p: *Panner, pan: float64) {
    set_target(*p.position, clamp(pan, -1.0, 1.0));
}

// Pans `input` into `left` and `right`; all three must be as long. `input` may be one of the others. Doesn't
// allocate.
process :: (p: *Panner($T), input: [] T, left: [] T, right: [] T) {
    assert(left.count == input.count && right.count == input.count, "dsp.process: input, left and right differ in length");
    for x, i: input {
        next_gains(p);
        left[i] = cast(T) (p.left * x);
        right[i] = cast(T) (p.right * x);
    }
}

// Moves a stereo signal in place: each channel by its own gain, as a balance control does. With `.BALANCE`, the centre
// leaves it as it is. Doesn't allocate.
process_stereo :: (p: *Panner($T), left: [] T, right: [] T) {
    assert(left.count == right.count, "dsp.process_stereo: left and right differ in length");
    for i: 0..left.count - 1 {
        next_gains(p);
        left[i] = cast(T) (p.left * left[i]);
        right[i] = cast(T) (p.right * right[i]);
    }
}

// Changes the width of a stereo signal in place, through mid and side: 0 makes it mono, 1 leaves it, and 2 doubles
// the side. The mid, (left + right) / 2, is kept. Doesn't allocate.
//
// ```jai
// l: [1] float = .[1];
// r: [1] float = .[0];
// stereo_width(l, r, 0);
// assert(l[0] == 0.5 && r[0] == 0.5);
// ```
stereo_width :: (left: [] $T, right: [] T, width: float64) {
    assert(left.count == right.count, "dsp.stereo_width: left and right differ in length");
    w := cast(T) (max(width, 0.0) * 0.5);
    for i: 0..left.count - 1 {
        mid := (left[i] + right[i]) * 0.5;
        side := (left[i] - right[i]) * w;
        left[i] = mid + side;
        right[i] = mid - side;
    }
}

// How a [Dry_Wet] mixer's two gains follow its mix.
Dsp_Mix_Law :: enum u8 {
    LINEAR; // Dry 1 - mix, wet mix: for signals that are alike, as a filter's output
    EQUAL_POWER; // Dry cos(mix π/2), wet sin(mix π/2): for signals that aren't, as a reverb's; -3 dB each at 0.5
}

// A dry/wet mixer for an effect that works in place. [push_dry] keeps a copy of the input before the effect runs;
// [mix_wet] then mixes it into the effect's output, with the dry copy delayed by the effect's latency, so the two
// line up and don't comb. The mix is smoothed, so it may change every block.
//
// [init] allocates a delay for each channel, big enough for the largest latency and block; [close] frees it.
// Nothing else allocates.
//
// ```jai
// m: Dry_Wet;
// init(*m, sample_rate = 48000, channels = 1, max_latency = 64, max_block = 256, law = .EQUAL_POWER);
// defer close(*m);
// set_latency(*m, 10);   // What the effect reports
// set_mix(*m, 0.3);
// block: [256] float;
// channels := ([] float).[block];
// push_dry(*m, channels);
// // ... the effect processes block in place ...
// mix_wet(*m, channels);
// ```
Dry_Wet :: struct(T: Type = float32) {
    #assert T == float32 || T == float64 "dsp.Dry_Wet: T is float32 or float64";
    law: Dsp_Mix_Law;
    mix: Smoother(float64);
    latency: int;
    max_latency: int;
    max_block: int;
    pushed: int; // Samples in the last push_dry
    lines: [] Delay_Line(T);
    allocator: Allocator;
}

// Sets the law, the channels and the largest latency and block, allocates from `context.allocator`, and clears the
// state, fully wet. Calling it again frees the old lines first.
init :: (m: *Dry_Wet($T), sample_rate: float64, channels: int, max_latency: int, max_block: int, law := Dsp_Mix_Law.LINEAR, smoothing_ms: float64 = 20.0) {
    assert(channels >= 1 && max_latency >= 0 && max_block >= 1, "dsp.init: Dry_Wet needs channels and max_block of 1 or more, and max_latency of 0 or more");
    close(m);
    m.law = law;
    m.max_latency = max_latency;
    m.max_block = max_block;
    init(*m.mix, smoothing_ms, sample_rate, .LINEAR, 1);
    m.allocator = context.allocator;
    m.lines = NewArray(channels, Delay_Line(T));
    for *m.lines init(it, max_latency + max_block);
} @Opens

// Frees the lines. Safe twice and on a zero value.
close :: (m: *Dry_Wet) {
    if m.lines.data {
        push_allocator(m.allocator);
        for *m.lines close(it);
        array_free(m.lines);
    }
    m.lines = .[];
}

// Clears the delays.
reset :: (m: *Dry_Wet) {
    for *m.lines reset(it);
    m.pushed = 0;
}

// Sets the mix, from 0 (dry) to 1 (wet), reached over the smoothing time.
set_mix :: (m: *Dry_Wet, mix: float64) {
    set_target(*m.mix, clamp(mix, 0.0, 1.0));
}

// Sets how many samples late the wet signal is, from 0 to max_latency. A change moves the dry signal at once.
set_latency :: (m: *Dry_Wet, samples: int) {
    m.latency = clamp(samples, 0, m.max_latency);
}

// Keeps a copy of the input, before the effect changes it. Each channel must be as long as the first, and no longer
// than max_block. Doesn't allocate.
push_dry :: (m: *Dry_Wet($T), channels: [] [] T) {
    assert(channels.count <= m.lines.count, "dsp.push_dry: % channels, but init was given %", channels.count, m.lines.count);
    m.pushed = ifx channels.count then channels[0].count else 0;
    assert(m.pushed <= m.max_block, "dsp.push_dry: a block of %, but max_block is %", m.pushed, m.max_block);
    for channels {
        assert(it.count == m.pushed, "dsp.push_dry: channel % holds % samples, channel 0 %", it_index, it.count, m.pushed);
        line := *m.lines[it_index];
        for x: it write(line, x);
    }
}

// Mixes the dry copy from [push_dry], delayed by the latency, into `channels`, the effect's output, in place. They
// must be the same channels and length as were pushed. Doesn't allocate.
mix_wet :: (m: *Dry_Wet($T), channels: [] [] T) {
    n := m.pushed;
    for channels assert(it.count == n, "dsp.mix_wet: channel % holds % samples, but % were pushed", it_index, it.count, n);
    for i: 0..n - 1 {
        mix := tick(*m.mix);
        dry, wet: float64 = ---;
        if m.law == .EQUAL_POWER {
            if mix >= 1 {
                dry, wet = 0, 1;
            } else if mix <= 0 {
                dry, wet = 1, 0;
            } else {
                dry = cos(mix * PI64 / 2);
                wet = sin(mix * PI64 / 2);
            }
        } else {
            dry, wet = 1 - mix, mix;
        }
        back := n - 1 - i + m.latency;
        for channels it[i] = cast(T) (wet * it[i] + dry * read(*m.lines[it_index], back));
    }
}

#scope_file

// sin(x π/2) for x from 0 to 1, exactly 0 and 1 at the ends.
quarter_sine :: (x: float64) -> float64 {
    if x <= 0 return 0;
    if x >= 1 return 1;
    return sin(x * PI64 / 2);
}

next_gains :: (p: *Panner) {
    if !is_smoothing(p.position) return;
    p.left, p.right = pan_gains(tick(*p.position), p.law);
}
