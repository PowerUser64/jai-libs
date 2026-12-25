// ADSR envelopes against their closed forms, and the voice allocator's books.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "dsp";

// Linear segments are straight lines that land on their ends after their times, in whole samples.
adsr_linear_segments :: (t: *Test) {
    e: Adsr(float64);
    init(*e, 44100, attack_ms = 10, decay_ms = 20, sustain = 0.25, release_ms = 50);
    e.decay_shape = .LINEAR;
    e.release_shape = .LINEAR;
    A :: 441; D :: 882; R :: 2205; // The times in samples
    note_on(*e);
    for k: 1..A {
        v := tick(*e);
        if !assert_that(abs(v - k / cast(float64) A), less_than(1.0e-12)) print("attack sample %: %\n", k, v);
    }
    expect_equal(e.level, 1.0);
    for k: 1..D {
        v := tick(*e);
        if !assert_that(abs(v - (1 - 0.75 * k / cast(float64) D)), less_than(1.0e-12)) print("decay sample %: %\n", k, v);
    }
    expect_equal(e.level, 0.25);
    expect(e.stage == .SUSTAIN);
    for 1..1000 tick(*e);
    expect_equal(e.level, 0.25);
    note_off(*e);
    for k: 1..R {
        v := tick(*e);
        if !assert_that(abs(v - 0.25 * (1 - k / cast(float64) R)), less_than(1.0e-12)) print("release sample %: %\n", k, v);
    }
    expect_equal(e.level, 0.0);
    expect(e.stage == .IDLE && !is_active(e));
} @test

// An exponential segment from a to b over n samples, aiming r (b - a) past b, is b + r (b - a) - (1 + r)(b - a) c^k
// after k samples, with c^n = r / (1 + r): so it lands on b after n.
adsr_exponential_segments :: (t: *Test) {
    e: Adsr(float64);
    init(*e, 48000, attack_ms = 5, decay_ms = 100, sustain = 0.5, release_ms = 300);
    e.attack_shape = .EXPONENTIAL;
    expected :: (a: float64, b: float64, r: float64, n: int, k: int) -> float64 {
        c := pow_of(r / (1 + r), k / cast(float64) n);
        return b + r * (b - a) - (1 + r) * (b - a) * c;
    }
    note_on(*e);
    for k: 1..240 {
        v := tick(*e);
        if !assert_that(abs(v - expected(0, 1, 0.3, 240, k)), less_than(1.0e-12)) print("attack sample %: %\n", k, v);
    }
    expect_equal(e.level, 1.0);
    for k: 1..4800 {
        v := tick(*e);
        if !assert_that(abs(v - expected(1, 0.5, 0.001, 4800, k)), less_than(1.0e-12)) print("decay sample %: %\n", k, v);
    }
    expect_equal(e.level, 0.5);
    note_off(*e);
    for k: 1..14400 {
        v := tick(*e);
        if !assert_that(abs(v - expected(0.5, 0, 0.001, 14400, k)), less_than(1.0e-12)) print("release sample %: %\n", k, v);
    }
    expect(e.stage == .IDLE && e.level == 0);
    // The curve is concave: halfway through the attack it's well past half.
    note_on(*e);
    for 1..120 tick(*e);
    assert_that(e.level, greater_than(0.6));
} @test

// A note played again restarts the attack from where the envelope is, without a jump, and the attack still takes
// its time; legato ignores it while a note is held but not while releasing. A note-off mid-attack releases from there.
adsr_retrigger_legato_and_early_release :: (t: *Test) {
    e: Adsr(float64);
    init(*e, 1000, attack_ms = 10, decay_ms = 10, sustain = 0.5, release_ms = 20);
    e.decay_shape = .LINEAR;
    e.release_shape = .LINEAR;
    note_on(*e);
    for 1..25 tick(*e); // Sustaining at 0.5
    note_off(*e);
    for 1..10 tick(*e); // Half released: 0.25
    assert_that(abs(e.level - 0.25), less_than(1.0e-12));
    note_on(*e);
    v := tick(*e);
    assert_that(abs(v - 0.325), less_than(1.0e-12)); // 0.25 + 0.75 / 10: no jump
    for 1..9 v = tick(*e);
    expect_equal(v, 1.0); // And on time
    // Legato: a note_on while held changes nothing.
    e.legato = true;
    for 1..5 tick(*e); // Decaying
    before := e.level;
    note_on(*e);
    assert_that(abs(tick(*e) - (before - 0.05)), less_than(1.0e-12));
    for 1..10 tick(*e);
    note_on(*e);
    expect(e.stage == .SUSTAIN);
    // But it does retrigger a release.
    note_off(*e);
    tick(*e);
    note_on(*e);
    expect(e.stage == .ATTACK);
    // A note-off in the attack releases from the level reached, over the release time.
    e.legato = false;
    reset(*e);
    note_on(*e);
    for 1..4 tick(*e); // 0.4
    note_off(*e);
    for k: 1..20 v = tick(*e);
    expect(e.stage == .IDLE && v == 0);
} @test

// Times of 0 jump at the next sample; sustain 1 skips the decay; set_sustain moves a sustaining envelope over the
// decay time; a note-off when idle does nothing.
adsr_edges :: (t: *Test) {
    e: Adsr;
    init(*e, 48000, 0, 0, 0.3, 0);
    note_off(*e);
    expect(e.stage == .IDLE);
    note_on(*e);
    expect_equal(tick(*e), 1.0);
    expect_equal(tick(*e), 0.3);
    expect(e.stage == .SUSTAIN);
    note_off(*e);
    expect_equal(tick(*e), 0.0);
    expect(e.stage == .IDLE);
    init(*e, 1000, 2, 50, 1, 5);
    note_on(*e);
    tick(*e);
    tick(*e);
    expect(e.stage == .SUSTAIN && e.level == 1);
    e.decay_shape = .LINEAR;
    e.decay_ms = 4;
    set_sustain(*e, 0.6);
    expect_equal(tick(*e), 0.9);
    for 1..3 tick(*e);
    expect(e.stage == .SUSTAIN);
    assert_that(abs(e.level - 0.6), less_than(1.0e-6));
    // set_sustain while decaying: the decay goes to the new level, from where it is, over the decay time.
    d: Adsr(float64);
    init(*d, 1000, 0, 10, 0.5, 10);
    d.decay_shape = .LINEAR;
    note_on(*d);
    tick(*d); // 1
    for 1..4 tick(*d); // 0.8
    set_sustain(*d, 0.8);
    for 1..10 tick(*d);
    expect(d.stage == .SUSTAIN);
    assert_that(abs(d.level - 0.8), less_than(1.0e-12));
    set_sustain(*d, 0.2); // While sustaining
    for 1..10 tick(*d);
    assert_that(abs(d.level - 0.2), less_than(1.0e-12));
    // process and apply give what tick would.
    a, b: Adsr;
    init(*a, 1000, 3, 3, 0.5, 3);
    b = a;
    note_on(*a);
    note_on(*b);
    block: [12] float;
    process(*a, block);
    same := true;
    for block if !(it == tick(*b)) same = false;
    expect(same);
} @test

voices_take_free_ones_then_steal :: (t: *Test) {
    a: Voice_Allocator(8);
    init(*a, voices = 3);
    s0 := note_on(*a, 60);
    s1 := note_on(*a, 62);
    s2 := note_on(*a, 64);
    expect(s0.voice == 0 && s1.voice == 1 && s2.voice == 2 && !s0.stolen && !s2.stolen);
    expect_equal(active_voices(a), 3);
    // The same key again takes its own voice.
    again := note_on(*a, 62);
    expect(again.voice == 1 && again.retriggered && !again.stolen && again.previous_note == 62);
    // Full: the oldest is now note 60's, since 62 started again.
    s3 := note_on(*a, 65);
    expect(s3.stolen && s3.voice == 0 && s3.previous_note == 60);
    // A released voice goes before any held one, however new.
    expect_equal(note_off(*a, 65), 0);
    s4 := note_on(*a, 67);
    expect(s4.stolen && s4.voice == 0 && s4.previous_note == 65);
    // Finished voices are free; the lowest free one goes first.
    expect_equal(note_off(*a, 64), 2);
    voice_finished(*a, 2);
    expect_equal(active_voices(a), 2);
    s5 := note_on(*a, 69);
    expect(!s5.stolen && s5.voice == 2);
    // A note that isn't playing has nothing to release.
    expect_equal(note_off(*a, 60), -1);
    // Channels are told apart.
    expect_equal(note_off(*a, 69, channel = 1), -1);
    expect_equal(note_off(*a, 69), 2);
} @test

voices_steal_the_quietest :: (t: *Test) {
    a: Voice_Allocator(4);
    init(*a, steal = .QUIETEST);
    for 0..3 note_on(*a, 60 + it);
    set_voice_level(*a, 0, 0.9);
    set_voice_level(*a, 1, 0.2);
    set_voice_level(*a, 2, 0.5);
    set_voice_level(*a, 3, 0.2);
    s := note_on(*a, 70);
    expect(s.stolen && s.voice == 1); // 0.2 twice: the older
    // A NaN level doesn't make a voice unstealable or always stolen.
    nan := 0.0;
    nan = nan / nan;
    set_voice_level(*a, 0, nan);
    s = note_on(*a, 71);
    expect(s.voice == 0);
} @test

// The pedal holds released notes, per channel, and lifting it releases them; a key pressed again while held by the
// pedal takes its own voice.
voices_sustain_pedal :: (t: *Test) {
    a: Voice_Allocator(8);
    init(*a);
    released: [8] int;
    note_on(*a, 60);
    note_on(*a, 64);
    note_on(*a, 67, channel = 1);
    expect_equal(sustain_pedal(*a, true, released), 0);
    expect_equal(note_off(*a, 60), -1);
    expect_equal(note_off(*a, 67, channel = 1), 2); // Channel 1's pedal is up
    expect(a.voices[0].state == .SUSTAINED && a.voices[1].state == .HELD);
    again := note_on(*a, 60);
    expect(again.voice == 0 && again.retriggered);
    expect_equal(note_off(*a, 60), -1);
    expect_equal(note_off(*a, 64), -1);
    n := sustain_pedal(*a, false, released);
    expect(n == 2 && released[0] == 0 && released[1] == 1);
    expect(a.voices[0].state == .RELEASED && a.voices[1].state == .RELEASED);
    // Sustained voices are stolen after released ones and before held ones.
    b: Voice_Allocator(3);
    init(*b);
    sustain_pedal(*b, true, released);
    note_on(*b, 1);
    note_on(*b, 2);
    note_on(*b, 3);
    note_off(*b, 3);
    s := note_on(*b, 4);
    expect(s.voice == 2 && s.previous_note == 3);
    // A released voice goes before a sustained one, though the sustained one is older.
    sustain_pedal(*b, false, released); // Releases note 3's voice
    voice_finished(*b, 2);
    sustain_pedal(*b, true, released);
    note_on(*b, 5); // Voice 2
    note_off(*b, 1); // Sustained: the oldest
    sustain_pedal(*b, false, released);
    note_off(*b, 5);
    sustain_pedal(*b, true, released);
    note_off(*b, 2); // Sustained
    expect(b.voices[0].state == .RELEASED && b.voices[1].state == .SUSTAINED && b.voices[2].state == .RELEASED);
    s = note_on(*b, 6);
    expect(s.voice == 0 && s.previous_note == 1, tprint("took voice % (note %)", s.voice, s.previous_note));
    // Lifting one channel's pedal leaves the other channels' voices sustained.
    c: Voice_Allocator(4);
    init(*c);
    sustain_pedal(*c, true, released, channel = 0);
    sustain_pedal(*c, true, released, channel = 1);
    note_on(*c, 60, channel = 0);
    note_on(*c, 60, channel = 1);
    note_off(*c, 60, channel = 0);
    note_off(*c, 60, channel = 1);
    n = sustain_pedal(*c, false, released, channel = 1);
    expect(n == 1 && released[0] == 1);
    expect(c.voices[0].state == .SUSTAINED && c.voices[1].state == .RELEASED);
} @test

#scope_file

pow_of :: (x: float64, y: float64) -> float64 { return exp(y * log(x)); }
