// A small polyphonic synthesizer without a plugin: a Voice_Allocator gives each note a voice, each voice is a
// PolyBLEP saw through a ladder filter, shaped by two ADSR envelopes, one for the level and one for the filter. A
// chord is played with the sustain pedal, then more notes than there are voices, so one is stolen.
//
// Build from libs/dsp: jaic examples/poly_synth.jai -import_dir .. -exe .build/poly_synth && .build/poly_synth
#import "Basic";
#import "Math";
#import "dsp";

RATE :: 48000.0;
VOICES :: 4;

Voice :: struct {
    osc: Poly_Blep_Oscillator;
    filter: Ladder;
    amp: Adsr;
    sweep: Adsr; // The filter's envelope
    fade: int; // Samples left of a quick fade before a stolen voice starts its new note
    pending_note: int;
}

Synth :: struct {
    voices: [VOICES] Voice;
    books: Voice_Allocator(VOICES);
}

init :: (s: *Synth) {
    init(*s.books, steal = .QUIETEST);
    for *s.voices {
        init(*it.osc, RATE, 110, .SAW);
        init(*it.filter, .LOWPASS_24, 500, RATE, resonance = 0.6);
        init(*it.amp, RATE, attack_ms = 5, decay_ms = 200, sustain = 0.6, release_ms = 300);
        init(*it.sweep, RATE, attack_ms = 2, decay_ms = 400, sustain = 0.2, release_ms = 300);
    }
}

note_frequency :: (note: int) -> float64 {
    return 440 * exp(cast(float64) (note - 69) * log(cast(float64) 2) / 12);
}

start :: (v: *Voice, note: int) {
    set_frequency(*v.osc, note_frequency(note));
    note_on(*v.amp);
    note_on(*v.sweep);
}

note_on :: (s: *Synth, note: int) {
    start_info := note_on(*s.books, note);
    v := *s.voices[start_info.voice];
    if start_info.stolen {
        // Fade the old note out over 2 ms before the new one starts, so the steal doesn't click.
        v.fade = 96;
        v.pending_note = note;
        print("  note % takes voice % from note %\n", note, start_info.voice, start_info.previous_note);
    } else {
        start(v, note);
    }
}

note_off :: (s: *Synth, note: int) {
    voice := note_off(*s.books, note);
    if voice >= 0 {
        note_off(*s.voices[voice].amp);
        note_off(*s.voices[voice].sweep);
    }
}

pedal :: (s: *Synth, down: bool) {
    released: [VOICES] int;
    n := sustain_pedal(*s.books, down, released);
    for i: 0..n - 1 {
        note_off(*s.voices[released[i]].amp);
        note_off(*s.voices[released[i]].sweep);
    }
}

render :: (s: *Synth, out: [] float) {
    for *out {
        sum: float;
        for *v, index: s.voices {
            if !is_active(v.amp) && v.fade == 0 continue;
            gain := tick(*v.amp);
            if v.fade > 0 {
                gain *= v.fade / 96.0;
                v.fade -= 1;
                if v.fade == 0 {
                    reset(*v.amp);
                    reset(*v.sweep);
                    start(v, v.pending_note);
                }
            }
            set_cutoff(*v.filter, 300 + 6000 * tick(*v.sweep));
            sum += tick(*v.filter, tick(*v.osc)) * gain;
            set_voice_level(*s.books, index, gain);
            if !is_active(v.amp) && v.fade == 0 voice_finished(*s.books, index);
        }
        it.* = 0.25 * sum;
    }
}

// Renders blocks of 100 ms, keeping the loudest sample.
play :: (s: *Synth, blocks: int, peak: *float) {
    block: [4800] float;
    for 1..blocks {
        render(s, block);
        for block peak.* = max(peak.*, abs(it));
    }
}

main :: () {
    s: Synth;
    init(*s);
    peak: float;
    print("a C major chord, held by the pedal after the keys are up\n");
    pedal(*s, true);
    for note: int.[48, 52, 55] note_on(*s, note);
    play(*s, 3, *peak);
    for note: int.[48, 52, 55] note_off(*s, note);
    play(*s, 3, *peak);
    print("  % voices sound\n", active_voices(s.books));
    assert(active_voices(s.books) == 3);
    print("two more notes: four voices, so the quietest goes\n");
    note_on(*s, 60);
    note_on(*s, 64);
    play(*s, 3, *peak);
    pedal(*s, false);
    for note: int.[60, 64] note_off(*s, note);
    play(*s, 10, *peak);
    print("after the pedal and the release: % voices sound, peak % dBFS\n", active_voices(s.books), formatFloat(amplitude_to_db(peak), trailing_width = 1));
    assert(active_voices(s.books) == 0);
}
