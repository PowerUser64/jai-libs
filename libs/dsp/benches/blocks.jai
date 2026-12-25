// The effects' throughput: `jacket bench` from libs/dsp. Items are samples of one channel, so the reported rate's
// inverse is the time per sample.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "dsp";

EFFECT_BLOCK :: 4096;

effect_compressor_peak :: (b: *Bench) {
    c: Compressor;
    init(*c, 48000, 5, 100);
    buffer := effect_block();
    set_items(b, EFFECT_BLOCK);
    for b {
        process(*c, buffer, buffer);
        refill(buffer);
    }
    finished = buffer[0];
} @bench
effect_compressor_rms_lookahead :: (b: *Bench) {
    c: Compressor;
    init(*c, 48000, 5, 100, .RMS, 10, lookahead_ms = 5);
    defer close(*c);
    buffer := effect_block();
    set_items(b, EFFECT_BLOCK);
    for b {
        process(*c, buffer, buffer);
        refill(buffer);
    }
    finished = buffer[0];
} @bench
effect_limiter :: (b: *Bench) {
    l: Limiter;
    init(*l, 48000, -1, 5);
    defer close(*l);
    buffer := effect_block();
    set_items(b, EFFECT_BLOCK);
    for b {
        process(*l, buffer);
        refill(buffer);
    }
    finished = buffer[0];
} @bench
effect_limiter_true_peak :: (b: *Bench) {
    l: Limiter;
    init(*l, 48000, -1, 5, true_peak = true);
    defer close(*l);
    buffer := effect_block();
    set_items(b, EFFECT_BLOCK);
    for b {
        process(*l, buffer);
        refill(buffer);
    }
    finished = buffer[0];
} @bench
effect_gate :: (b: *Bench) {
    g: Gate;
    init(*g, 48000);
    buffer := effect_block();
    set_items(b, EFFECT_BLOCK);
    for b {
        process(*g, buffer, buffer);
        refill(buffer);
    }
    finished = buffer[0];
} @bench
effect_adsr :: (b: *Bench) {
    e: Adsr;
    init(*e, 48000, 5, 500, 0.5, 500);
    e.attack_shape = .EXPONENTIAL;
    note_on(*e);
    buffer := effect_block();
    set_items(b, EFFECT_BLOCK);
    for b {
        apply(*e, buffer); if e.stage == .SUSTAIN note_on(*e);
        refill(buffer);
    }
    finished = buffer[0];
} @bench
effect_chorus :: (b: *Bench) {
    c: Chorus;
    init(*c, 48000);
    defer close(*c);
    c.feedback = 0.3;
    buffer := effect_block();
    set_items(b, EFFECT_BLOCK);
    for b {
        process(*c, buffer, buffer);
        refill(buffer);
    }
    finished = buffer[0];
} @bench
effect_phaser_6_stages :: (b: *Bench) {
    p: Phaser;
    init(*p, 48000);
    p.stages = 6;
    buffer := effect_block();
    set_items(b, EFFECT_BLOCK);
    for b {
        process(*p, buffer, buffer);
        refill(buffer);
    }
    finished = buffer[0];
} @bench
effect_crossover_lr4 :: (b: *Bench) {
    x: Crossover;
    init(*x, 4, 1000, 48000);
    high := NewArray(EFFECT_BLOCK, float);
    buffer := effect_block();
    set_items(b, EFFECT_BLOCK);
    for b {
        process(*x, buffer, buffer, high);
        refill(buffer);
    }
    finished = buffer[0];
} @bench
effect_ladder :: (b: *Bench) {
    f: Ladder;
    init(*f, .LOWPASS_24, 1000, 48000, 0.7);
    buffer := effect_block();
    set_items(b, EFFECT_BLOCK);
    for b {
        process(*f, buffer);
        refill(buffer);
    }
    finished = buffer[0];
} @bench
effect_panner_moving :: (b: *Bench) {
    p: Panner;
    init(*p, 48000, smoothing_ms = 1000000);
    right := NewArray(EFFECT_BLOCK, float);
    set_pan(*p, 1);
    buffer := effect_block();
    set_items(b, EFFECT_BLOCK);
    for b {
        process(*p, buffer, buffer, right);
        refill(buffer);
    }
    finished = buffer[0];
} @bench

#scope_file

// Each benchmark stores a result here when it's done, so the work it timed can't be left out as unused.
finished: float64;

effect_block :: () -> [] float {
    if !source.count {
        source = NewArray(EFFECT_BLOCK, float);
        for *source it.* = cast(float) sin(0.01 * it_index);
    }
    buffer := NewArray(EFFECT_BLOCK, float);
    refill(buffer);
    return buffer;
}

// Puts the sine back, so that no effect works on a signal that has decayed to nothing or grown. A copy, which costs
// little beside the effects.
source: [] float;
refill :: (buffer: [] float) {
    memcpy(buffer.data, source.data, EFFECT_BLOCK * size_of(float));
}
