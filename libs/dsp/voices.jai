// Voice allocation for a polyphonic synthesizer: which voice plays a new note, which one a note-off ends, what the
// sustain pedal holds, and which voice to take when all are busy. It only keeps the books: the synth starts, releases
// and fades its voices itself, and says when a voice has fallen silent. Nothing here needs a plugin or allocates.

// Which voice [note_on] takes when none is free.
Dsp_Voice_Steal :: enum u8 {
    OLDEST; // The one whose note started first
    QUIETEST; // The one with the lowest level, as the synth last gave it with set_voice_level
}

// What a voice of a [Voice_Allocator] is doing.
Dsp_Voice_State :: enum u8 {
    FREE;
    HELD; // Its key is down
    SUSTAINED; // Its key is up but the sustain pedal holds it
    RELEASED; // Released, and sounding until the synth calls voice_finished
}

// One voice's books.
Dsp_Voice :: struct {
    state: Dsp_Voice_State;
    note: int = -1;
    channel: int;
    started: u64; // When its note started, counted in note-ons
    level: float64; // Set by the synth, for stealing the quietest
}

// What [note_on] decided.
Dsp_Voice_Start :: struct {
    voice: int; // The voice that plays the note
    stolen: bool; // It was playing another note, which the synth should cut off quickly (a few ms' fade) first
    retriggered: bool; // It was already playing this note and channel; start it again from its present level
    previous_note: int = -1; // The note it was playing, if stolen or retriggered
}

// Books for up to `MAX_VOICES` voices, 64 at most, held inline. `count` of them are used: [init] sets it.
//
// - [note_on] gives a voice playing the same note on the same channel, if there is one, so one key never sounds
//   twice; else a free voice, the lowest-numbered; else it steals, by `steal`, from the first group that has a
//   voice: released voices, then those the pedal holds, then held ones.
// - [note_off] releases the voice of that note, or, with the pedal down on its channel, leaves it sounding, as
//   `SUSTAINED`. Releasing the pedal releases those.
// - The synth calls [voice_finished] when a released voice has fallen silent, so it can be reused.
//
// Channels count separately, for MIDI channels or MPE: the pedal on channel 1 holds only notes of channel 1. Use
// channel 0 for a synth without them.
//
// ```jai
// a: Voice_Allocator(4);
// init(*a, voices = 2);
// v0 := note_on(*a, 60).voice;
// v1 := note_on(*a, 64).voice;
// s := note_on(*a, 67);              // Both busy: the oldest, note 60's voice, is taken
// assert(s.stolen && s.voice == v0 && s.previous_note == 60);
// assert(note_off(*a, 60) == -1);    // Note 60 isn't playing any more
// assert(note_off(*a, 64) == v1);    // Release voice v1; call voice_finished once it's silent
// ```
Voice_Allocator :: struct(MAX_VOICES: int = 16) {
    #assert MAX_VOICES >= 1 && MAX_VOICES <= 64 "dsp.Voice_Allocator: MAX_VOICES is 1 to 64";
    voices: [MAX_VOICES] Dsp_Voice;
    count: int = MAX_VOICES;
    steal := Dsp_Voice_Steal.OLDEST;
    pedal: u64; // Bit c is set while the sustain pedal of channel c (0 to 63) is down
    clock: u64;
}

// Sets the number of voices, up to `MAX_VOICES`, and the way to steal, and frees every voice.
init :: (a: *Voice_Allocator, voices: int = -1, steal := Dsp_Voice_Steal.OLDEST) {
    assert(voices <= a.voices.count, "dsp.init: % voices, but the Voice_Allocator holds %", voices, a.voices.count);
    reset(a);
    a.count = ifx voices < 1 then a.voices.count else voices;
    a.steal = steal;
}

// Frees every voice and lifts every pedal.
reset :: (a: *Voice_Allocator) {
    for *a.voices it.* = .{};
    a.pedal = 0;
    a.clock = 0;
}

// Chooses the voice for a note. Never fails: see [Voice_Allocator] for the order. The voice is `HELD` afterwards, at
// level 1 until the synth says otherwise.
note_on :: (a: *Voice_Allocator, note: int, channel: int = 0) -> Dsp_Voice_Start {
    a.clock += 1;
    result: Dsp_Voice_Start;
    chosen := -1;
    for i: 0..a.count - 1 {
        v := *a.voices[i];
        if v.state != .FREE && v.note == note && v.channel == channel {
            chosen = i;
            result.retriggered = true;
            break;
        }
    }
    if chosen < 0 {
        for i: 0..a.count - 1 if a.voices[i].state == .FREE {
            chosen = i;
            break;
        }
    }
    if chosen < 0 {
        for state: Dsp_Voice_State.[.RELEASED, .SUSTAINED, .HELD] {
            chosen = steal_from(a, state);
            if chosen >= 0 break;
        }
        result.stolen = true;
    }
    v := *a.voices[chosen];
    if result.stolen || result.retriggered result.previous_note = v.note;
    v.state = .HELD;
    v.note = note;
    v.channel = channel;
    v.started = a.clock;
    v.level = 1;
    result.voice = chosen;
    return result;
}

// Ends a note: returns the voice the synth should release, or -1 if none should be, because the note isn't
// playing or the pedal of its channel holds it.
note_off :: (a: *Voice_Allocator, note: int, channel: int = 0) -> int {
    for i: 0..a.count - 1 {
        v := *a.voices[i];
        if v.state != .HELD || v.note != note || v.channel != channel continue;
        if pedal_down(a, channel) {
            v.state = .SUSTAINED;
            return -1;
        }
        v.state = .RELEASED;
        return i;
    }
    return -1;
}

// Presses or lifts the sustain pedal of `channel`. Lifting it releases the voices it held: their numbers go into
// `released`, which needs room for them (MAX_VOICES is always enough), and their count is returned.
sustain_pedal :: (a: *Voice_Allocator, down: bool, released: [] int, channel: int = 0) -> int {
    assert(channel >= 0 && channel < 64, "dsp.sustain_pedal: channels are 0 to 63 here, not %", channel);
    bit := (cast(u64) 1) << cast(u64) channel;
    if down {
        a.pedal |= bit;
        return 0;
    }
    a.pedal &= ~bit;
    n := 0;
    for i: 0..a.count - 1 {
        v := *a.voices[i];
        if v.state != .SUSTAINED || v.channel != channel continue;
        v.state = .RELEASED;
        assert(n < released.count, "dsp.sustain_pedal: released has room for % voices, and more are released", released.count);
        released[n] = i;
        n += 1;
    }
    return n;
}

// Tells the allocator that a voice has fallen silent, as when its envelope ends, so that it's free.
voice_finished :: (a: *Voice_Allocator, voice: int) {
    a.voices[voice] = .{};
}

// Gives a voice's present level, as its envelope's, for stealing the quietest.
set_voice_level :: (a: *Voice_Allocator, voice: int, level: float64) {
    a.voices[voice].level = level;
    if !(level == level) a.voices[voice].level = 0; // A NaN would spoil the comparisons
}

// How many voices aren't free.
active_voices :: (a: Voice_Allocator) -> int {
    n := 0;
    for i: 0..a.count - 1 if a.voices[i].state != .FREE n += 1;
    return n;
} @UseResult

#scope_file

pedal_down :: (a: *Voice_Allocator, channel: int) -> bool {
    if channel < 0 || channel >= 64 return false;
    return (a.pedal & ((cast(u64) 1) << cast(u64) channel)) != 0;
}

// The voice to steal among those in `state`, by the allocator's rule, or -1.
steal_from :: (a: *Voice_Allocator, state: Dsp_Voice_State) -> int {
    best := -1;
    for i: 0..a.count - 1 {
        v := *a.voices[i];
        if v.state != state continue;
        if best < 0 {
            best = i;
            continue;
        }
        b := *a.voices[best];
        if a.steal == .QUIETEST {
            // The quietest, and of two as quiet, the older.
            if v.level < b.level || (v.level == b.level && v.started < b.started) best = i;
        } else {
            if v.started < b.started best = i;
        }
    }
    return best;
}
