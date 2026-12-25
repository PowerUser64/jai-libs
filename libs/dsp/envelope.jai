// ADSR envelopes: attack, decay, sustain and release, as a synthesizer's voice uses them for its level or its filter.
//
// Every segment takes the time it's given, whatever level it starts from: the attack climbs from where the envelope
// is to 1, the decay falls from 1 to the sustain level, and the release falls from where the envelope is to 0. A
// linear segment is a straight line; an exponential one is a one-pole aimed past its end, which lands on the end in
// the same number of samples (after Nigel Redmon's ADSR, EarLevel Engineering, 2013, with the overshoot scaled to
// the distance so that every segment keeps its time).

// Where an [Adsr] is.
Dsp_Adsr_Stage :: enum u8 {
    IDLE; // At 0, until note_on
    ATTACK;
    DECAY;
    SUSTAIN;
    RELEASE;
}

// The shape of a segment of an [Adsr].
Dsp_Adsr_Shape :: enum u8 {
    LINEAR;
    // Fast at first and slowing down, as an analog envelope: the attack aims 30% past 1 (its curve is gentle), the
    // decay and release 0.1% of their distance past their ends (their curves are steep, close to a decay in decibels).
    EXPONENTIAL;
}

// An ADSR envelope from 0 to 1, sample by sample. [note_on] starts the attack from the present level, so a note
// played again while the last one still sounds doesn't click; with `legato`, a note_on while a note is held (attack,
// decay or sustain) changes nothing, for a monophonic synth that glides. [note_off] starts the release from the
// present level, from any stage. A time of 0 jumps at the next sample.
//
// The times and shapes are fields read when a segment starts; [set_sustain] moves the sustain level, over the decay
// time if the envelope is decaying or sustaining. Doesn't allocate.
//
// ```jai
// e: Adsr;
// init(*e, sample_rate = 1000, attack_ms = 10, decay_ms = 20, sustain = 0.5, release_ms = 100);
// note_on(*e);
// for 1..9 tick(*e);
// assert(tick(*e) == 1);                     // 10 samples: the top of the attack
// for 1..20 tick(*e);
// assert(e.stage == .SUSTAIN && e.level == 0.5);
// note_off(*e);
// for 1..100 tick(*e);
// assert(e.stage == .IDLE && e.level == 0);
// ```
Adsr :: struct(T: Type = float32) {
    #assert T == float32 || T == float64 "dsp.Adsr: T is float32 or float64";
    sample_rate: float64;
    attack_ms: float64;
    decay_ms: float64;
    sustain: float64 = 1; // From 0 to 1
    release_ms: float64;
    attack_shape := Dsp_Adsr_Shape.LINEAR;
    decay_shape := Dsp_Adsr_Shape.EXPONENTIAL;
    release_shape := Dsp_Adsr_Shape.EXPONENTIAL;
    legato: bool;

    stage: Dsp_Adsr_Stage;
    level: T; // The last value ticked
    // The segment: it lands on `end` after `remaining` more samples. Linear adds `step`; exponential moves to
    // `aim + coefficient * (value - aim)`. Kept in float64 so that a long segment lands on time.
    value: float64;
    end: float64;
    step: float64;
    aim: float64;
    coefficient: float64;
    remaining: int;
    exponential: bool;
}

// Sets the rate and times and puts the envelope at 0, idle.
init :: (e: *Adsr($T), sample_rate: float64, attack_ms: float64, decay_ms: float64, sustain: float64, release_ms: float64) {
    assert(sample_rate == sample_rate && sample_rate > 0, "dsp.init: the envelope's sample rate must be above 0, not %", sample_rate);
    e.sample_rate = sample_rate;
    e.attack_ms = attack_ms;
    e.decay_ms = decay_ms;
    e.release_ms = release_ms;
    e.sustain = clamp(sustain, 0.0, 1.0);
    reset(e);
}

// Puts the envelope at 0, idle.
reset :: (e: *Adsr) {
    e.stage = .IDLE;
    e.level = 0;
    e.value = 0;
    e.remaining = 0;
}

// Starts the attack from the present level. With `legato`, a note that is held goes on as it was.
note_on :: (e: *Adsr) {
    if e.legato && (e.stage == .ATTACK || e.stage == .DECAY || e.stage == .SUSTAIN) return;
    e.stage = .ATTACK;
    start_segment(e, 1, e.attack_ms, e.attack_shape, ATTACK_OVERSHOOT);
}

// Starts the release from the present level, unless the envelope is idle or already releasing.
note_off :: (e: *Adsr) {
    if e.stage == .IDLE || e.stage == .RELEASE return;
    e.stage = .RELEASE;
    start_segment(e, 0, e.release_ms, e.release_shape, DECAY_OVERSHOOT);
}

// Changes the sustain level, from 0 to 1. While decaying or sustaining, the envelope moves there from where it is, over
// the decay time. In the attack or release it changes nothing now: the next decay goes to the new level.
set_sustain :: (e: *Adsr, sustain: float64) {
    e.sustain = clamp(sustain, 0.0, 1.0);
    if e.stage == .SUSTAIN || e.stage == .DECAY {
        e.stage = .DECAY;
        start_segment(e, e.sustain, e.decay_ms, e.decay_shape, DECAY_OVERSHOOT);
    }
}

// Whether the envelope still makes a sound: anything but idle. A voice whose envelope is idle is free.
is_active :: (e: Adsr) -> bool {
    return e.stage != .IDLE;
} @UseResult

// The next value, from 0 to 1. Doesn't allocate.
tick :: (e: *Adsr($T)) -> T {
    if e.stage == .IDLE || e.stage == .SUSTAIN return e.level;
    if e.remaining <= 1 {
        e.value = e.end;
        e.remaining = 0;
        if e.stage == {
            case .ATTACK;
                e.stage = .DECAY;
                start_segment(e, e.sustain, e.decay_ms, e.decay_shape, DECAY_OVERSHOOT);
                if e.remaining == 0 e.stage = .SUSTAIN; // No decay to make: the attack's end is the sustain
            case .DECAY;
                e.stage = .SUSTAIN;
            case .RELEASE;
                e.stage = .IDLE;
        }
    } else {
        e.remaining -= 1;
        if e.exponential e.value = e.aim + e.coefficient * (e.value - e.aim);
        else e.value += e.step;
    }
    e.level = cast(T) e.value;
    return e.level;
}

// Fills `output` with the next values. Doesn't allocate.
process :: (e: *Adsr($T), output: [] T) {
    for *output it.* = tick(e);
}

// Multiplies `buffer` by the next values: the envelope as a voice's level. Doesn't allocate.
apply :: (e: *Adsr($T), buffer: [] T) {
    for *buffer it.* *= tick(e);
}

#scope_file

ATTACK_OVERSHOOT :: 0.3;
DECAY_OVERSHOOT :: 0.001;

// Starts a segment from the present value to `end` over `ms`. The segment's first sample is the next tick, and it
// lands on `end` at its last. An exponential segment aims `overshoot` of its distance past the end, with a
// coefficient c for which c^n = overshoot / (1 + overshoot) after n samples: v(n) = aim + (start - aim) c^n = end.
start_segment :: (e: *Adsr, end: float64, ms: float64, shape: Dsp_Adsr_Shape, overshoot: float64) {
    samples := cast(int) (max(ms, 0.0) * 0.001 * e.sample_rate + 0.5);
    e.end = end;
    if samples <= 0 || e.value == end {
        // A segment of 0 samples lands at the next tick; one with nowhere to go is over.
        e.remaining = ifx samples <= 0 then 1 else 0;
        if e.value == end e.remaining = 0;
        e.exponential = false;
        return;
    }
    e.remaining = samples;
    e.exponential = shape == .EXPONENTIAL;
    if e.exponential {
        e.aim = end + overshoot * (end - e.value);
        e.coefficient = exp(log(overshoot / (1 + overshoot)) / cast(float64) samples);
    } else {
        e.step = (end - e.value) / cast(float64) samples;
    }
}
